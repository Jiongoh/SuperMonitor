import SuperMonitorCore
import SwiftUI

/// Expandable Apple-vibrancy × shadcn/ui quota panel anchored beside the orb.
/// Supports independent per-agent style switching between Capsule Bar (方案 C) and Radial Rings (方案 D).
struct QuotaDetailPanelView: View {
    /// Gaussian shadow with radius 16 + y-offset 6 reaches ~44pt before fading to 0% alpha.
    /// Keeping a 48pt transparent inset guarantees zero rectangular shadow clipping on any side.
    static let shadowInset: CGFloat = 48

    @ObservedObject var store: MonitorStore
    var onClose: () -> Void

    @Namespace private var tabIndicatorNamespace

    private var activeProvider: AgentProvider {
        store.selectedProvider ?? .antigravity
    }

    private var activeState: ProviderFetchState {
        store.state(for: activeProvider)
    }

    private var activeDisplayStyle: QuotaDisplayStyle {
        store.displayStyle(for: activeProvider)
    }

    private var presented: Bool {
        store.isDetailPresented
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
                .padding(.horizontal, 16)
                .padding(.top, 15)
                .padding(.bottom, 12)

            tabsSection
                .padding(.horizontal, 16)
                .padding(.bottom, 12)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    if store.isShowingAlertSettings {
                        AlertSettingsView(store: store) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.isShowingAlertSettings = false
                            }
                        }
                    } else if store.isShowingUpdatePanel {
                        UpdatePanelView(store: store) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.isShowingUpdatePanel = false
                            }
                        }
                    } else if store.isShowingProjectUsage {
                        ProjectUsageView(store: store) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                store.isShowingProjectUsage = false
                            }
                        }
                    } else {
                        if let release = store.hasVisibleAvailableUpdate {
                            updateAvailableBanner(release)
                        }

                        if activeProvider == .gemini && !store.isAccessibilityTrusted && !store.dismissedAccessibilityBanner {
                            accessibilityPermissionBanner
                        }

                        contentBody

                        TokenTrendChartView(
                            provider: activeProvider,
                            selectedRange: $store.selectedTrendRange,
                            tokenSeries: store.tokenTrends[activeProvider],
                            quotaSamples: store.quotaHistories[activeProvider] ?? []
                        )
                    }
                }
                .id(panelContentIdentity)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.98)),
                    removal: .opacity
                ))
                .animation(.easeOut(duration: 0.18), value: activeProvider)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: activeDisplayStyle)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: store.isShowingAlertSettings)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: store.isShowingUpdatePanel)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: store.isShowingProjectUsage)
                .padding(16)
            }
            .frame(maxHeight: 590)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.75)

            footerSection
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .frame(width: 392)
        .background(
            AppleGlassPanelSurface(
                cornerRadius: 21,
                accentTint: store.isWorking(activeProvider) ? activeProvider.brandThemeColor : nil
            )
        )
        // Two-layer Apple HIG shadow (tight contact + soft ambient) that fades cleanly to 0% well inside shadowInset.
        .shadow(color: .black.opacity(presented ? 0.20 : 0.0), radius: 4, x: 0, y: 1)
        .shadow(color: .black.opacity(presented ? 0.34 : 0.0), radius: 16, x: 0, y: 6)
        .scaleEffect(presented ? 1.0 : 0.93, anchor: popoverAnchor)
        .offset(x: presented ? 0 : hiddenOffset.width, y: presented ? 0 : hiddenOffset.height)
        .opacity(presented ? 1.0 : 0.0)
        .animation(presented ? ShadcnMotion.popoverOpen : ShadcnMotion.popoverClose, value: presented)
        .padding(Self.shadowInset)
        .preferredColorScheme(.dark)
    }

    private var popoverAnchor: UnitPoint {
        switch store.dockPosition.edge {
        case .right:  return .trailing
        case .left:   return .leading
        case .top:    return .top
        case .bottom: return .bottom
        }
    }

    private var hiddenOffset: CGSize {
        let shift: CGFloat = 14
        switch store.dockPosition.edge {
        case .right:  return CGSize(width: shift, height: 0)
        case .left:   return CGSize(width: -shift, height: 0)
        case .top:    return CGSize(width: 0, height: -shift)
        case .bottom: return CGSize(width: 0, height: shift)
        }
    }

    // MARK: - Header (with dedicated per-agent Capsule / Radial Rings toggle button)

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                let working = store.isWorking(activeProvider)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(activeProvider.brandThemeColor.opacity(working ? 0.22 : 0.14))
                    .frame(width: 34, height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                activeProvider.brandThemeColor.opacity(working ? 0.60 : 0.34),
                                lineWidth: 0.85
                            )
                    )
                AgentBrandIcon(
                    provider: activeProvider,
                    size: 18,
                    color: activeProvider.brandThemeColor,
                    useBrandGradient: activeProvider.isMulticolorBrand
                )
                .shadow(
                    color: activeProvider.brandGlowColor.opacity(working ? 0.55 : 0.25),
                    radius: working ? 5 : 2.5
                )
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(activeProvider.displayName)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(ShadcnTokens.foreground)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    statusBadge
                }

                HStack(spacing: 5) {
                    if store.isWorking(activeProvider) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color(hex: 0x4ADE80))
                                .frame(width: 5.5, height: 5.5)
                                .shadow(color: Color(hex: 0x4ADE80).opacity(0.75), radius: 3)
                            Text("工作中")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color(hex: 0x86EFAC))
                        }
                        .fixedSize(horizontal: true, vertical: false)

                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(ShadcnTokens.subtleForeground)
                    }

                    Text(subtitleLine)
                        .font(.system(size: 11))
                        .foregroundStyle(ShadcnTokens.mutedForeground)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                // Dedicated per-agent view style switcher (方案 C 能量条 ↔ 方案 D 圆环)
                styleToggleButton

                ShadcnIconButton(
                    systemName: "arrow.clockwise",
                    helpText: "立即刷新 \(activeProvider.displayName) 额度",
                    variant: .secondary,
                    isSpinning: isCurrentLoading
                ) {
                    Task {
                        await store.refresh(provider: activeProvider, force: true)
                    }
                }

                ShadcnIconButton(
                    systemName: "xmark",
                    helpText: "收起面板 (Esc)",
                    variant: .ghost
                ) {
                    onClose()
                }
            }
        }
    }

    private var styleToggleButton: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                store.toggleDisplayStyle(for: activeProvider)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: activeDisplayStyle.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                Text(activeDisplayStyle.displayName)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(ShadcnTokens.foreground)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: ShadcnTokens.radiusSM, style: .continuous)
                    .fill(Color.white.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: ShadcnTokens.radiusSM, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
            )
        }
        .buttonStyle(ShadcnPressableStyle(pressedScale: 0.92))
        .help("为 \(activeProvider.displayName) 切换视图：当前「\(activeDisplayStyle.displayName)」，点击切为「\(activeDisplayStyle.toggled.displayName)」")
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch activeState {
        case .ready(let report):
            if let plan = report.planName, !plan.isEmpty {
                ShadcnBadge(text: plan.capitalized, variant: .secondary)
            }
        case .disconnected:
            ShadcnBadge(text: "未连接", variant: .outline)
        case .error(_, let isRateLimited):
            ShadcnBadge(text: isRateLimited ? "限流退避" : "异常", variant: .destructive)
        case .loading, .idle:
            EmptyView()
        }
    }

    private var subtitleLine: String {
        switch activeState {
        case .loading:
            return "正在采集…"
        case .ready(let report):
            return "更新于 \(Self.shortTimeFormatter.string(from: report.updatedAt))"
        default:
            return activeProvider.subtitle
        }
    }

    private var isCurrentLoading: Bool {
        if case .loading = activeState { return true }
        return false
    }

    // MARK: - Apple Segmented Control Tabs

    private var tabsSection: some View {
        HStack(spacing: 3) {
            ForEach(AgentProvider.allCases) { provider in
                let isSelected = provider == activeProvider
                Button {
                    withAnimation(ShadcnMotion.tabSlide) {
                        store.selectProvider(provider)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(store.isWorking(provider) ? provider.brandThemeColor : tabDotColor(for: store.state(for: provider)))
                            .frame(width: 5.5, height: 5.5)
                            .shadow(
                                color: store.isWorking(provider) ? provider.brandGlowColor.opacity(0.8) : .clear,
                                radius: 3
                            )

                        Text(provider.displayName)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? ShadcnTokens.foreground : ShadcnTokens.mutedForeground)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.13))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75)
                                )
                                .matchedGeometryEffect(id: "active-tab-pill", in: tabIndicatorNamespace)
                        }
                    }
                }
                .buttonStyle(ShadcnPressableStyle(pressedScale: 0.96))
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.black.opacity(0.28))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }

    private func tabDotColor(for state: ProviderFetchState) -> Color {
        switch state {
        case .ready(let report):
            switch report.tightestWindow?.healthLevel ?? .healthy {
            case .healthy: return ShadcnTokens.healthy
            case .warning: return ShadcnTokens.warning
            case .critical: return ShadcnTokens.destructive
            }
        case .loading: return ShadcnTokens.info
        case .disconnected: return ShadcnTokens.subtleForeground
        case .error: return ShadcnTokens.destructive
        case .idle: return ShadcnTokens.subtleForeground
        }
    }

    // MARK: - Content Body (Per-Agent Capsule Bar vs Radial Rings)

    @ViewBuilder
    private var contentBody: some View {
        switch activeState {
        case .idle, .loading:
            loadingSkeletonView

        case .ready(let report):
            if report.windows.isEmpty {
                ShadcnAlert(
                    icon: "info.circle",
                    title: "暂无配额窗口数据",
                    description: "codexbar 返回成功，但当前账号下没有可展示的配额窗口。"
                )
            } else {
                switch activeDisplayStyle {
                case .capsuleBar:
                    QuotaCapsuleBarBody(report: report)
                case .radialRings:
                    QuotaRadialRingsBody(report: report)
                }
            }

        case .disconnected(let title, let detail):
            AppleDisconnectedBody(
                provider: activeProvider,
                style: activeDisplayStyle,
                title: title,
                detail: detail
            ) {
                Task {
                    await store.refresh(provider: activeProvider, force: true)
                }
            }

        case .error(let message, let isRateLimited):
            ShadcnAlert(
                icon: isRateLimited ? "hourglass" : "exclamationmark.triangle",
                title: isRateLimited ? "触发限流退避保护" : "读取 \(activeProvider.displayName) 失败",
                description: message,
                variant: isRateLimited ? .warning : .destructive
            )

            Button {
                Task {
                    await store.refresh(provider: activeProvider, force: true)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("重新检测")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(ShadcnTokens.background)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(ShadcnTokens.foreground)
                )
            }
            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.97))
        }
    }

    private var loadingSkeletonView: some View {
        VStack(spacing: 10) {
            ForEach(0..<2, id: \.self) { _ in
                AppleInnerTile(cornerRadius: 14, padding: 13) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            ShadcnSkeleton(height: 13)
                                .frame(width: 120)
                            Spacer()
                            ShadcnSkeleton(height: 14)
                                .frame(width: 64)
                        }
                        ShadcnSkeleton(height: 7, cornerRadius: 99)
                        ShadcnSkeleton(height: 11)
                            .frame(width: 170)
                    }
                }
            }
        }
    }

    // MARK: - Footer (alert status on left, version/update pill + alert-settings bell on right)

    private var panelContentIdentity: String {
        if store.isShowingAlertSettings { return "alert-settings" }
        if store.isShowingUpdatePanel { return "update-panel" }
        if store.isShowingProjectUsage { return "project-usage" }
        return "\(activeProvider.rawValue)-\(activeDisplayStyle.rawValue)"
    }

    private var accessibilityPermissionBanner: some View {
        AppleInnerTile(cornerRadius: 13, padding: 11) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "hand.raised.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(AgentProvider.gemini.brandThemeColor)
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("开启辅助功能以实时监测 Gemini 工作态")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Text("点击申请将自动弹出系统授权窗并把 SuperMonitor 加入辅助功能列表，无需手动查找应用。")
                            .font(.system(size: 10))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            store.dismissedAccessibilityBanner = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.subtleForeground)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("暂不提示")
                }

                HStack(spacing: 6) {
                    Button {
                        store.requestAccessibilityPermission()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.open.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("一键申请辅助功能权限")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(ShadcnTokens.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(AgentProvider.gemini.brandThemeColor.opacity(0.26))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(AgentProvider.gemini.brandThemeColor.opacity(0.55), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))

                    Button {
                        MonitorStore.openAccessibilityPrivacySettings()
                    } label: {
                        Text("打开辅助功能设置")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                            )
                    }
                    .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))

                    Spacer()
                }
            }
        }
    }

    private func updateAvailableBanner(_ release: GitHubReleaseInfo) -> some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                store.isShowingAlertSettings = false
                store.isShowingUpdatePanel = true
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(hex: 0x4ADE80))

                Text("发现新版本 \(release.tagName)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ShadcnTokens.foreground)

                Spacer()

                Text("点击更新")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(hex: 0x86EFAC))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x86EFAC))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8.5)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(hex: 0x10B981).opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(hex: 0x34D399).opacity(0.38), lineWidth: 0.85)
            )
        }
        .buttonStyle(ShadcnPressableStyle(pressedScale: 0.98))
    }

    private var footerSection: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(store.alertSettings.isEnabled ? Color(hex: 0x4ADE80) : ShadcnTokens.subtleForeground)
                    .frame(width: 5.5, height: 5.5)
                Text(store.alertSettings.isEnabled ? "额度提醒已开启" : "额度提醒已关闭")
                    .font(.system(size: 10.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
            }

            Spacer()

            // Version / Update entry pill
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    store.isShowingAlertSettings = false
                    store.isShowingProjectUsage = false
                    store.isShowingUpdatePanel.toggle()
                }
            } label: {
                let available = store.hasVisibleAvailableUpdate
                HStack(spacing: 4) {
                    Image(systemName: available != nil ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(available != nil ? Color(hex: 0x4ADE80) : ShadcnTokens.mutedForeground)
                    Text(available.map { "更新 \($0.tagName)" } ?? "v\(store.currentAppVersion)")
                        .font(.system(size: 10, weight: available != nil ? .semibold : .medium, design: .monospaced))
                        .foregroundStyle(available != nil ? Color(hex: 0x86EFAC) : ShadcnTokens.mutedForeground)
                }
                .padding(.horizontal, 7.5)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            store.isShowingUpdatePanel
                                ? Color.white.opacity(0.14)
                                : (available != nil ? Color(hex: 0x10B981).opacity(0.16) : Color.white.opacity(0.05))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            available != nil ? Color(hex: 0x34D399).opacity(0.45) : Color.white.opacity(0.08),
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
            .help("检查与安装 GitHub 自动更新")

            // Per-project token & USD usage entry button (Scheme 1)
            ShadcnIconButton(
                systemName: store.isShowingProjectUsage ? "chart.xyaxis.line" : "folder",
                helpText: store.isShowingProjectUsage ? "返回额度与趋势面板" : "项目 Token 消耗统计",
                variant: store.isShowingProjectUsage ? .secondary : .ghost
            ) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    store.isShowingAlertSettings = false
                    store.isShowingUpdatePanel = false
                    store.isShowingProjectUsage.toggle()
                }
            }

            ShadcnIconButton(
                systemName: store.isShowingAlertSettings ? "chart.xyaxis.line" : "bell.badge",
                helpText: store.isShowingAlertSettings ? "返回额度与趋势面板" : "额度提醒与 iMessage 设置",
                variant: store.isShowingAlertSettings ? .secondary : .ghost
            ) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    store.isShowingUpdatePanel = false
                    store.isShowingProjectUsage = false
                    store.isShowingAlertSettings.toggle()
                }
            }
        }
    }

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
