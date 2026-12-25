import SuperMonitorCore
import SwiftUI

/// Compact Apple-glass alert settings screen embedded in-place inside the expandable detail panel.
/// Configures low-quota thresholds, reset-recovery alerts, macOS notifications, and native in-process iMessage.
struct AlertSettingsView: View {
    @ObservedObject var store: MonitorStore
    var onBack: () -> Void

    @State private var isTesting = false
    @State private var isRequestingPermission = false
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header with Back button
            HStack(spacing: 8) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(ShadcnTokens.foreground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                }
                .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))

                Text("额度提醒设置")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(ShadcnTokens.foreground)

                Spacer()

                Toggle("", isOn: $store.alertSettings.isEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }

            // 1. Thresholds & Reset Recovery
            AppleInnerTile(cornerRadius: 15, padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("触发阈值（同一重置周期每档仅推 1 次）")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ShadcnTokens.mutedForeground)

                    thresholdRow(
                        label: "⚠️ 预警阈值",
                        value: Int(store.alertSettings.warningThresholdPercent),
                        accent: Color(hex: 0xFBBF24),
                        presets: [30, 20, 15]
                    ) { newVal in
                        store.alertSettings.warningThresholdPercent = Double(newVal)
                        if store.alertSettings.criticalThresholdPercent >= Double(newVal) {
                            store.alertSettings.criticalThresholdPercent = max(5, Double(newVal - 5))
                        }
                    }

                    thresholdRow(
                        label: "🚨 告急阈值",
                        value: Int(store.alertSettings.criticalThresholdPercent),
                        accent: Color(hex: 0xF87171),
                        presets: [15, 10, 5]
                    ) { newVal in
                        let clamped = min(newVal, max(5, Int(store.alertSettings.warningThresholdPercent) - 5))
                        store.alertSettings.criticalThresholdPercent = Double(clamped)
                    }

                    Divider().background(Color.white.opacity(0.08))

                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("额度重置满血提醒")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(ShadcnTokens.foreground)
                            Text("低额度窗口重置回 100% 时推送通知")
                                .font(.system(size: 10))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                        Spacer()
                        Toggle("", isOn: $store.alertSettings.notifyOnResetRecovery)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                }
            }

            // 2. Notification Channels: macOS Native + Native In-Process iMessage
            AppleInnerTile(cornerRadius: 15, padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("推送通道")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ShadcnTokens.mutedForeground)

                    HStack {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: 0x60A5FA))
                        Text("macOS 系统通知")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Spacer()
                        Toggle("", isOn: $store.alertSettings.enableMacOSNotification)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }

                    Divider().background(Color.white.opacity(0.08))

                    HStack {
                        Image(systemName: "message.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(hex: 0x34D399))
                        Text("iMessage 手机提醒")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Spacer()
                        permissionStatusBadge
                        Toggle("", isOn: $store.alertSettings.enableIMessage)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }

                    if store.alertSettings.enableIMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            // Read-only detected Mac iMessage signed-in Apple ID (cannot be modified)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(ShadcnTokens.subtleForeground)
                                    Text("当前登录的 iMessage Apple ID（只读）")
                                        .font(.system(size: 10))
                                        .foregroundStyle(ShadcnTokens.mutedForeground)
                                    Spacer()
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(store.localIMessageAccount.isOnline ? Color(hex: 0x4ADE80) : ShadcnTokens.subtleForeground)
                                            .frame(width: 5.5, height: 5.5)
                                        Text(store.localIMessageAccount.isOnline ? "在线" : "未登录")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(store.localIMessageAccount.isOnline ? Color(hex: 0x86EFAC) : ShadcnTokens.subtleForeground)
                                    }
                                }

                                Text(store.localIMessageAccount.displayText)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(ShadcnTokens.foreground)
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white.opacity(0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                            )
                            .help("自动监测自 Mac 系统「信息」当前登录的 Apple ID，只读不可修改")

                            // Editable recipient Apple ID / phone number (supports sending to another Apple ID or self)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("接收方 Apple ID / 手机号")
                                    .font(.system(size: 10))
                                    .foregroundStyle(ShadcnTokens.mutedForeground)

                                TextField("例如主号 Apple ID 邮箱或手机号（也支持填自己）", text: $store.alertSettings.iMessageRecipient)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(ShadcnTokens.foreground)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.black.opacity(0.32))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                                    )

                                if store.localIMessageAccount.matches(recipient: store.alertSettings.iMessageRecipient) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "info.circle")
                                            .font(.system(size: 9.5))
                                        Text("当前接收方与本机发件账号相同，iPhone 锁屏可能静默不弹窗，建议发往另一 Apple ID。")
                                            .font(.system(size: 9.5))
                                    }
                                    .foregroundStyle(Color(hex: 0xFCD34D))
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            HStack(spacing: 6) {
                                if store.iMessagePermission != .authorized {
                                    Button {
                                        Task {
                                            isRequestingPermission = true
                                            await store.requestIMessagePermission()
                                            isRequestingPermission = false
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "lock.open.fill")
                                                .font(.system(size: 10))
                                            Text(isRequestingPermission ? "申请中…" : "申请控制「信息」权限")
                                                .font(.system(size: 10.5, weight: .medium))
                                        }
                                        .foregroundStyle(ShadcnTokens.foreground)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(Color(hex: 0x10B981).opacity(0.22))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(Color(hex: 0x34D399).opacity(0.45), lineWidth: 0.75)
                                        )
                                    }
                                    .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
                                    .disabled(isRequestingPermission)
                                }

                                Button {
                                    NotificationDispatcher.openAutomationPrivacySettings()
                                } label: {
                                    Text("打开自动化设置")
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
            }

            // 3. Per-provider mute toggles
            AppleInnerTile(cornerRadius: 14, padding: 11) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("监听提醒平台（点击可单独静音）")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ShadcnTokens.mutedForeground)

                    HStack(spacing: 6) {
                        ForEach(AgentProvider.allCases) { provider in
                            let muted = store.alertSettings.mutedProviders.contains(provider)
                            Button {
                                if muted {
                                    store.alertSettings.mutedProviders.remove(provider)
                                } else {
                                    store.alertSettings.mutedProviders.insert(provider)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: muted ? "bell.slash.fill" : "bell.fill")
                                        .font(.system(size: 9))
                                    Text(provider.displayName)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .foregroundStyle(muted ? ShadcnTokens.subtleForeground : ShadcnTokens.foreground)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(muted ? Color.white.opacity(0.03) : provider.brandThemeColor.opacity(0.18))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            muted ? Color.white.opacity(0.06) : provider.brandThemeColor.opacity(0.4),
                                            lineWidth: 0.75
                                        )
                                )
                            }
                            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
                        }
                    }
                }
            }

            // 4. One-click Test Alert Button + Live Feedback
            Button {
                Task {
                    isTesting = true
                    feedbackMessage = nil
                    let report = await store.sendTestAlert()
                    isTesting = false
                    formatFeedback(report)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isTesting ? "hourglass" : "paperplane.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(isTesting ? "正在发送测试提醒…" : "发送测试提醒（验证 Mac / iMessage）")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(ShadcnTokens.background)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(ShadcnTokens.foreground)
                )
            }
            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.97))
            .disabled(isTesting)

            if let feedbackMessage {
                Text(feedbackMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(feedbackIsError ? Color(hex: 0xFCA5A5) : Color(hex: 0x86EFAC))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            Task {
                await store.refreshIMessagePermissionStatus()
            }
        }
    }

    @ViewBuilder
    private var permissionStatusBadge: some View {
        switch store.iMessagePermission {
        case .authorized:
            ShadcnBadge(text: "已授权", variant: .success)
        case .denied:
            ShadcnBadge(text: "已拒绝", variant: .destructive)
        case .notDetermined:
            ShadcnBadge(text: "待授权", variant: .warning)
        case .messagesNotRunning:
            ShadcnBadge(text: "待启动", variant: .outline)
        case .unknown:
            ShadcnBadge(text: "未检测", variant: .outline)
        }
    }

    private func thresholdRow(
        label: String,
        value: Int,
        accent: Color,
        presets: [Int],
        onSelect: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ShadcnTokens.foreground)

            Spacer()

            HStack(spacing: 4) {
                ForEach(presets, id: \.self) { preset in
                    let selected = value == preset
                    Button {
                        onSelect(preset)
                    } label: {
                        Text("≤\(preset)%")
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(selected ? ShadcnTokens.foreground : ShadcnTokens.mutedForeground)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? accent.opacity(0.24) : Color.white.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(selected ? accent.opacity(0.55) : .clear, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(ShadcnPressableStyle(pressedScale: 0.92))
                }
            }
        }
    }

    private func formatFeedback(_ report: DispatchReport) {
        var oks: [String] = []
        var errs: [String] = []
        if report.macOSSent { oks.append("macOS 通知已发送") }
        if let e = report.macOSError { errs.append("macOS：\(e)") }
        if report.iMessageSent { oks.append("iMessage 已发送") }
        if let e = report.iMessageError { errs.append("iMessage：\(e)") }

        if oks.isEmpty && errs.isEmpty {
            feedbackIsError = true
            feedbackMessage = "请至少开启一个推送通道（macOS 系统通知 或 iMessage）。"
        } else if errs.isEmpty {
            feedbackIsError = false
            feedbackMessage = "✅ " + oks.joined(separator: " · ")
        } else {
            feedbackIsError = true
            let prefix = oks.isEmpty ? "" : "✅ \(oks.joined(separator: " · "))\n"
            feedbackMessage = prefix + "⚠️ " + errs.joined(separator: "\n")
        }
    }
}
