import Foundation

/// Persistent user preferences for low-quota alerts (macOS notifications + native in-process iMessage).
public struct AlertSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var warningThresholdPercent: Double
    public var criticalThresholdPercent: Double
    public var notifyOnResetRecovery: Bool
    public var enableMacOSNotification: Bool
    public var enableIMessage: Bool
    public var iMessageRecipient: String
    public var mutedProviders: Set<AgentProvider>

    public init(
        isEnabled: Bool = true,
        warningThresholdPercent: Double = 20,
        criticalThresholdPercent: Double = 10,
        notifyOnResetRecovery: Bool = true,
        enableMacOSNotification: Bool = true,
        enableIMessage: Bool = false,
        iMessageRecipient: String = "",
        mutedProviders: Set<AgentProvider> = []
    ) {
        self.isEnabled = isEnabled
        self.warningThresholdPercent = warningThresholdPercent
        self.criticalThresholdPercent = criticalThresholdPercent
        self.notifyOnResetRecovery = notifyOnResetRecovery
        self.enableMacOSNotification = enableMacOSNotification
        self.enableIMessage = enableIMessage
        self.iMessageRecipient = iMessageRecipient
        self.mutedProviders = mutedProviders
    }

    public static let `default` = AlertSettings()
}

public enum QuotaAlertKind: String, Codable, Equatable, Sendable {
    case warning
    case critical
    case recovered
}

public struct QuotaAlertEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: AgentProvider
    public let windowID: String
    public let windowTitle: String
    public let remainingPercent: Double
    public let resetsAt: Date?
    public let kind: QuotaAlertKind

    public var title: String {
        switch kind {
        case .critical:
            return "🚨 \(provider.displayName) 额度告急"
        case .warning:
            return "⚠️ \(provider.displayName) 额度偏低"
        case .recovered:
            return "✅ \(provider.displayName) 额度已重置"
        }
    }

    public var body: String {
        let pctStr = "\(Int(remainingPercent.rounded()))%"
        switch kind {
        case .critical, .warning:
            if let resetsAt {
                return "\(windowTitle) 仅剩 \(pctStr)，预计 \(Self.clockFormatter.string(from: resetsAt)) 重置。"
            }
            return "\(windowTitle) 仅剩 \(pctStr)，请注意控制消耗。"
        case .recovered:
            return "\(windowTitle) 已恢复至 \(pctStr)，可以继续满血使用。"
        }
    }

    public init(
        id: String,
        provider: AgentProvider,
        windowID: String,
        windowTitle: String,
        remainingPercent: Double,
        resetsAt: Date?,
        kind: QuotaAlertKind
    ) {
        self.id = id
        self.provider = provider
        self.windowID = windowID
        self.windowTitle = windowTitle
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
        self.kind = kind
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}

/// Pure, unit-testable stateful evaluator that deduplicates low-quota alerts per `(windowID, resetCycle, kind)`
/// so each reset period alerts at most once per severity level.
public struct QuotaAlertEvaluator: Sendable {
    public private(set) var sentAlertKeys: Set<String>
    public private(set) var lowWindowsTracked: Set<String>

    public init(sentAlertKeys: Set<String> = [], lowWindowsTracked: Set<String> = []) {
        self.sentAlertKeys = sentAlertKeys
        self.lowWindowsTracked = lowWindowsTracked
    }

    public mutating func evaluate(
        report: ProviderQuotaReport,
        settings: AlertSettings
    ) -> [QuotaAlertEvent] {
        guard settings.isEnabled else { return [] }
        guard !settings.mutedProviders.contains(report.provider) else { return [] }

        let warnThreshold = max(1, min(95, settings.warningThresholdPercent))
        let critThreshold = max(1, min(warnThreshold, settings.criticalThresholdPercent))

        var emitted: [QuotaAlertEvent] = []

        for window in report.windows {
            let remaining = window.remainingPercent
            // Bucket reset timestamp to nearest 5 minutes to absorb minor server clock jitter.
            let resetBucket: Int = window.resetsAt.map { Int(($0.timeIntervalSince1970 / 300.0).rounded()) } ?? 0
            let warnKey = "\(window.id)|\(resetBucket)|warning"
            let critKey = "\(window.id)|\(resetBucket)|critical"

            if remaining <= critThreshold {
                lowWindowsTracked.insert(window.id)
                if !sentAlertKeys.contains(critKey) {
                    sentAlertKeys.insert(critKey)
                    sentAlertKeys.insert(warnKey) // Don't follow up with a lower-severity warning in same cycle
                    emitted.append(
                        QuotaAlertEvent(
                            id: critKey,
                            provider: report.provider,
                            windowID: window.id,
                            windowTitle: window.title,
                            remainingPercent: remaining,
                            resetsAt: window.resetsAt,
                            kind: .critical
                        )
                    )
                }
            } else if remaining <= warnThreshold {
                lowWindowsTracked.insert(window.id)
                if !sentAlertKeys.contains(warnKey) {
                    sentAlertKeys.insert(warnKey)
                    emitted.append(
                        QuotaAlertEvent(
                            id: warnKey,
                            provider: report.provider,
                            windowID: window.id,
                            windowTitle: window.title,
                            remainingPercent: remaining,
                            resetsAt: window.resetsAt,
                            kind: .warning
                        )
                    )
                }
            } else if remaining >= 95.0 && lowWindowsTracked.contains(window.id) {
                lowWindowsTracked.remove(window.id)
                if settings.notifyOnResetRecovery {
                    let recKey = "\(window.id)|\(resetBucket)|recovered"
                    if !sentAlertKeys.contains(recKey) {
                        sentAlertKeys.insert(recKey)
                        emitted.append(
                            QuotaAlertEvent(
                                id: recKey,
                                provider: report.provider,
                                windowID: window.id,
                                windowTitle: window.title,
                                remainingPercent: remaining,
                                resetsAt: window.resetsAt,
                                kind: .recovered
                            )
                        )
                    }
                }
            }
        }

        return emitted
    }
}
