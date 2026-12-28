import Foundation

/// Selectable time ranges for the token & cache-hit trend chart.
public enum TrendTimeRange: String, CaseIterable, Identifiable, Codable, Sendable {
    case m30
    case h1
    case h24
    case d7
    case d30

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .m30: return "30m"
        case .h1:  return "1h"
        case .h24: return "24h"
        case .d7:  return "7d"
        case .d30: return "30d"
        }
    }

    public var totalDuration: TimeInterval {
        switch self {
        case .m30: return 30 * 60
        case .h1:  return 60 * 60
        case .h24: return 24 * 60 * 60
        case .d7:  return 7 * 24 * 60 * 60
        case .d30: return 30 * 24 * 60 * 60
        }
    }

    public var bucketDuration: TimeInterval {
        switch self {
        case .m30: return 2 * 60         // 15 buckets (2m each)
        case .h1:  return 3 * 60         // 20 buckets (3m each)
        case .h24: return 60 * 60        // 24 buckets (1h each)
        case .d7:  return 6 * 60 * 60    // 28 buckets (6h each)
        case .d30: return 24 * 60 * 60   // 30 buckets (1d each)
        }
    }

    public var bucketCount: Int {
        max(1, Int(round(totalDuration / bucketDuration)))
    }
}

/// USD per 1,000,000 tokens pricing rate calibrated directly from `codexbar cost --json`.
public struct ModelPricingRate: Identifiable, Codable, Equatable, Sendable {
    public var id: String { modelName }
    public let modelName: String
    public let inputPerMillionUSD: Double
    public let cacheReadPerMillionUSD: Double
    public let outputPerMillionUSD: Double
    public let isCalibratedFromCodexBar: Bool

    public func costUSD(uncachedInput: Int, cacheRead: Int, cacheWrite: Int, output: Int) -> Double {
        let m = 1_000_000.0
        let inCost = Double(max(0, uncachedInput)) / m * inputPerMillionUSD
        let cacheReadCost = Double(max(0, cacheRead)) / m * cacheReadPerMillionUSD
        // Cache creation typically bills at ~1.25x input when present (Anthropic).
        let cacheWriteCost = Double(max(0, cacheWrite)) / m * (inputPerMillionUSD * 1.25)
        let outCost = Double(max(0, output)) / m * outputPerMillionUSD
        return max(0, inCost + cacheReadCost + cacheWriteCost + outCost)
    }

    /// Dollars saved by prompt cache hits compared to paying full uncached input token rates.
    public func cacheSavingsUSD(cacheRead: Int) -> Double {
        let delta = max(0, inputPerMillionUSD - cacheReadPerMillionUSD)
        return Double(max(0, cacheRead)) / 1_000_000.0 * delta
    }

    public init(
        modelName: String,
        inputPerMillionUSD: Double,
        cacheReadPerMillionUSD: Double,
        outputPerMillionUSD: Double,
        isCalibratedFromCodexBar: Bool
    ) {
        self.modelName = modelName
        self.inputPerMillionUSD = max(0, inputPerMillionUSD)
        self.cacheReadPerMillionUSD = max(0, cacheReadPerMillionUSD)
        self.outputPerMillionUSD = max(0, outputPerMillionUSD)
        self.isCalibratedFromCodexBar = isCalibratedFromCodexBar
    }

    public static func defaultFallback(for provider: AgentProvider) -> ModelPricingRate {
        switch provider {
        case .antigravity:
            return ModelPricingRate(
                modelName: "gemini-4-neon",
                inputPerMillionUSD: 3.00,
                cacheReadPerMillionUSD: 0.15,
                outputPerMillionUSD: 15.00,
                isCalibratedFromCodexBar: false
            )
        case .codex:
            return ModelPricingRate(
                modelName: "codex-default",
                inputPerMillionUSD: 1.50,
                cacheReadPerMillionUSD: 0.15,
                outputPerMillionUSD: 12.00,
                isCalibratedFromCodexBar: false
            )
        case .claude:
            return ModelPricingRate(
                modelName: "claude-sonnet",
                inputPerMillionUSD: 3.00,
                cacheReadPerMillionUSD: 0.30,
                outputPerMillionUSD: 15.00,
                isCalibratedFromCodexBar: false
            )
        case .gemini:
            return ModelPricingRate(
                modelName: "gemini-app",
                inputPerMillionUSD: 0,
                cacheReadPerMillionUSD: 0,
                outputPerMillionUSD: 0,
                isCalibratedFromCodexBar: false
            )
        }
    }
}

/// A single local token usage event parsed from Antigravity / Codex / Claude session logs.
public struct TokenUsageEvent: Equatable, Sendable {
    public let timestamp: Date
    public let model: String?
    public let uncachedInputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    /// Normalized canonical project root path (e.g. `/Users/.../Projects/SuperMonitor`), or `nil` for unattributed chats.
    public let projectPath: String?
    /// Unique conversation/session identifier for per-project session counting.
    public let sessionID: String?

    /// 口径 A Line 1: Total tokens processed (input + output + cache read + cache write).
    public var totalTokens: Int {
        max(0, uncachedInputTokens) + max(0, outputTokens) + max(0, cacheReadTokens) + max(0, cacheWriteTokens)
    }

    /// 口径 A Line 2: Tokens served from prompt cache.
    public var cachedTokens: Int {
        max(0, cacheReadTokens)
    }

    public init(
        timestamp: Date,
        model: String? = nil,
        uncachedInputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int,
        cacheWriteTokens: Int = 0,
        projectPath: String? = nil,
        sessionID: String? = nil
    ) {
        self.timestamp = timestamp
        self.model = model
        self.uncachedInputTokens = max(0, uncachedInputTokens)
        self.outputTokens = max(0, outputTokens)
        self.cacheReadTokens = max(0, cacheReadTokens)
        self.cacheWriteTokens = max(0, cacheWriteTokens)
        self.projectPath = projectPath
        self.sessionID = sessionID
    }
}

/// Aggregated bucket for Swift Charts dual-line rendering & USD hover valuation.
public struct TokenTrendBucket: Identifiable, Equatable, Sendable {
    public var id: Date { timestamp }
    public let timestamp: Date
    public let totalTokens: Int
    public let cachedTokens: Int
    public let estimatedCostUSD: Double
    public let cacheSavingsUSD: Double

    public var uncachedTokens: Int {
        max(0, totalTokens - cachedTokens)
    }

    public var cacheHitRate: Double {
        guard totalTokens > 0 else { return 0 }
        return min(1.0, Double(cachedTokens) / Double(totalTokens))
    }

    public init(
        timestamp: Date,
        totalTokens: Int,
        cachedTokens: Int,
        estimatedCostUSD: Double = 0,
        cacheSavingsUSD: Double = 0
    ) {
        self.timestamp = timestamp
        self.totalTokens = max(0, totalTokens)
        self.cachedTokens = max(0, min(totalTokens, cachedTokens))
        self.estimatedCostUSD = max(0, estimatedCostUSD)
        self.cacheSavingsUSD = max(0, cacheSavingsUSD)
    }
}

public struct TokenTrendSeries: Equatable, Sendable {
    public let provider: AgentProvider
    public let range: TrendTimeRange
    public let buckets: [TokenTrendBucket]
    public let modelRates: [ModelPricingRate]

    public var sumTotalTokens: Int {
        buckets.reduce(0) { $0 + $1.totalTokens }
    }

    public var sumCachedTokens: Int {
        buckets.reduce(0) { $0 + $1.cachedTokens }
    }

    public var sumUncachedTokens: Int {
        max(0, sumTotalTokens - sumCachedTokens)
    }

    public var sumCostUSD: Double {
        buckets.reduce(0) { $0 + $1.estimatedCostUSD }
    }

    public var sumCacheSavingsUSD: Double {
        buckets.reduce(0) { $0 + $1.cacheSavingsUSD }
    }

    public var cacheHitRate: Double {
        guard sumTotalTokens > 0 else { return 0 }
        return min(1.0, Double(sumCachedTokens) / Double(sumTotalTokens))
    }

    public var hasData: Bool {
        sumTotalTokens > 0
    }

    public init(
        provider: AgentProvider,
        range: TrendTimeRange,
        buckets: [TokenTrendBucket],
        modelRates: [ModelPricingRate] = []
    ) {
        self.provider = provider
        self.range = range
        self.buckets = buckets
        self.modelRates = modelRates
    }
}

/// Persisted quota % snapshot used for Gemini App (where raw token/cache counts are not exposed by Google).
public struct QuotaHistorySample: Codable, Identifiable, Equatable, Sendable {
    public var id: Date { timestamp }
    public let timestamp: Date
    public let provider: AgentProvider
    public let primaryUsedPercent: Double
    public let secondaryUsedPercent: Double?

    public init(
        timestamp: Date,
        provider: AgentProvider,
        primaryUsedPercent: Double,
        secondaryUsedPercent: Double?
    ) {
        self.timestamp = timestamp
        self.provider = provider
        self.primaryUsedPercent = min(max(primaryUsedPercent, 0), 100)
        self.secondaryUsedPercent = secondaryUsedPercent.map { min(max($0, 0), 100) }
    }
}

/// Daily row parsed from `codexbar cost --json` used to dynamically calibrate exact per-1M token USD pricing.
public struct CodexBarDailyCostRow: Equatable, Sendable {
    public let date: String
    public let modelsUsed: [String]
    public let inputTokens: Int
    public let cacheReadTokens: Int
    public let outputTokens: Int
    public let reasoningTokens: Int
    public let totalCostUSD: Double

    public init(
        date: String,
        modelsUsed: [String],
        inputTokens: Int,
        cacheReadTokens: Int,
        outputTokens: Int,
        reasoningTokens: Int = 0,
        totalCostUSD: Double
    ) {
        self.date = date
        self.modelsUsed = modelsUsed
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.totalCostUSD = totalCostUSD
    }
}

/// Derives exact USD/1M token pricing rates directly from `codexbar cost --json` daily rows.
public enum CodexBarPricingCalibrator {
    /// Solves exact (input, cacheRead, output) $/1M rates per model from single-model days reported by `codexbar cost`.
    /// - Parameter inputIncludesCache: `true` for Codex/OpenAI rows (where `inputTokens` includes `cacheReadTokens`),
    ///   `false` for Antigravity/Claude rows (where `inputTokens` is uncached input only).
    public static func calibrate(
        rows: [CodexBarDailyCostRow],
        provider: AgentProvider,
        inputIncludesCache: Bool
    ) -> [ModelPricingRate] {
        // Group single-model days by normalized model name.
        var grouped: [String: [CodexBarDailyCostRow]] = [:]
        var allModelsInOrder: [String] = []

        for row in rows {
            for m in row.modelsUsed where !allModelsInOrder.contains(m) {
                allModelsInOrder.append(m)
            }
            if row.modelsUsed.count == 1, let model = row.modelsUsed.first, row.totalCostUSD > 0 {
                grouped[model, default: []].append(row)
            }
        }

        var rates: [ModelPricingRate] = []

        for (model, modelRows) in grouped {
            if let exact = solveExactThreeRates(rows: modelRows, inputIncludesCache: inputIncludesCache) {
                rates.append(
                    ModelPricingRate(
                        modelName: model,
                        inputPerMillionUSD: exact.input,
                        cacheReadPerMillionUSD: exact.cache,
                        outputPerMillionUSD: exact.output,
                        isCalibratedFromCodexBar: true
                    )
                )
            } else if let scaled = solveRatioCalibratedRates(
                rows: modelRows,
                provider: provider,
                inputIncludesCache: inputIncludesCache
            ) {
                rates.append(
                    ModelPricingRate(
                        modelName: model,
                        inputPerMillionUSD: scaled.input,
                        cacheReadPerMillionUSD: scaled.cache,
                        outputPerMillionUSD: scaled.output,
                        isCalibratedFromCodexBar: true
                    )
                )
            }
        }

        // Preserve deterministic ordering (most recently seen primary model first).
        let orderMap = Dictionary(uniqueKeysWithValues: allModelsInOrder.reversed().enumerated().map { ($1, $0) })
        rates.sort { (orderMap[$0.modelName] ?? 999) < (orderMap[$1.modelName] ?? 999) }

        if rates.isEmpty {
            return [ModelPricingRate.defaultFallback(for: provider)]
        }
        return rates
    }

    /// Attempts exact 3x3 normal-equation solution for (input, cacheRead, output) $/1M tokens.
    private static func solveExactThreeRates(
        rows: [CodexBarDailyCostRow],
        inputIncludesCache: Bool
    ) -> (input: Double, cache: Double, output: Double)? {
        guard rows.count >= 3 else { return nil }

        let features: [[Double]] = rows.map { row in
            let uncachedIn = inputIncludesCache ? max(0, row.inputTokens - row.cacheReadTokens) : row.inputTokens
            let outTotal = row.outputTokens + row.reasoningTokens
            return [
                Double(uncachedIn) / 1_000_000.0,
                Double(row.cacheReadTokens) / 1_000_000.0,
                Double(outTotal) / 1_000_000.0
            ]
        }
        let targets = rows.map(\.totalCostUSD)

        // Normal equations: (X^T X) * p = X^T y
        var ata = Array(repeating: Array(repeating: 0.0, count: 3), count: 3)
        var aty = Array(repeating: 0.0, count: 3)
        for k in 0..<rows.count {
            for i in 0..<3 {
                aty[i] += features[k][i] * targets[k]
                for j in 0..<3 {
                    ata[i][j] += features[k][i] * features[k][j]
                }
            }
        }

        guard let p = solve3x3(ata, aty) else { return nil }
        // Sanity check: rates must be positive, cache <= input <= output, and residual error tiny.
        guard p[0] > 0.01, p[1] >= 0, p[2] >= p[0], p[1] <= p[0] else { return nil }

        let maxRelErr = zip(features, targets).map { x, y -> Double in
            let pred = x[0] * p[0] + x[1] * p[1] + x[2] * p[2]
            return abs(pred - y) / max(0.01, y)
        }.max() ?? 1.0

        guard maxRelErr < 0.03 else { return nil }
        return (roundCents(p[0]), roundCents(p[1]), roundCents(p[2]))
    }

    /// Fallback when < 3 single-model days exist: solves scale factor `k` against standard ratio (1 : 0.1 : 8)
    /// so total computed cost matches `codexbar cost` with zero aggregate error.
    private static func solveRatioCalibratedRates(
        rows: [CodexBarDailyCostRow],
        provider: AgentProvider,
        inputIncludesCache: Bool
    ) -> (input: Double, cache: Double, output: Double)? {
        let cacheRatio: Double = (provider == .antigravity) ? 0.05 : 0.10
        let outputRatio: Double = (provider == .codex) ? 8.0 : 5.0

        var weightedUnits = 0.0
        var totalCost = 0.0
        for row in rows {
            let uncachedIn = inputIncludesCache ? max(0, row.inputTokens - row.cacheReadTokens) : row.inputTokens
            let outTotal = row.outputTokens + row.reasoningTokens
            let units = (Double(uncachedIn)
                + Double(row.cacheReadTokens) * cacheRatio
                + Double(outTotal) * outputRatio) / 1_000_000.0
            weightedUnits += units
            totalCost += row.totalCostUSD
        }
        guard weightedUnits > 0.0001, totalCost > 0 else { return nil }
        let inputRate = totalCost / weightedUnits
        return (
            roundCents(inputRate),
            roundCents(inputRate * cacheRatio),
            roundCents(inputRate * outputRatio)
        )
    }

    private static func solve3x3(_ matrix: [[Double]], _ rhs: [Double]) -> [Double]? {
        var m = (0..<3).map { i in matrix[i] + [rhs[i]] }
        for i in 0..<3 {
            // Partial pivoting
            var pivotRow = i
            for r in (i + 1)..<3 where abs(m[r][i]) > abs(m[pivotRow][i]) {
                pivotRow = r
            }
            if pivotRow != i {
                m.swapAt(i, pivotRow)
            }
            let piv = m[i][i]
            guard abs(piv) > 1e-12 else { return nil }
            for k in i..<4 { m[i][k] /= piv }
            for r in 0..<3 where r != i {
                let factor = m[r][i]
                for k in i..<4 { m[r][k] -= factor * m[i][k] }
            }
        }
        return [m[0][3], m[1][3], m[2][3]]
    }

    private static func roundCents(_ value: Double) -> Double {
        (value * 1000.0).rounded() / 1000.0
    }
}

/// Pure, unit-testable bucketing aggregator for TokenUsageEvent lists across all 5 TrendTimeRanges.
public enum TokenTrendAggregator {
    public static func aggregate(
        events: [TokenUsageEvent],
        provider: AgentProvider,
        range: TrendTimeRange,
        modelRates: [ModelPricingRate] = [],
        now: Date = Date()
    ) -> TokenTrendSeries {
        let effectiveRates = modelRates.isEmpty ? [ModelPricingRate.defaultFallback(for: provider)] : modelRates
        let step = range.bucketDuration
        let count = range.bucketCount
        let alignedEndEpoch = floor(now.timeIntervalSince1970 / step) * step + step
        let startEpoch = alignedEndEpoch - Double(count) * step

        var totals = Array(repeating: 0, count: count)
        var cached = Array(repeating: 0, count: count)
        var costs = Array(repeating: 0.0, count: count)
        var savings = Array(repeating: 0.0, count: count)

        for event in events {
            let t = event.timestamp.timeIntervalSince1970
            guard t >= startEpoch && t <= alignedEndEpoch else { continue }
            let idx = min(count - 1, max(0, Int((t - startEpoch) / step)))
            let rate = resolveRate(for: event.model, from: effectiveRates, fallbackProvider: provider)

            totals[idx] += event.totalTokens
            cached[idx] += event.cachedTokens
            costs[idx] += rate.costUSD(
                uncachedInput: event.uncachedInputTokens,
                cacheRead: event.cacheReadTokens,
                cacheWrite: event.cacheWriteTokens,
                output: event.outputTokens
            )
            savings[idx] += rate.cacheSavingsUSD(cacheRead: event.cacheReadTokens)
        }

        var buckets: [TokenTrendBucket] = []
        buckets.reserveCapacity(count)
        for i in 0..<count {
            let bucketDate = Date(timeIntervalSince1970: startEpoch + Double(i) * step)
            buckets.append(
                TokenTrendBucket(
                    timestamp: bucketDate,
                    totalTokens: totals[i],
                    cachedTokens: cached[i],
                    estimatedCostUSD: costs[i],
                    cacheSavingsUSD: savings[i]
                )
            )
        }

        return TokenTrendSeries(
            provider: provider,
            range: range,
            buckets: buckets,
            modelRates: effectiveRates
        )
    }

    public static func resolveRate(
        for model: String?,
        from rates: [ModelPricingRate],
        fallbackProvider: AgentProvider
    ) -> ModelPricingRate {
        if let model, !model.isEmpty {
            let lower = model.lowercased()
            if let exact = rates.first(where: { $0.modelName.lowercased() == lower }) {
                return exact
            }
            if let prefixMatch = rates.first(where: {
                lower.hasPrefix($0.modelName.lowercased()) || $0.modelName.lowercased().hasPrefix(lower)
            }) {
                return prefixMatch
            }
        }
        return rates.first ?? ModelPricingRate.defaultFallback(for: fallbackProvider)
    }
}
