import Foundation
import SuperMonitorCore

/// Incrementally scans local session logs for Antigravity, Codex, and Claude (zero external network calls),
/// calibrates exact per-model USD pricing from `codexbar cost --json`, and persists Gemini App quota % snapshots.
actor LocalTokenHistoryStore {
    private struct FileCacheEntry {
        let mtime: Date
        let size: UInt64
        let events: [TokenUsageEvent]
    }

    private struct PricingCacheEntry {
        let fetchedAt: Date
        let rates: [ModelPricingRate]
    }

    private var fileCache: [String: FileCacheEntry] = [:]
    private var pricingCache: [AgentProvider: PricingCacheEntry] = [:]
    private var quotaSamples: [QuotaHistorySample] = []
    private var hasLoadedQuotaSamples = false

    private let quotaHistoryURL: URL = {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("SuperMonitor", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("quota-history-v1.json")
    }()

    // MARK: - Token & Cache-Hit Trend Series with USD Valuation

    func tokenSeries(for provider: AgentProvider, range: TrendTimeRange, now: Date = Date()) async -> TokenTrendSeries {
        let rates = await calibratedPricingRates(for: provider)
        let events: [TokenUsageEvent]
        switch provider {
        case .antigravity:
            events = loadAntigravityEvents()
        case .codex:
            events = loadCodexEvents()
        case .claude:
            events = loadClaudeEvents()
        case .gemini:
            events = []
        }
        return TokenTrendAggregator.aggregate(
            events: events,
            provider: provider,
            range: range,
            modelRates: rates,
            now: now
        )
    }

    // MARK: - Dynamic Pricing Calibration via `codexbar cost --json`

    private func calibratedPricingRates(for provider: AgentProvider) async -> [ModelPricingRate] {
        guard provider != .gemini else { return [] }

        // Reuse calibrated codexbar cost pricing for 10 minutes to keep UI instantaneous.
        if let cached = pricingCache[provider], Date().timeIntervalSince(cached.fetchedAt) < 600 {
            return cached.rates
        }

        guard let binaryURL = resolveCodexBarBinary() else {
            return [ModelPricingRate.defaultFallback(for: provider)]
        }

        let output = await runCodexBarCost(executableURL: binaryURL, provider: provider)
        guard !output.isEmpty,
              let jsonStart = output.firstIndex(of: UInt8(ascii: "[")),
              let jsonEnd = output.lastIndex(of: UInt8(ascii: "]")),
              jsonStart <= jsonEnd else {
            let fallback = [ModelPricingRate.defaultFallback(for: provider)]
            pricingCache[provider] = PricingCacheEntry(fetchedAt: Date(), rates: fallback)
            return fallback
        }

        let slice = output[jsonStart...jsonEnd]
        guard let payloads = try? JSONDecoder().decode([RawCodexBarCostPayload].self, from: Data(slice)),
              let first = payloads.first,
              let daily = first.daily, !daily.isEmpty else {
            let fallback = [ModelPricingRate.defaultFallback(for: provider)]
            pricingCache[provider] = PricingCacheEntry(fetchedAt: Date(), rates: fallback)
            return fallback
        }

        let rows: [CodexBarDailyCostRow] = daily.map { day in
            CodexBarDailyCostRow(
                date: day.date ?? "",
                modelsUsed: day.modelsUsed ?? [],
                inputTokens: day.inputTokens ?? 0,
                cacheReadTokens: day.cacheReadTokens ?? 0,
                outputTokens: day.outputTokens ?? 0,
                reasoningTokens: day.reasoningTokens ?? 0,
                totalCostUSD: day.totalCost ?? 0
            )
        }

        let calibrated = CodexBarPricingCalibrator.calibrate(
            rows: rows,
            provider: provider,
            inputIncludesCache: (provider == .codex)
        )
        pricingCache[provider] = PricingCacheEntry(fetchedAt: Date(), rates: calibrated)
        return calibrated
    }

    private func resolveCodexBarBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/codexbar",
            "\(home)/.local/opt/codexbar/CodexBarCLI",
            "/opt/homebrew/bin/codexbar",
            "/usr/local/bin/codexbar"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func runCodexBarCost(executableURL: URL, provider: AgentProvider) async -> Data {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = ["cost", "--provider", provider.cliProviderName, "--days", "30", "--json"]

            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            env["PATH"] = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", env["PATH"] ?? ""]
                .filter { !$0.isEmpty }
                .joined(separator: ":")
            process.environment = env

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            final class DataBox: @unchecked Sendable { var data = Data() }
            let box = DataBox()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                box.data = pipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }

            process.terminationHandler = { _ in
                group.notify(queue: DispatchQueue.global(qos: .utility)) {
                    continuation.resume(returning: box.data)
                }
            }

            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.closeFile()
                continuation.resume(returning: Data())
            }
        }
    }

    // MARK: - Quota % History Persistence (Gemini App & Optional Fallback)

    func recordQuotaReport(_ report: ProviderQuotaReport) {
        loadQuotaSamplesIfNeeded()
        guard let primary = report.windows.first else { return }
        let secondary = report.windows.count > 1 ? report.windows[1] : nil

        let sample = QuotaHistorySample(
            timestamp: report.updatedAt,
            provider: report.provider,
            primaryUsedPercent: primary.clampedUsedPercent,
            secondaryUsedPercent: secondary?.clampedUsedPercent
        )

        if let lastForProvider = quotaSamples.last(where: { $0.provider == report.provider }) {
            let dt = abs(sample.timestamp.timeIntervalSince(lastForProvider.timestamp))
            let samePrimary = abs(sample.primaryUsedPercent - lastForProvider.primaryUsedPercent) < 0.01
            let sameSecondary = abs((sample.secondaryUsedPercent ?? -1) - (lastForProvider.secondaryUsedPercent ?? -1)) < 0.01
            if dt < 45 && samePrimary && sameSecondary {
                return
            }
        }

        quotaSamples.append(sample)
        pruneAndSaveQuotaSamples()
    }

    func quotaHistory(for provider: AgentProvider, range: TrendTimeRange, now: Date = Date()) -> [QuotaHistorySample] {
        loadQuotaSamplesIfNeeded()
        let cutoff = now.addingTimeInterval(-range.totalDuration)
        return quotaSamples
            .filter { $0.provider == provider && $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
    }

    private func loadQuotaSamplesIfNeeded() {
        guard !hasLoadedQuotaSamples else { return }
        hasLoadedQuotaSamples = true
        guard let data = try? Data(contentsOf: quotaHistoryURL),
              let decoded = try? JSONDecoder().decode([QuotaHistorySample].self, from: data) else {
            return
        }
        quotaSamples = decoded
    }

    private func pruneAndSaveQuotaSamples() {
        let cutoff = Date().addingTimeInterval(-31 * 24 * 60 * 60)
        quotaSamples.removeAll { $0.timestamp < cutoff }
        if quotaSamples.count > 12_000 {
            quotaSamples.removeFirst(quotaSamples.count - 12_000)
        }
        if let encoded = try? JSONEncoder().encode(quotaSamples) {
            try? encoded.write(to: quotaHistoryURL, options: .atomic)
        }
    }

    // MARK: - Antigravity Local Transcript Parser

    private func loadAntigravityEvents() -> [TokenUsageEvent] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let brainRoot = "\(home)/.gemini/antigravity/brain"
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(atPath: brainRoot) else { return [] }

        var allEvents: [TokenUsageEvent] = []
        for name in subdirs where !name.hasPrefix(".") {
            let path = "\(brainRoot)/\(name)/.system_generated/logs/transcript.jsonl"
            if fm.fileExists(atPath: path) {
                allEvents.append(contentsOf: cachedEvents(at: path, parser: parseAntigravityFile))
            }
        }
        return allEvents
    }

    private func parseAntigravityFile(at path: String) -> [TokenUsageEvent] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var events: [TokenUsageEvent] = []

        for line in text.split(whereSeparator: \.isNewline) {
            guard line.contains("input_tokens") || line.contains("cache_read_tokens") else { continue }
            guard let data = String(line).data(using: .utf8),
                  let row = try? decoder.decode(AntigravityUsageRow.self, from: data),
                  let ts = parseISO8601(row.createdAt) else {
                continue
            }
            let input = row.inputTokens ?? 0
            let output = row.outputTokens ?? 0
            let cacheRead = row.cacheReadTokens ?? 0
            let cacheWrite = row.cacheCreationTokens ?? 0
            guard input + output + cacheRead + cacheWrite > 0 else { continue }
            events.append(
                TokenUsageEvent(
                    timestamp: ts,
                    model: row.model,
                    uncachedInputTokens: input,
                    outputTokens: output,
                    cacheReadTokens: cacheRead,
                    cacheWriteTokens: cacheWrite
                )
            )
        }
        return events
    }

    // MARK: - Codex Local Session Parser

    private func loadCodexEvents() -> [TokenUsageEvent] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let root = URL(fileURLWithPath: "\(home)/.codex/sessions")
        let cutoff = Date().addingTimeInterval(-32 * 24 * 60 * 60)
        let files = collectJSONLFiles(under: root, modifiedAfter: cutoff)

        var allEvents: [TokenUsageEvent] = []
        for path in files {
            allEvents.append(contentsOf: cachedEvents(at: path, parser: parseCodexFile))
        }
        return allEvents
    }

    private func parseCodexFile(at path: String) -> [TokenUsageEvent] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var events: [TokenUsageEvent] = []
        var lastCumulativeTotal = -1
        var currentModel: String?

        for line in text.split(whereSeparator: \.isNewline) {
            if line.contains("\"model\""),
               let data = String(line).data(using: .utf8),
               let row = try? decoder.decode(CodexModelHintRow.self, from: data),
               let m = row.payload?.model, !m.isEmpty {
                currentModel = m
            }

            guard line.contains("token_usage") || line.contains("last_token_usage") else { continue }
            guard let data = String(line).data(using: .utf8),
                  let row = try? decoder.decode(CodexUsageRow.self, from: data),
                  let ts = parseISO8601(row.timestamp) else {
                continue
            }

            if let info = row.payload?.info, let last = info.lastTokenUsage {
                let cumulative = info.totalTokenUsage?.totalTokens ?? -1
                if cumulative > 0 && cumulative == lastCumulativeTotal {
                    continue
                }
                if cumulative > 0 {
                    lastCumulativeTotal = cumulative
                }

                let rawInput = last.inputTokens ?? 0
                let cached = last.cachedInputTokens ?? 0
                let uncachedInput = max(0, rawInput - cached)
                let output = last.outputTokens ?? 0
                let cacheWrite = last.cacheWriteInputTokens ?? 0
                guard uncachedInput + output + cached + cacheWrite > 0 else { continue }

                events.append(
                    TokenUsageEvent(
                        timestamp: ts,
                        model: currentModel,
                        uncachedInputTokens: uncachedInput,
                        outputTokens: output,
                        cacheReadTokens: cached,
                        cacheWriteTokens: cacheWrite
                    )
                )
            }
        }
        return events
    }

    // MARK: - Claude Local Session Parser

    private func loadClaudeEvents() -> [TokenUsageEvent] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let root = URL(fileURLWithPath: "\(home)/.claude/projects")
        let cutoff = Date().addingTimeInterval(-32 * 24 * 60 * 60)
        let files = collectJSONLFiles(under: root, modifiedAfter: cutoff)

        var allEvents: [TokenUsageEvent] = []
        for path in files {
            allEvents.append(contentsOf: cachedEvents(at: path, parser: parseClaudeFile))
        }
        return allEvents
    }

    private func parseClaudeFile(at path: String) -> [TokenUsageEvent] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var byMessageID: [String: TokenUsageEvent] = [:]
        var anonymousEvents: [TokenUsageEvent] = []

        for line in text.split(whereSeparator: \.isNewline) {
            guard line.contains("\"usage\"") else { continue }
            guard let data = String(line).data(using: .utf8),
                  let row = try? decoder.decode(ClaudeUsageRow.self, from: data),
                  let usage = row.message?.usage,
                  let ts = parseISO8601(row.timestamp) else {
                continue
            }

            let input = usage.inputTokens ?? 0
            let output = usage.outputTokens ?? 0
            let cacheRead = usage.cacheReadInputTokens ?? 0
            let cacheWrite = usage.cacheCreationInputTokens ?? 0
            guard input + output + cacheRead + cacheWrite > 0 else { continue }

            let event = TokenUsageEvent(
                timestamp: ts,
                model: row.message?.model,
                uncachedInputTokens: input,
                outputTokens: output,
                cacheReadTokens: cacheRead,
                cacheWriteTokens: cacheWrite
            )

            if let msgID = row.message?.id, !msgID.isEmpty {
                if let existing = byMessageID[msgID] {
                    if event.totalTokens >= existing.totalTokens {
                        byMessageID[msgID] = event
                    }
                } else {
                    byMessageID[msgID] = event
                }
            } else {
                anonymousEvents.append(event)
            }
        }

        return Array(byMessageID.values) + anonymousEvents
    }

    // MARK: - Incremental File Cache & Utilities

    private func cachedEvents(at path: String, parser: (String) -> [TokenUsageEvent]) -> [TokenUsageEvent] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date,
              let size = attrs[.size] as? UInt64 else {
            return []
        }

        if let cached = fileCache[path], cached.mtime == mtime && cached.size == size {
            return cached.events
        }

        let parsed = parser(path)
        fileCache[path] = FileCacheEntry(mtime: mtime, size: size, events: parsed)
        return parsed
    }

    private func collectJSONLFiles(under root: URL, modifiedAfter cutoff: Date) -> [String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result: [String] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let mdate = values.contentModificationDate,
               mdate >= cutoff {
                result.append(url.path)
            }
        }
        return result
    }

    private func parseISO8601(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: str) { return d }
        let std = ISO8601DateFormatter()
        std.formatOptions = [.withInternetDateTime]
        return std.date(from: str)
    }
}

// MARK: - Local JSONL & codexbar cost DTOs

private struct RawCodexBarCostPayload: Decodable {
    let daily: [RawCodexBarCostDay]?
}

private struct RawCodexBarCostDay: Decodable {
    let date: String?
    let modelsUsed: [String]?
    let inputTokens: Int?
    let cacheReadTokens: Int?
    let outputTokens: Int?
    let reasoningTokens: Int?
    let totalCost: Double?
}

private struct AntigravityUsageRow: Decodable {
    let createdAt: String?
    let model: String?
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheReadTokens: Int?
    let cacheCreationTokens: Int?

    enum CodingKeys: String, CodingKey {
        case createdAt = "created_at"
        case model
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheCreationTokens = "cache_creation_tokens"
    }
}

private struct CodexModelHintRow: Decodable {
    let payload: CodexModelPayload?
}

private struct CodexModelPayload: Decodable {
    let model: String?
}

private struct CodexUsageRow: Decodable {
    let timestamp: String?
    let payload: CodexUsagePayload?
}

private struct CodexUsagePayload: Decodable {
    let info: CodexUsageInfo?
}

private struct CodexUsageInfo: Decodable {
    let lastTokenUsage: CodexTokenStats?
    let totalTokenUsage: CodexTokenStats?

    enum CodingKeys: String, CodingKey {
        case lastTokenUsage = "last_token_usage"
        case totalTokenUsage = "total_token_usage"
    }
}

private struct CodexTokenStats: Decodable {
    let inputTokens: Int?
    let cachedInputTokens: Int?
    let cacheWriteInputTokens: Int?
    let outputTokens: Int?
    let totalTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case cachedInputTokens = "cached_input_tokens"
        case cacheWriteInputTokens = "cache_write_input_tokens"
        case outputTokens = "output_tokens"
        case totalTokens = "total_tokens"
    }
}

private struct ClaudeUsageRow: Decodable {
    let timestamp: String?
    let message: ClaudeUsageMessage?
}

private struct ClaudeUsageMessage: Decodable {
    let id: String?
    let model: String?
    let usage: ClaudeUsageStats?
}

private struct ClaudeUsageStats: Decodable {
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheReadInputTokens: Int?
    let cacheCreationInputTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadInputTokens = "cache_read_input_tokens"
        case cacheCreationInputTokens = "cache_creation_input_tokens"
    }
}
