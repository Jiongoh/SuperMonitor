import Foundation

/// Reserved integration contracts for upcoming phases:
/// - Phase 2: Historical trend persistence & macOS low-quota alerts
/// - Phase 3: Optional iOS WidgetKit / Live Activity sync & Claude CLI adapter
public enum FutureFeaturePlaceholders {
    public struct ClaudeAdapterConfig: Codable, Equatable, Sendable {
        public var isEnabled: Bool
        public var preferCLIOverWeb: Bool

        public init(isEnabled: Bool = false, preferCLIOverWeb: Bool = true) {
            self.isEnabled = isEnabled
            self.preferCLIOverWeb = preferCLIOverWeb
        }

        public static let placeholderDefault = ClaudeAdapterConfig(
            isEnabled: false,
            preferCLIOverWeb: true
        )
    }

    public struct HistoryTrendConfig: Codable, Equatable, Sendable {
        public var isEnabled: Bool
        public var retentionDays: Int

        public init(isEnabled: Bool = false, retentionDays: Int = 30) {
            self.isEnabled = isEnabled
            self.retentionDays = retentionDays
        }

        public static let placeholderDefault = HistoryTrendConfig()
    }

    public struct LowQuotaAlertConfig: Codable, Equatable, Sendable {
        public var isEnabled: Bool
        public var warningThresholdPercent: Double
        public var criticalThresholdPercent: Double

        public init(
            isEnabled: Bool = false,
            warningThresholdPercent: Double = 20,
            criticalThresholdPercent: Double = 10
        ) {
            self.isEnabled = isEnabled
            self.warningThresholdPercent = warningThresholdPercent
            self.criticalThresholdPercent = criticalThresholdPercent
        }

        public static let placeholderDefault = LowQuotaAlertConfig()
    }

    public struct WidgetBridgeConfig: Codable, Equatable, Sendable {
        public var isEnabled: Bool
        public var appGroupIdentifier: String

        public init(
            isEnabled: Bool = false,
            appGroupIdentifier: String = "group.com.jiong.SuperMonitor"
        ) {
            self.isEnabled = isEnabled
            self.appGroupIdentifier = appGroupIdentifier
        }

        public static let placeholderDefault = WidgetBridgeConfig()
    }
}
