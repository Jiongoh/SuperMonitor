import Foundation

public enum CodexBarParserError: Error, LocalizedError, Equatable, Sendable {
    case emptyOutput
    case invalidJSON(String)
    case missingProviderPayload(AgentProvider)

    public var errorDescription: String? {
        switch self {
        case .emptyOutput:
            return "codexbar 未返回任何数据"
        case .invalidJSON(let detail):
            return "解析 codexbar JSON 失败：\(detail)"
        case .missingProviderPayload(let provider):
            return "未在返回结果中找到 \(provider.displayName) 的数据"
        }
    }
}

/// Parses raw JSON output from `codexbar usage --json` into normalized `ProviderFetchState` models.
public enum CodexBarParser {
    public static func parse(
        data: Data,
        expectedProvider: AgentProvider? = nil
    ) throws -> [AgentProvider: ProviderFetchState] {
        guard !data.isEmpty else {
            throw CodexBarParserError.emptyOutput
        }

        let cleanedData = extractJSONArrayData(from: data) ?? data

        let decoder = JSONDecoder()
        let rawEntries: [RawProviderEntry]
        do {
            rawEntries = try decoder.decode([RawProviderEntry].self, from: cleanedData)
        } catch {
            throw CodexBarParserError.invalidJSON(error.localizedDescription)
        }

        var result: [AgentProvider: ProviderFetchState] = [:]

        for entry in rawEntries {
            guard let provider = AgentProvider(rawValue: entry.provider.lowercased()) else {
                continue
            }

            if let error = entry.error {
                let isRateLimited = error.message.localizedCaseInsensitiveContains("429")
                    || error.message.localizedCaseInsensitiveContains("rate limit")
                result[provider] = .error(message: error.message, isRateLimited: isRateLimited)
                continue
            }

            guard let usage = entry.usage else {
                result[provider] = .error(
                    message: "返回结果中缺少 usage 字段",
                    isRateLimited: false
                )
                continue
            }

            let report = buildReport(provider: provider, entry: entry, usage: usage)
            result[provider] = .ready(report)
        }

        if let expectedProvider, result[expectedProvider] == nil {
            throw CodexBarParserError.missingProviderPayload(expectedProvider)
        }

        return result
    }

    private static func buildReport(
        provider: AgentProvider,
        entry: RawProviderEntry,
        usage: RawUsagePayload
    ) -> ProviderQuotaReport {
        var windows: [QuotaWindow] = []

        if let extra = usage.extraRateWindows, !extra.isEmpty {
            for item in extra {
                let group = inferGroupName(provider: provider, title: item.title, id: item.id)
                windows.append(
                    QuotaWindow(
                        id: "\(provider.rawValue).\(item.id)",
                        provider: provider,
                        groupName: group,
                        title: item.title,
                        windowMinutes: item.window.windowMinutes,
                        usedPercent: item.window.usedPercent,
                        resetsAt: parseISO8601(item.window.resetsAt),
                        resetDescription: item.window.resetDescription
                    )
                )
            }
        } else {
            if let primary = usage.primary {
                let title = entry.rateWindowLabels?.primary ?? defaultWindowTitle(minutes: primary.windowMinutes, fallback: "Primary")
                windows.append(
                    QuotaWindow(
                        id: "\(provider.rawValue).primary",
                        provider: provider,
                        groupName: provider.displayName,
                        title: title,
                        windowMinutes: primary.windowMinutes,
                        usedPercent: primary.usedPercent,
                        resetsAt: parseISO8601(primary.resetsAt),
                        resetDescription: primary.resetDescription
                    )
                )
            }
            if let secondary = usage.secondary {
                let title = entry.rateWindowLabels?.secondary ?? defaultWindowTitle(minutes: secondary.windowMinutes, fallback: "Secondary")
                windows.append(
                    QuotaWindow(
                        id: "\(provider.rawValue).secondary",
                        provider: provider,
                        groupName: provider.displayName,
                        title: title,
                        windowMinutes: secondary.windowMinutes,
                        usedPercent: secondary.usedPercent,
                        resetsAt: parseISO8601(secondary.resetsAt),
                        resetDescription: secondary.resetDescription
                    )
                )
            }
            if let tertiary = usage.tertiary {
                let title = entry.rateWindowLabels?.tertiary ?? defaultWindowTitle(minutes: tertiary.windowMinutes, fallback: "Tertiary")
                windows.append(
                    QuotaWindow(
                        id: "\(provider.rawValue).tertiary",
                        provider: provider,
                        groupName: provider.displayName,
                        title: title,
                        windowMinutes: tertiary.windowMinutes,
                        usedPercent: tertiary.usedPercent,
                        resetsAt: parseISO8601(tertiary.resetsAt),
                        resetDescription: tertiary.resetDescription
                    )
                )
            }
        }

        let planName = usage.loginMethod
            ?? usage.identity?.loginMethod
            ?? usage.planObservation?.rawPlan

        let resetCredits: ResetCreditSummary? = {
            if let summary = entry.resetCredits, summary.available > 0 {
                return ResetCreditSummary(
                    availableCount: summary.available,
                    nextExpiresAt: parseISO8601(summary.nextExpiresAt),
                    title: usage.codexResetCredits?.credits?.first?.title
                )
            }
            if let detailed = usage.codexResetCredits, detailed.availableCount > 0 {
                return ResetCreditSummary(
                    availableCount: detailed.availableCount,
                    nextExpiresAt: parseISO8601(detailed.credits?.first?.expiresAt),
                    title: detailed.credits?.first?.title
                )
            }
            return nil
        }()

        let updatedAt = parseISO8601(usage.updatedAt) ?? Date()

        return ProviderQuotaReport(
            provider: provider,
            source: entry.source ?? "unknown",
            planName: planName,
            dataConfidence: usage.dataConfidence,
            windows: windows,
            resetCredits: resetCredits,
            updatedAt: updatedAt
        )
    }

    private static func inferGroupName(provider: AgentProvider, title: String, id: String) -> String {
        if provider == .antigravity {
            let lower = "\(title) \(id)".lowercased()
            if lower.contains("gemini") { return "Gemini Models" }
            if lower.contains("claude") || lower.contains("3p") || lower.contains("gpt") {
                return "Claude & GPT"
            }
        }
        return provider.displayName
    }

    private static func defaultWindowTitle(minutes: Int?, fallback: String) -> String {
        guard let minutes else { return fallback }
        switch minutes {
        case 300: return "5-hour"
        case 10080: return "Weekly"
        case 43200: return "Monthly"
        default:
            if minutes >= 1440 {
                return "\(minutes / 1440)-day"
            }
            return "\(max(1, minutes / 60))-hour"
        }
    }

    private static func parseISO8601(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: value) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private static func extractJSONArrayData(from data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        guard let start = text.firstIndex(of: "["),
              let end = text.lastIndex(of: "]"),
              start <= end else {
            return nil
        }
        return String(text[start...end]).data(using: .utf8)
    }
}

// MARK: - Raw CodexBar JSON DTOs

private struct RawProviderEntry: Decodable {
    let provider: String
    let source: String?
    let rateWindowLabels: RawRateWindowLabels?
    let resetCredits: RawResetCredits?
    let usage: RawUsagePayload?
    let error: RawProviderError?
}

private struct RawRateWindowLabels: Decodable {
    let primary: String?
    let secondary: String?
    let tertiary: String?
}

private struct RawResetCredits: Decodable {
    let available: Int
    let nextExpiresAt: String?
}

private struct RawProviderError: Decodable {
    let code: Int?
    let kind: String?
    let message: String
}

private struct RawUsagePayload: Decodable {
    let dataConfidence: String?
    let loginMethod: String?
    let identity: RawIdentity?
    let planObservation: RawPlanObservation?
    let primary: RawRateWindow?
    let secondary: RawRateWindow?
    let tertiary: RawRateWindow?
    let extraRateWindows: [RawExtraRateWindow]?
    let codexResetCredits: RawCodexResetCredits?
    let updatedAt: String?
}

private struct RawIdentity: Decodable {
    let loginMethod: String?
    let providerID: String?
}

private struct RawPlanObservation: Decodable {
    let rawPlan: String?
}

private struct RawRateWindow: Decodable {
    let resetDescription: String?
    let resetsAt: String?
    let usedPercent: Double
    let windowMinutes: Int?
}

private struct RawExtraRateWindow: Decodable {
    let id: String
    let title: String
    let window: RawRateWindow
}

private struct RawCodexResetCredits: Decodable {
    let availableCount: Int
    let credits: [RawCodexResetCreditItem]?
}

private struct RawCodexResetCreditItem: Decodable {
    let title: String?
    let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case title
        case expiresAt = "expires_at"
    }
}
