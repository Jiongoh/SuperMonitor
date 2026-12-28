import AppKit
import ApplicationServices
import Combine
import Foundation
import SuperMonitorCore

@MainActor
final class MonitorStore: ObservableObject {
    @Published private(set) var states: [AgentProvider: ProviderFetchState]
    @Published private(set) var tokenTrends: [AgentProvider: TokenTrendSeries] = [:]
    @Published private(set) var quotaHistories: [AgentProvider: [QuotaHistorySample]] = [:]
    @Published var selectedTrendRange: TrendTimeRange {
        didSet {
            UserDefaults.standard.set(selectedTrendRange.rawValue, forKey: Self.trendRangeDefaultsKey)
            Task { await refreshTrends() }
        }
    }
    @Published private(set) var workingProviders: Set<AgentProvider> = []
    @Published private(set) var demoBreathingProviders: Set<AgentProvider> = []
    @Published var selectedProvider: AgentProvider?
    @Published var isDetailPresented: Bool = false
    @Published var isShowingAlertSettings: Bool = false
    @Published var isShowingUpdatePanel: Bool = false
    @Published var isShowingProjectUsage: Bool = false
    @Published private(set) var projectUsageReport: ProjectUsageReport = .empty
    @Published private(set) var isLoadingProjectUsage: Bool = false
    @Published var projectUsageRange: ProjectUsageTimeRange {
        didSet {
            UserDefaults.standard.set(projectUsageRange.rawValue, forKey: Self.projectUsageRangeDefaultsKey)
            Task { await refreshProjectUsage() }
        }
    }
    @Published var projectUsageFilter: ProjectUsageProviderFilter = .all {
        didSet {
            Task { await refreshProjectUsage() }
        }
    }
    @Published var projectUsageSortMode: ProjectUsageSortMode = .tokens {
        didSet {
            Task { await refreshProjectUsage() }
        }
    }
    @Published private(set) var updateState: AppUpdateState = .idle
    @Published var autoCheckUpdates: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckUpdates, forKey: Self.autoCheckUpdatesDefaultsKey)
        }
    }
    @Published var skippedUpdateVersion: String? {
        didSet {
            UserDefaults.standard.set(skippedUpdateVersion, forKey: Self.skippedUpdateVersionDefaultsKey)
        }
    }
    let currentAppVersion: String
    let githubRepo: String
    @Published var isOrbHovered: Bool = false
    @Published var hoveredProvider: AgentProvider?
    @Published var isDraggingOrb: Bool = false
    @Published var isOrbSettling: Bool = false
    @Published var alertSettings: AlertSettings {
        didSet {
            saveAlertSettings(alertSettings)
        }
    }
    @Published private(set) var isAccessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var dismissedAccessibilityBanner: Bool {
        didSet {
            UserDefaults.standard.set(dismissedAccessibilityBanner, forKey: Self.dismissedAccessibilityBannerKey)
        }
    }
    @Published private(set) var iMessagePermission: IMessagePermissionStatus = .notDetermined
    @Published private(set) var localIMessageAccount: LocalIMessageAccountInfo = LocalIMessageAccountInfo(
        primaryAlias: nil,
        allAliases: [],
        isOnline: false
    )
    /// Continuous morph factor: 0.0 = 180° docked fan (4×45°), 1.0 = full 360° spinning wheel (4×90°).
    @Published var orbMorph: Double = 0.0
    /// Continuous center orientation angle (SwiftUI degrees) of the 4-sector fan.
    @Published var orbMidAngleDeg: Double = 180.0
    /// Local SwiftUI clipping rect representing the active screen boundary inside the 360° panel.
    @Published var orbClipRect: CGRect = CGRect(x: 0, y: 0, width: 272, height: 272)
    @Published var dockPosition: OrbDockPosition {
        didSet {
            saveDockPosition(dockPosition)
            onDockPositionChanged?(dockPosition)
        }
    }
    @Published var forcePhysicalScreenEdge: Bool {
        didSet {
            UserDefaults.standard.set(forcePhysicalScreenEdge, forKey: Self.forceEdgeDefaultsKey)
            onForcePhysicalEdgeChanged?(forcePhysicalScreenEdge)
        }
    }
    @Published private(set) var providerDisplayStyles: [AgentProvider: QuotaDisplayStyle] {
        didSet {
            saveDisplayStyles(providerDisplayStyles)
        }
    }
    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var lastFullRefreshAt: Date?

    // Reserved placeholders for upcoming phases (no background side effects in v1).
    let claudePlaceholderConfig = FutureFeaturePlaceholders.ClaudeAdapterConfig.placeholderDefault
    let historyPlaceholderConfig = FutureFeaturePlaceholders.HistoryTrendConfig.placeholderDefault
    let alertPlaceholderConfig = FutureFeaturePlaceholders.LowQuotaAlertConfig.placeholderDefault
    let widgetPlaceholderConfig = FutureFeaturePlaceholders.WidgetBridgeConfig.placeholderDefault

    var onSelectionChanged: ((AgentProvider?) -> Void)?
    var onDockPositionChanged: ((OrbDockPosition) -> Void)?
    var onForcePhysicalEdgeChanged: ((Bool) -> Void)?

    /// Whether the orb should expand from its compact resting state into full interactive size.
    var isOrbActivated: Bool {
        isOrbHovered || isDetailPresented || isDraggingOrb || isOrbSettling || orbMorph > 0.01
    }

    var hasAnyWorkingProvider: Bool {
        !workingProviders.isEmpty || !demoBreathingProviders.isEmpty
    }

    func isWorking(_ provider: AgentProvider) -> Bool {
        workingProviders.contains(provider) || demoBreathingProviders.contains(provider)
    }

    var hasVisibleAvailableUpdate: GitHubReleaseInfo? {
        guard let release = updateState.availableRelease else { return nil }
        if skippedUpdateVersion == release.tagName { return nil }
        return release
    }

    private let collector: CodexBarCollector
    private let activityDetector: AgentActivityDetector
    private let historyStore: LocalTokenHistoryStore
    private let notificationDispatcher: NotificationDispatcher
    private let appUpdater: AppUpdater
    private var alertEvaluator: QuotaAlertEvaluator
    private var refreshLoopTask: Task<Void, Never>?
    private var activityLoopTask: Task<Void, Never>?
    private var updateCheckLoopTask: Task<Void, Never>?
    private var demoBreathingTask: Task<Void, Never>?
    private var lastFetchAt: [AgentProvider: Date] = [:]
    /// Anti-flicker hysteresis: counts consecutive idle ticks before turning a working light OFF.
    private var consecutiveIdleTicks: [AgentProvider: Int] = [:]

    private static let dockDefaultsKey = "SuperMonitor.OrbDockPosition.v1"
    private static let forceEdgeDefaultsKey = "SuperMonitor.ForcePhysicalScreenEdge.v1"
    private static let displayStylesDefaultsKey = "SuperMonitor.ProviderDisplayStyles.v1"
    private static let trendRangeDefaultsKey = "SuperMonitor.TrendTimeRange.v1"
    private static let alertSettingsDefaultsKey = "SuperMonitor.AlertSettings.v1"
    private static let sentAlertKeysDefaultsKey = "SuperMonitor.SentAlertKeys.v1"
    private static let autoCheckUpdatesDefaultsKey = "SuperMonitor.AutoCheckUpdates.v1"
    private static let skippedUpdateVersionDefaultsKey = "SuperMonitor.SkippedUpdateVersion.v1"
    private static let hasPromptedAccessibilityKey = "SuperMonitor.HasPromptedAccessibility.v1"
    private static let dismissedAccessibilityBannerKey = "SuperMonitor.DismissedAccessibilityBanner.v1"
    private static let projectUsageRangeDefaultsKey = "SuperMonitor.ProjectUsageRange.v1"

    init(
        collector: CodexBarCollector = CodexBarCollector(),
        activityDetector: AgentActivityDetector = AgentActivityDetector(),
        historyStore: LocalTokenHistoryStore = LocalTokenHistoryStore(),
        notificationDispatcher: NotificationDispatcher = NotificationDispatcher(),
        appUpdater: AppUpdater = AppUpdater()
    ) {
        self.collector = collector
        self.activityDetector = activityDetector
        self.historyStore = historyStore
        self.notificationDispatcher = notificationDispatcher
        self.appUpdater = appUpdater
        let rawVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentAppVersion = (rawVersion?.isEmpty == false) ? rawVersion! : "0.1.0"
        let rawRepo = (Bundle.main.object(forInfoDictionaryKey: "SuperMonitorGitHubRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.githubRepo = (rawRepo?.isEmpty == false) ? rawRepo! : AppUpdater.defaultGitHubRepo
        if UserDefaults.standard.object(forKey: Self.autoCheckUpdatesDefaultsKey) != nil {
            self.autoCheckUpdates = UserDefaults.standard.bool(forKey: Self.autoCheckUpdatesDefaultsKey)
        } else {
            self.autoCheckUpdates = true
        }
        self.skippedUpdateVersion = UserDefaults.standard.string(forKey: Self.skippedUpdateVersionDefaultsKey)
        self.dismissedAccessibilityBanner = UserDefaults.standard.bool(forKey: Self.dismissedAccessibilityBannerKey)
        self.alertSettings = Self.loadAlertSettings()
        let savedSentKeys = Set(UserDefaults.standard.stringArray(forKey: Self.sentAlertKeysDefaultsKey) ?? [])
        self.alertEvaluator = QuotaAlertEvaluator(sentAlertKeys: savedSentKeys)
        let loadedDock = Self.loadDockPosition()
        self.dockPosition = loadedDock
        self.orbMidAngleDeg = Self.dockedMidAngle(for: loadedDock.edge)
        self.forcePhysicalScreenEdge = UserDefaults.standard.bool(forKey: Self.forceEdgeDefaultsKey)
        self.providerDisplayStyles = Self.loadDisplayStyles()
        if let rawRange = UserDefaults.standard.string(forKey: Self.trendRangeDefaultsKey),
           let range = TrendTimeRange(rawValue: rawRange) {
            self.selectedTrendRange = range
        } else {
            self.selectedTrendRange = .h24
        }
        if let rawProjRange = UserDefaults.standard.string(forKey: Self.projectUsageRangeDefaultsKey),
           let projRange = ProjectUsageTimeRange(rawValue: rawProjRange) {
            self.projectUsageRange = projRange
        } else {
            self.projectUsageRange = .all
        }

        var initial: [AgentProvider: ProviderFetchState] = [:]
        for provider in AgentProvider.allCases {
            initial[provider] = .loading
        }
        self.states = initial
    }

    func start() {
        guard refreshLoopTask == nil else { return }

        Task {
            await refreshIMessagePermissionStatus()
            await refreshTrends()
            await refreshAll(force: true)
        }

        // First-launch native macOS Accessibility prompt (runs at most once, auto-registers SuperMonitor in Settings).
        if !AXIsProcessTrusted() && !UserDefaults.standard.bool(forKey: Self.hasPromptedAccessibilityKey) {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1400))
                guard let self, !Task.isCancelled else { return }
                UserDefaults.standard.set(true, forKey: Self.hasPromptedAccessibilityKey)
                self.requestAccessibilityPermission()
            }
        }

        // Conservative background scheduler: checks every 60s and only refreshes providers whose individual interval elapsed.
        refreshLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { break }
                await self.refreshDueProviders()
            }
        }

        // Quiet background GitHub Releases update checker (8s after launch, then every 6 hours).
        updateCheckLoopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                guard let self else { break }
                if self.autoCheckUpdates && !self.updateState.isBusy {
                    await self.checkForUpdates(userInitiated: false)
                }
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }

        // Real-time 100% local activity monitor (every 0.6s) with instant-ON & 2-tick debounced-OFF hysteresis.
        activityLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let trusted = AXIsProcessTrusted()
                if self.isAccessibilityTrusted != trusted {
                    self.isAccessibilityTrusted = trusted
                }
                let previousWorking = self.workingProviders
                let detected = await self.activityDetector.detectWorkingProviders()
                let now = Date()

                let rawActive = detected

                // Fast-ON (0ms delay), Debounced-OFF (requires 2 consecutive idle ticks = ~1.2s) to eliminate flickering!
                var stabilized = Set<AgentProvider>()
                for provider in AgentProvider.allCases {
                    if rawActive.contains(provider) {
                        self.consecutiveIdleTicks[provider] = 0
                        stabilized.insert(provider)
                    } else if previousWorking.contains(provider) {
                        let idleCount = (self.consecutiveIdleTicks[provider] ?? 0) + 1
                        self.consecutiveIdleTicks[provider] = idleCount
                        if idleCount < 2 {
                            stabilized.insert(provider)
                        }
                    } else {
                        self.consecutiveIdleTicks[provider] = 0
                    }
                }

                if self.workingProviders != stabilized {
                    self.workingProviders = stabilized
                }

                // When an agent finishes a working turn, refresh local token trends immediately
                // and refresh CLI quota if the last fetch was > 45s ago.
                let justFinished = previousWorking.subtracting(stabilized)
                if !justFinished.isEmpty {
                    Task { [weak self] in
                        await self?.refreshTrends()
                        if self?.isShowingProjectUsage == true {
                            await self?.refreshProjectUsage()
                        }
                    }
                }
                for provider in justFinished where provider.isEnabledByDefault && !provider.usesBrowserCookies {
                    let last = self.lastFetchAt[provider] ?? .distantPast
                    if now.timeIntervalSince(last) >= 45 {
                        Task { [weak self] in
                            try? await Task.sleep(for: .seconds(1.5))
                            await self?.refresh(provider: provider, force: false)
                        }
                    }
                }

                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    func stop() {
        refreshLoopTask?.cancel()
        refreshLoopTask = nil
        activityLoopTask?.cancel()
        activityLoopTask = nil
        updateCheckLoopTask?.cancel()
        updateCheckLoopTask = nil
        demoBreathingTask?.cancel()
        demoBreathingTask = nil
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !updateState.isBusy else { return }
        if userInitiated {
            skippedUpdateVersion = nil
            updateState = .checking
        }
        let result = await appUpdater.checkForUpdates()
        if !userInitiated, case .error = result {
            // Keep background failures quiet so they don't disturb normal quota monitoring.
            if case .idle = updateState { return }
            return
        }
        updateState = result
    }

    func installAvailableUpdate() async {
        guard let release = updateState.availableRelease, !updateState.isBusy else { return }
        let outcome = await appUpdater.downloadAndInstall(release: release) { [weak self] nextState in
            Task { @MainActor [weak self] in
                self?.updateState = nextState
            }
        }

        switch outcome {
        case .success:
            let isDev = await appUpdater.isRunningDevBuild
            if isDev {
                updateState = .upToDate(checkedAt: Date(), latestVersion: "\(release.tagName)（已更新 /Applications 版本）")
            } else {
                // Give UI a brief moment to show the final state before handing off to the swap script.
                try? await Task.sleep(for: .milliseconds(350))
                stop()
                NSApp.terminate(nil)
            }
        case .failure(let err):
            updateState = .error(err.localizedDescription)
        }
    }

    func skipUpdateVersion(_ tagName: String) {
        skippedUpdateVersion = tagName
    }

    func openUpdatePanel(triggerCheck: Bool = false) {
        if selectedProvider == nil {
            selectedProvider = .antigravity
        }
        isShowingAlertSettings = false
        isShowingProjectUsage = false
        isShowingUpdatePanel = true
        if !isDetailPresented {
            onSelectionChanged?(selectedProvider)
        }
        if triggerCheck {
            Task { await checkForUpdates(userInitiated: true) }
        }
    }

    func openProjectUsagePanel() {
        if selectedProvider == nil {
            selectedProvider = .antigravity
        }
        isShowingAlertSettings = false
        isShowingUpdatePanel = false
        isShowingProjectUsage = true
        if !isDetailPresented {
            onSelectionChanged?(selectedProvider)
        }
        Task { await refreshProjectUsage() }
    }

    func refreshProjectUsage() async {
        isLoadingProjectUsage = true
        let range = projectUsageRange
        let filter = projectUsageFilter
        let sortMode = projectUsageSortMode
        let report = await historyStore.projectUsageReport(
            range: range,
            filter: filter,
            sortMode: sortMode
        )
        // Guard against stale async completion if user changed filters mid-flight.
        if projectUsageRange == range && projectUsageFilter == filter && projectUsageSortMode == sortMode {
            projectUsageReport = report
        }
        isLoadingProjectUsage = false
    }

    /// Preview all 4 brand-color breathing lights simultaneously for 8 seconds.
    func triggerBreathingLightDemo(durationSeconds: Double = 8) {
        demoBreathingTask?.cancel()
        demoBreathingProviders = Set(AgentProvider.allCases)
        demoBreathingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(durationSeconds))
            guard !Task.isCancelled, let self else { return }
            self.demoBreathingProviders = []
        }
    }

    func toggleSelection(_ provider: AgentProvider) {
        if selectedProvider == provider && isDetailPresented {
            closePanel()
        } else {
            selectedProvider = provider
            // If this provider hasn't fetched yet, trigger a fresh read on click.
            if case .idle = states[provider] ?? .idle {
                Task { await refresh(provider: provider, force: true) }
            }
            Task { await refreshTrends(for: provider) }
            onSelectionChanged?(selectedProvider)
        }
    }

    func selectProvider(_ provider: AgentProvider) {
        selectedProvider = provider
        isShowingAlertSettings = false
        isShowingUpdatePanel = false
        isShowingProjectUsage = false
        Task { await refreshTrends(for: provider) }
        if !isDetailPresented {
            onSelectionChanged?(selectedProvider)
        }
    }

    func closePanel() {
        guard selectedProvider != nil || isDetailPresented else { return }
        onSelectionChanged?(nil)
    }

    func finishClosingPanel() {
        isDetailPresented = false
        isShowingAlertSettings = false
        isShowingUpdatePanel = false
        isShowingProjectUsage = false
        selectedProvider = nil
    }

    func snapToCorner(_ corner: ScreenCornerDock) {
        dockPosition = .corner(corner)
    }

    func refreshAll(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        for provider in AgentProvider.allCases where provider.isEnabledByDefault {
            if case .idle = states[provider] ?? .idle {
                states[provider] = .loading
            }
        }

        let results = await collector.fetchAll(force: force)
        let now = Date()
        for (provider, state) in results {
            applyFetchedState(state, for: provider, at: now)
            if provider.isEnabledByDefault {
                lastFetchAt[provider] = now
            }
        }
        lastFullRefreshAt = now
    }

    func refresh(provider: AgentProvider, force: Bool = true) async {
        if provider.isEnabledByDefault {
            states[provider] = .loading
        }
        let state = await collector.fetchProvider(provider, force: force)
        let now = Date()
        applyFetchedState(state, for: provider, at: now)
        if provider.isEnabledByDefault {
            lastFetchAt[provider] = now
        }
        await refreshTrends(for: provider)
    }

    func refreshTrends(for targetProvider: AgentProvider? = nil) async {
        let range = selectedTrendRange
        let providers = targetProvider.map { [$0] } ?? AgentProvider.allCases
        for provider in providers {
            if provider == .gemini {
                let samples = await historyStore.quotaHistory(for: provider, range: range)
                quotaHistories[provider] = samples
            } else {
                let series = await historyStore.tokenSeries(for: provider, range: range)
                tokenTrends[provider] = series
            }
        }
    }

    private func refreshDueProviders() async {
        let now = Date()
        for provider in AgentProvider.allCases where provider.isEnabledByDefault {
            let last = lastFetchAt[provider] ?? .distantPast
            if now.timeIntervalSince(last) >= provider.recommendedRefreshInterval {
                let state = await collector.fetchProvider(provider, force: false)
                applyFetchedState(state, for: provider, at: now)
                lastFetchAt[provider] = now
            }
        }
    }

    private func applyFetchedState(_ state: ProviderFetchState, for provider: AgentProvider, at now: Date) {
        states[provider] = state
        if case .ready(let report) = state {
            // Evaluate low-quota / reset-recovery alerts with strict per-reset-cycle deduplication.
            let events = alertEvaluator.evaluate(report: report, settings: alertSettings)
            if !events.isEmpty {
                saveSentAlertKeys(alertEvaluator.sentAlertKeys)
                let currentSettings = alertSettings
                Task { [weak self] in
                    guard let self else { return }
                    for event in events {
                        _ = await self.notificationDispatcher.dispatch(event: event, settings: currentSettings)
                    }
                }
            }

            Task { [weak self] in
                guard let self else { return }
                await self.historyStore.recordQuotaReport(report)
                if provider == .gemini {
                    let samples = await self.historyStore.quotaHistory(for: provider, range: self.selectedTrendRange)
                    self.quotaHistories[provider] = samples
                }
            }
        }
    }

    func requestAccessibilityPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilityPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshIMessagePermissionStatus() async {
        iMessagePermission = await notificationDispatcher.checkIMessagePermission(promptUser: false)
        localIMessageAccount = await notificationDispatcher.detectLocalIMessageAccount(allowAppleScriptFallback: true)
    }

    func requestIMessagePermission() async {
        iMessagePermission = await notificationDispatcher.checkIMessagePermission(promptUser: true)
        localIMessageAccount = await notificationDispatcher.detectLocalIMessageAccount(allowAppleScriptFallback: true)
    }

    func sendTestAlert() async -> DispatchReport {
        let report = await notificationDispatcher.sendTestAlert(settings: alertSettings)
        await refreshIMessagePermissionStatus()
        return report
    }

    private static func loadAlertSettings() -> AlertSettings {
        guard let data = UserDefaults.standard.data(forKey: alertSettingsDefaultsKey),
              let decoded = try? JSONDecoder().decode(AlertSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    private func saveAlertSettings(_ settings: AlertSettings) {
        if let encoded = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(encoded, forKey: Self.alertSettingsDefaultsKey)
        }
    }

    private func saveSentAlertKeys(_ keys: Set<String>) {
        // Cap stored keys to most recent 200 entries to keep UserDefaults tiny.
        let capped = Array(keys.prefix(200))
        UserDefaults.standard.set(capped, forKey: Self.sentAlertKeysDefaultsKey)
    }

    func state(for provider: AgentProvider) -> ProviderFetchState {
        states[provider] ?? .idle
    }

    func displayStyle(for provider: AgentProvider) -> QuotaDisplayStyle {
        providerDisplayStyles[provider] ?? QuotaDisplayStyle.defaultStyle(for: provider)
    }

    func toggleDisplayStyle(for provider: AgentProvider) {
        providerDisplayStyles[provider] = displayStyle(for: provider).toggled
    }

    func setDisplayStyle(_ style: QuotaDisplayStyle, for provider: AgentProvider) {
        providerDisplayStyles[provider] = style
    }

    private static func loadDisplayStyles() -> [AgentProvider: QuotaDisplayStyle] {
        var styles: [AgentProvider: QuotaDisplayStyle] = [:]
        for provider in AgentProvider.allCases {
            styles[provider] = QuotaDisplayStyle.defaultStyle(for: provider)
        }
        guard let data = UserDefaults.standard.data(forKey: displayStylesDefaultsKey),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else {
            return styles
        }
        for (k, v) in raw {
            if let provider = AgentProvider(rawValue: k),
               let style = QuotaDisplayStyle(rawValue: v) {
                styles[provider] = style
            }
        }
        return styles
    }

    private func saveDisplayStyles(_ styles: [AgentProvider: QuotaDisplayStyle]) {
        let raw = Dictionary(uniqueKeysWithValues: styles.map { ($0.key.rawValue, $0.value.rawValue) })
        if let encoded = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(encoded, forKey: Self.displayStylesDefaultsKey)
        }
    }

    static func dockedMidAngle(for edge: DockEdge) -> Double {
        switch edge {
        case .left:   return 0.0   // Visible semicircle faces East (-90°..+90°)
        case .top:    return 90.0  // Visible semicircle faces South (0°..180°)
        case .right:  return 180.0 // Visible semicircle faces West (90°..270°)
        case .bottom: return 270.0 // Visible semicircle faces North (180°..360°)
        }
    }

    private static func loadDockPosition() -> OrbDockPosition {
        guard let data = UserDefaults.standard.data(forKey: dockDefaultsKey),
              let decoded = try? JSONDecoder().decode(OrbDockPosition.self, from: data) else {
            return .corner(.bottomRight)
        }
        return decoded
    }

    private func saveDockPosition(_ position: OrbDockPosition) {
        if let encoded = try? JSONEncoder().encode(position) {
            UserDefaults.standard.set(encoded, forKey: Self.dockDefaultsKey)
        }
    }
}
