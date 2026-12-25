import Foundation

/// A single normalized quota window (e.g. 5-hour rolling window, weekly quota, session limit).
public struct QuotaWindow: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let provider: AgentProvider
    public let groupName: String
    public let title: String
    public let windowMinutes: Int?
    public let usedPercent: Double
    public let resetsAt: Date?
    public let resetDescription: String?

    public var clampedUsedPercent: Double {
        min(max(usedPercent, 0), 100)
    }

    public var remainingPercent: Double {
        max(0, min(100, 100 - clampedUsedPercent))
    }

    public var healthLevel: QuotaHealthLevel {
        if remainingPercent <= 10 { return .critical }
        if remainingPercent <= 25 { return .warning }
        return .healthy
    }

    public init(
        id: String,
        provider: AgentProvider,
        groupName: String,
        title: String,
        windowMinutes: Int?,
        usedPercent: Double,
        resetsAt: Date?,
        resetDescription: String?
    ) {
        self.id = id
        self.provider = provider
        self.groupName = groupName
        self.title = title
        self.windowMinutes = windowMinutes
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.resetDescription = resetDescription
    }
}

public enum QuotaDisplayStyle: String, CaseIterable, Codable, Sendable {
    case capsuleBar
    case radialRings

    public var displayName: String {
        switch self {
        case .capsuleBar:  return "能量条"
        case .radialRings: return "圆环"
        }
    }

    public var symbolName: String {
        switch self {
        case .capsuleBar:  return "chart.bar.fill"
        case .radialRings: return "circle.circle"
        }
    }

    public var toggled: QuotaDisplayStyle {
        self == .capsuleBar ? .radialRings : .capsuleBar
    }

    public static func defaultStyle(for provider: AgentProvider) -> QuotaDisplayStyle {
        switch provider {
        case .antigravity: return .radialRings
        case .gemini, .codex, .claude: return .capsuleBar
        }
    }
}

public enum QuotaHealthLevel: String, Codable, Sendable {
    case healthy
    case warning
    case critical
}

public struct ResetCreditSummary: Codable, Equatable, Sendable {
    public let availableCount: Int
    public let nextExpiresAt: Date?
    public let title: String?

    public init(availableCount: Int, nextExpiresAt: Date?, title: String?) {
        self.availableCount = availableCount
        self.nextExpiresAt = nextExpiresAt
        self.title = title
    }
}

public enum ProviderFetchState: Equatable, Sendable {
    case idle
    case loading
    case ready(ProviderQuotaReport)
    case disconnected(title: String, detail: String)
    case error(message: String, isRateLimited: Bool)
}

/// Normalized quota report for a single provider, shared across macOS app and future iOS WidgetKit targets.
public struct ProviderQuotaReport: Codable, Equatable, Sendable {
    public let provider: AgentProvider
    public let source: String
    public let planName: String?
    public let dataConfidence: String?
    public let windows: [QuotaWindow]
    public let resetCredits: ResetCreditSummary?
    public let updatedAt: Date

    /// The tightest (lowest remaining %) window, used for quick visual indicators on the orb sector rim.
    public var tightestWindow: QuotaWindow? {
        windows.min(by: { $0.remainingPercent < $1.remainingPercent })
    }

    public var primaryRemainingPercent: Double? {
        tightestWindow?.remainingPercent
    }

    public init(
        provider: AgentProvider,
        source: String,
        planName: String?,
        dataConfidence: String?,
        windows: [QuotaWindow],
        resetCredits: ResetCreditSummary?,
        updatedAt: Date
    ) {
        self.provider = provider
        self.source = source
        self.planName = planName
        self.dataConfidence = dataConfidence
        self.windows = windows
        self.resetCredits = resetCredits
        self.updatedAt = updatedAt
    }
}
