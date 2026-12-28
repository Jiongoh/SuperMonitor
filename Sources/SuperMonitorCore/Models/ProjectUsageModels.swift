import Foundation

/// Time window selector for per-project token & cost aggregation.
public enum ProjectUsageTimeRange: String, CaseIterable, Identifiable, Codable, Sendable {
    case h24
    case d7
    case d30
    case all

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .h24: return "24h"
        case .d7:  return "7d"
        case .d30: return "30d"
        case .all: return "全部"
        }
    }

    public var duration: TimeInterval? {
        switch self {
        case .h24: return 24 * 60 * 60
        case .d7:  return 7 * 24 * 60 * 60
        case .d30: return 30 * 24 * 60 * 60
        case .all: return nil
        }
    }
}

/// Provider filter for the cross-agent project usage ranking.
/// Gemini App is intentionally excluded because it is a web shell without local project/token logs.
public enum ProjectUsageProviderFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case all
    case antigravity
    case codex
    case claude

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all:         return "汇总"
        case .antigravity: return "Antigravity"
        case .codex:       return "Codex"
        case .claude:      return "Claude"
        }
    }

    public var targetProvider: AgentProvider? {
        switch self {
        case .all:         return nil
        case .antigravity: return .antigravity
        case .codex:       return .codex
        case .claude:      return .claude
        }
    }

    public var activeProviders: [AgentProvider] {
        switch self {
        case .all:         return [.antigravity, .codex, .claude]
        case .antigravity: return [.antigravity]
        case .codex:       return [.codex]
        case .claude:      return [.claude]
        }
    }
}

/// Ranking metric toggle for project list ordering.
public enum ProjectUsageSortMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case tokens
    case cost

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tokens: return "按 Token"
        case .cost:   return "按费用"
        }
    }

    public var toggled: ProjectUsageSortMode {
        self == .tokens ? .cost : .tokens
    }
}

/// Per-model share inside a single agent's contribution to a project.
public struct ProjectModelBreakdown: Identifiable, Equatable, Sendable {
    public var id: String { modelName }
    public let modelName: String
    public let totalTokens: Int
    public let estimatedCostUSD: Double
    public let shareOfProviderTokens: Double

    public init(
        modelName: String,
        totalTokens: Int,
        estimatedCostUSD: Double,
        shareOfProviderTokens: Double
    ) {
        self.modelName = modelName
        self.totalTokens = max(0, totalTokens)
        self.estimatedCostUSD = max(0, estimatedCostUSD)
        self.shareOfProviderTokens = min(max(shareOfProviderTokens, 0), 1)
    }
}

/// Per-agent share inside a single project entry (drives the stacked color bar and expanded breakdown).
public struct ProjectProviderBreakdown: Identifiable, Equatable, Sendable {
    public var id: String { provider.rawValue }
    public let provider: AgentProvider
    public let totalTokens: Int
    public let cachedTokens: Int
    public let uncachedTokens: Int
    public let estimatedCostUSD: Double
    public let cacheSavingsUSD: Double
    public let sessionCount: Int
    public let shareOfProjectTokens: Double
    public let models: [ProjectModelBreakdown]

    public var primaryModelName: String? {
        models.first?.modelName
    }

    public var cacheHitRate: Double {
        guard totalTokens > 0 else { return 0 }
        return min(1.0, Double(cachedTokens) / Double(totalTokens))
    }

    public init(
        provider: AgentProvider,
        totalTokens: Int,
        cachedTokens: Int,
        uncachedTokens: Int,
        estimatedCostUSD: Double,
        cacheSavingsUSD: Double,
        sessionCount: Int,
        shareOfProjectTokens: Double,
        models: [ProjectModelBreakdown] = []
    ) {
        self.provider = provider
        self.totalTokens = max(0, totalTokens)
        self.cachedTokens = max(0, cachedTokens)
        self.uncachedTokens = max(0, uncachedTokens)
        self.estimatedCostUSD = max(0, estimatedCostUSD)
        self.cacheSavingsUSD = max(0, cacheSavingsUSD)
        self.sessionCount = max(0, sessionCount)
        self.shareOfProjectTokens = min(max(shareOfProjectTokens, 0), 1)
        self.models = models
    }
}

/// Aggregated token, cache, and USD valuation record for a single local project (or the unattributed bucket).
public struct ProjectUsageEntry: Identifiable, Equatable, Sendable {
    public static let unattributedID = "__supermonitor_unattributed__"

    public let id: String
    public let displayName: String
    public let canonicalPath: String?
    public let isUnattributed: Bool
    public let totalTokens: Int
    public let cachedTokens: Int
    public let uncachedTokens: Int
    public let estimatedCostUSD: Double
    public let cacheSavingsUSD: Double
    public let sessionCount: Int
    public let lastActiveAt: Date
    public let providerBreakdowns: [ProjectProviderBreakdown]

    public var cacheHitRate: Double {
        guard totalTokens > 0 else { return 0 }
        return min(1.0, Double(cachedTokens) / Double(totalTokens))
    }

    public init(
        id: String,
        displayName: String,
        canonicalPath: String?,
        isUnattributed: Bool,
        totalTokens: Int,
        cachedTokens: Int,
        uncachedTokens: Int,
        estimatedCostUSD: Double,
        cacheSavingsUSD: Double,
        sessionCount: Int,
        lastActiveAt: Date,
        providerBreakdowns: [ProjectProviderBreakdown]
    ) {
        self.id = id
        self.displayName = displayName
        self.canonicalPath = canonicalPath
        self.isUnattributed = isUnattributed
        self.totalTokens = max(0, totalTokens)
        self.cachedTokens = max(0, cachedTokens)
        self.uncachedTokens = max(0, uncachedTokens)
        self.estimatedCostUSD = max(0, estimatedCostUSD)
        self.cacheSavingsUSD = max(0, cacheSavingsUSD)
        self.sessionCount = max(0, sessionCount)
        self.lastActiveAt = lastActiveAt
        self.providerBreakdowns = providerBreakdowns
    }
}

/// Complete cross-agent project consumption snapshot for the UI.
public struct ProjectUsageReport: Equatable, Sendable {
    public let range: ProjectUsageTimeRange
    public let filter: ProjectUsageProviderFilter
    public let sortMode: ProjectUsageSortMode
    public let projects: [ProjectUsageEntry]
    public let unattributed: ProjectUsageEntry?

    public var grandTotalTokens: Int {
        projects.reduce(0) { $0 + $1.totalTokens } + (unattributed?.totalTokens ?? 0)
    }

    public var grandTotalCachedTokens: Int {
        projects.reduce(0) { $0 + $1.cachedTokens } + (unattributed?.cachedTokens ?? 0)
    }

    public var grandTotalCostUSD: Double {
        projects.reduce(0) { $0 + $1.estimatedCostUSD } + (unattributed?.estimatedCostUSD ?? 0)
    }

    public var grandTotalCacheSavingsUSD: Double {
        projects.reduce(0) { $0 + $1.cacheSavingsUSD } + (unattributed?.cacheSavingsUSD ?? 0)
    }

    public var grandCacheHitRate: Double {
        guard grandTotalTokens > 0 else { return 0 }
        return min(1.0, Double(grandTotalCachedTokens) / Double(grandTotalTokens))
    }

    public var maxProjectTokens: Int {
        projects.map(\.totalTokens).max() ?? 0
    }

    public var maxProjectCostUSD: Double {
        projects.map(\.estimatedCostUSD).max() ?? 0
    }

    public var hasData: Bool {
        grandTotalTokens > 0
    }

    public init(
        range: ProjectUsageTimeRange,
        filter: ProjectUsageProviderFilter,
        sortMode: ProjectUsageSortMode,
        projects: [ProjectUsageEntry],
        unattributed: ProjectUsageEntry?
    ) {
        self.range = range
        self.filter = filter
        self.sortMode = sortMode
        self.projects = projects
        self.unattributed = unattributed
    }

    public static let empty = ProjectUsageReport(
        range: .all,
        filter: .all,
        sortMode: .tokens,
        projects: [],
        unattributed: nil
    )
}

/// Pure path normalization & ephemeral chat detection helpers shared across all local log parsers.
public enum ProjectPathNormalizer {
    /// Normalizes a `file://` URI or raw filesystem path into a clean canonical POSIX path.
    /// Returns `nil` for empty, malformed, or sentinel values like `outside-of-project`.
    public static func normalizeRawPath(_ raw: String?) -> String? {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.lowercased() == "outside-of-project" {
            return nil
        }
        if trimmed.hasPrefix("file://") {
            if let url = URL(string: trimmed), url.isFileURL {
                trimmed = url.path
            } else {
                trimmed = String(trimmed.dropFirst("file://".count))
                trimmed = trimmed.removingPercentEncoding ?? trimmed
            }
        } else if trimmed.contains("%20") || trimmed.contains("%") {
            trimmed = trimmed.removingPercentEncoding ?? trimmed
        }

        // Standardize redundant slashes and trailing slash (except root "/").
        let standardized = (trimmed as NSString).standardizingPath
        guard standardized.hasPrefix("/"), standardized.count > 1 else {
            return nil
        }
        return standardized
    }

    /// Parses Antigravity's `workspace_uris` JSON array column (e.g. `["file:///Users/.../Projects/SuperMonitor"]`).
    public static func parseWorkspaceURIsJSON(_ rawJSON: String?) -> String? {
        guard let raw = rawJSON?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("["),
           let data = raw.data(using: .utf8),
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            for item in arr {
                if let normalized = normalizeRawPath(item) {
                    return normalized
                }
            }
            return nil
        }
        return normalizeRawPath(raw)
    }

    /// Identifies non-project scratch/temporary chat directories (e.g. Codex ephemeral chats, `/tmp`, home root).
    public static func isTemporaryChatPath(_ path: String) -> Bool {
        let lower = path.lowercased()
        if lower.contains("/documents/codex/") || lower.hasSuffix("/documents/codex") {
            return true
        }
        if lower.hasPrefix("/tmp/") || lower == "/tmp"
            || lower.hasPrefix("/private/tmp/") || lower == "/private/tmp"
            || lower.hasPrefix("/var/folders/")
            || lower.contains("/.gemini/antigravity/scratch")
            || lower.contains("/.gemini/antigravity/brain") {
            return true
        }
        // Bare user home directory (`/Users/<name>`) is not a specific project.
        let parts = path.split(separator: "/")
        if parts.count == 2 && parts[0].lowercased() == "users" {
            return true
        }
        return false
    }

    public static func displayName(for canonicalPath: String) -> String {
        let name = URL(fileURLWithPath: canonicalPath).lastPathComponent
        return name.isEmpty ? canonicalPath : name
    }
}

/// Pure, unit-testable aggregator that merges per-project token & USD stats across Antigravity, Codex, and Claude.
public enum ProjectUsageAggregator {
    private struct ModelAccumulator {
        var totalTokens: Int = 0
        var costUSD: Double = 0
    }

    private struct ProviderAccumulator {
        var totalTokens: Int = 0
        var cachedTokens: Int = 0
        var uncachedTokens: Int = 0
        var costUSD: Double = 0
        var savingsUSD: Double = 0
        var sessionIDs: Set<String> = []
        var byModel: [String: ModelAccumulator] = [:]
    }

    private struct ProjectAccumulator {
        let id: String
        let displayName: String
        let canonicalPath: String?
        let isUnattributed: Bool
        var totalTokens: Int = 0
        var cachedTokens: Int = 0
        var uncachedTokens: Int = 0
        var costUSD: Double = 0
        var savingsUSD: Double = 0
        var sessionIDs: Set<String> = []
        var lastActiveAt: Date = .distantPast
        var byProvider: [AgentProvider: ProviderAccumulator] = [:]
    }

    public static func aggregate(
        eventsByProvider: [AgentProvider: [TokenUsageEvent]],
        ratesByProvider: [AgentProvider: [ModelPricingRate]],
        range: ProjectUsageTimeRange,
        filter: ProjectUsageProviderFilter = .all,
        sortMode: ProjectUsageSortMode = .tokens,
        now: Date = Date()
    ) -> ProjectUsageReport {
        let cutoff: Date? = range.duration.map { now.addingTimeInterval(-$0) }
        var buckets: [String: ProjectAccumulator] = [:]

        for provider in filter.activeProviders {
            guard let events = eventsByProvider[provider], !events.isEmpty else { continue }
            let rates = ratesByProvider[provider] ?? []
            let effectiveRates = rates.isEmpty ? [ModelPricingRate.defaultFallback(for: provider)] : rates

            for event in events {
                if let cutoff, event.timestamp < cutoff { continue }
                guard event.totalTokens > 0 else { continue }

                let normalizedPath: String?
                if let rawPath = event.projectPath,
                   let cleaned = ProjectPathNormalizer.normalizeRawPath(rawPath),
                   !ProjectPathNormalizer.isTemporaryChatPath(cleaned) {
                    normalizedPath = cleaned
                } else {
                    normalizedPath = nil
                }

                let key = normalizedPath ?? ProjectUsageEntry.unattributedID
                let isUnattributed = (normalizedPath == nil)

                let rate = TokenTrendAggregator.resolveRate(
                    for: event.model,
                    from: effectiveRates,
                    fallbackProvider: provider
                )
                let cost = rate.costUSD(
                    uncachedInput: event.uncachedInputTokens,
                    cacheRead: event.cacheReadTokens,
                    cacheWrite: event.cacheWriteTokens,
                    output: event.outputTokens
                )
                let savings = rate.cacheSavingsUSD(cacheRead: event.cacheReadTokens)
                let total = event.totalTokens
                let cached = event.cachedTokens
                let uncached = max(0, total - cached)

                var acc = buckets[key] ?? ProjectAccumulator(
                    id: key,
                    displayName: normalizedPath.map(ProjectPathNormalizer.displayName(for:)) ?? "未归属 / 临时对话",
                    canonicalPath: normalizedPath,
                    isUnattributed: isUnattributed
                )

                acc.totalTokens += total
                acc.cachedTokens += cached
                acc.uncachedTokens += uncached
                acc.costUSD += cost
                acc.savingsUSD += savings
                if event.timestamp > acc.lastActiveAt {
                    acc.lastActiveAt = event.timestamp
                }
                if let sid = event.sessionID, !sid.isEmpty {
                    let scopedSID = "\(provider.rawValue):\(sid)"
                    acc.sessionIDs.insert(scopedSID)
                }

                var pAcc = acc.byProvider[provider] ?? ProviderAccumulator()
                pAcc.totalTokens += total
                pAcc.cachedTokens += cached
                pAcc.uncachedTokens += uncached
                pAcc.costUSD += cost
                pAcc.savingsUSD += savings
                if let sid = event.sessionID, !sid.isEmpty {
                    pAcc.sessionIDs.insert(sid)
                }
                if let cleanModel = normalizedModelName(event.model) {
                    var mAcc = pAcc.byModel[cleanModel] ?? ModelAccumulator()
                    mAcc.totalTokens += total
                    mAcc.costUSD += cost
                    pAcc.byModel[cleanModel] = mAcc
                }
                acc.byProvider[provider] = pAcc

                buckets[key] = acc
            }
        }

        func finalize(_ acc: ProjectAccumulator) -> ProjectUsageEntry {
            let breakdowns: [ProjectProviderBreakdown] = acc.byProvider
                .map { provider, pAcc in
                    let share = acc.totalTokens > 0 ? Double(pAcc.totalTokens) / Double(acc.totalTokens) : 0
                    let modelTotal = pAcc.byModel.values.reduce(0) { $0 + $1.totalTokens }
                    let modelDenominator = modelTotal > 0 ? modelTotal : pAcc.totalTokens
                    let models: [ProjectModelBreakdown] = pAcc.byModel
                        .map { name, mAcc in
                            let mShare = modelDenominator > 0 ? Double(mAcc.totalTokens) / Double(modelDenominator) : 0
                            return ProjectModelBreakdown(
                                modelName: name,
                                totalTokens: mAcc.totalTokens,
                                estimatedCostUSD: mAcc.costUSD,
                                shareOfProviderTokens: mShare
                            )
                        }
                        .sorted { lhs, rhs in
                            if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
                            return lhs.modelName < rhs.modelName
                        }
                    return ProjectProviderBreakdown(
                        provider: provider,
                        totalTokens: pAcc.totalTokens,
                        cachedTokens: pAcc.cachedTokens,
                        uncachedTokens: pAcc.uncachedTokens,
                        estimatedCostUSD: pAcc.costUSD,
                        cacheSavingsUSD: pAcc.savingsUSD,
                        sessionCount: max(pAcc.sessionIDs.count, pAcc.totalTokens > 0 ? 1 : 0),
                        shareOfProjectTokens: share,
                        models: models
                    )
                }
                .sorted { lhs, rhs in
                    if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
                    return lhs.provider.rawValue < rhs.provider.rawValue
                }

            return ProjectUsageEntry(
                id: acc.id,
                displayName: acc.displayName,
                canonicalPath: acc.canonicalPath,
                isUnattributed: acc.isUnattributed,
                totalTokens: acc.totalTokens,
                cachedTokens: acc.cachedTokens,
                uncachedTokens: acc.uncachedTokens,
                estimatedCostUSD: acc.costUSD,
                cacheSavingsUSD: acc.savingsUSD,
                sessionCount: max(acc.sessionIDs.count, acc.totalTokens > 0 ? 1 : 0),
                lastActiveAt: acc.lastActiveAt,
                providerBreakdowns: breakdowns
            )
        }

        let unattributedEntry = buckets.removeValue(forKey: ProjectUsageEntry.unattributedID).map(finalize)

        var projectEntries = buckets.values.map(finalize)
        projectEntries.sort { lhs, rhs in
            switch sortMode {
            case .tokens:
                if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
                if lhs.estimatedCostUSD != rhs.estimatedCostUSD { return lhs.estimatedCostUSD > rhs.estimatedCostUSD }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            case .cost:
                if abs(lhs.estimatedCostUSD - rhs.estimatedCostUSD) > 0.0001 {
                    return lhs.estimatedCostUSD > rhs.estimatedCostUSD
                }
                if lhs.totalTokens != rhs.totalTokens { return lhs.totalTokens > rhs.totalTokens }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
        }

        return ProjectUsageReport(
            range: range,
            filter: filter,
            sortMode: sortMode,
            projects: projectEntries,
            unattributed: unattributedEntry
        )
    }

    /// Filters out empty or synthetic placeholder model identifiers (e.g. `<synthetic>`).
    private static func normalizedModelName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("<") && trimmed.hasSuffix(">") {
            return nil
        }
        return trimmed
    }
}
