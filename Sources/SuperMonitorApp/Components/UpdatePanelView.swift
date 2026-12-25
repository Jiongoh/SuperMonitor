import AppKit
import SuperMonitorCore
import SwiftUI

/// In-place Apple-glass software update view backed by lightweight native GitHub Releases API (Scheme A).
struct UpdatePanelView: View {
    @ObservedObject var store: MonitorStore
    var onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header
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

                Text("软件更新")
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(ShadcnTokens.foreground)

                Spacer()

                ShadcnBadge(text: "v\(store.currentAppVersion)", variant: .secondary)
            }

            // 1. Source & Auto-check preferences
            AppleInnerTile(cornerRadius: 15, padding: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GitHub Releases 更新源")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(ShadcnTokens.mutedForeground)
                            Text(store.githubRepo)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(ShadcnTokens.foreground)
                        }
                        Spacer()
                        Button {
                            if let url = URL(string: "https://github.com/\(store.githubRepo)/releases") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 10.5))
                                Text("Releases")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                            )
                        }
                        .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
                    }

                    Divider().background(Color.white.opacity(0.08))

                    HStack {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("自动检查更新")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(ShadcnTokens.foreground)
                            Text("启动时及每 6 小时静默检测新版本")
                                .font(.system(size: 10))
                                .foregroundStyle(ShadcnTokens.subtleForeground)
                        }
                        Spacer()
                        Toggle("", isOn: $store.autoCheckUpdates)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                }
            }

            // 2. Dynamic update state card
            stateCard

            // 3. Concise explanatory note
            Text("更新包经 HTTPS 直接下载并通过 SHA-256 完整性校验，安装后自动重启应用。")
                .font(.system(size: 10))
                .foregroundStyle(ShadcnTokens.subtleForeground)
                .padding(.horizontal, 4)
        }
        .onAppear {
            if case .idle = store.updateState {
                Task { await store.checkForUpdates(userInitiated: true) }
            }
        }
    }

    @ViewBuilder
    private var stateCard: some View {
        switch store.updateState {
        case .idle:
            checkActionTile(
                icon: "arrow.triangle.2.circlepath",
                iconColor: Color(hex: 0x60A5FA),
                title: "尚未检查更新",
                subtitle: "点击下方按钮从 GitHub 检查最新版本"
            )

        case .checking:
            AppleInnerTile(cornerRadius: 15, padding: 14) {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("正在检查更新…")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Text("正在查询 \(store.githubRepo) 最新 Release")
                            .font(.system(size: 10.5))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                    }
                    Spacer()
                }
            }

        case .upToDate(let checkedAt, let latestVersion):
            checkActionTile(
                icon: "checkmark.seal.fill",
                iconColor: Color(hex: 0x4ADE80),
                title: "当前已是最新版本",
                subtitle: "远端最新：\(latestVersion) · 检查于 \(Self.timeFormatter.string(from: checkedAt))"
            )

        case .available(let release):
            availableReleaseCard(release)

        case .downloading(let release, let progress, let received, let total):
            progressCard(
                release: release,
                stageTitle: "正在下载 \(release.tagName)…",
                stageDetail: total > 0
                    ? "\(Self.formatBytes(received)) / \(Self.formatBytes(total))（\(Int(progress * 100))%）"
                    : "已下载 \(Self.formatBytes(received))",
                progress: progress,
                indeterminate: total <= 0
            )

        case .verifying(let release):
            progressCard(
                release: release,
                stageTitle: "正在校验 SHA-256 完整性…",
                stageDetail: "核对官方 Release 校验值，确保文件未被篡改",
                progress: 1.0,
                indeterminate: true
            )

        case .installing(let release):
            progressCard(
                release: release,
                stageTitle: "正在替换应用并重启…",
                stageDetail: "完成后将自动重新打开 SuperMonitor \(release.tagName)",
                progress: 1.0,
                indeterminate: true
            )

        case .error(let message):
            VStack(spacing: 10) {
                ShadcnAlert(
                    icon: "exclamationmark.triangle",
                    title: "更新检查 / 安装未完成",
                    description: message,
                    variant: .destructive
                )

                Button {
                    Task { await store.checkForUpdates(userInitiated: true) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("重新检查更新")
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
            }
        }
    }

    private func checkActionTile(icon: String, iconColor: Color, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            AppleInnerTile(cornerRadius: 15, padding: 13) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 18))
                        .foregroundStyle(iconColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .lineLimit(2)
                    }
                    Spacer()
                }
            }

            Button {
                Task { await store.checkForUpdates(userInitiated: true) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("立即检查更新")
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
        }
    }

    private func availableReleaseCard(_ release: GitHubReleaseInfo) -> some View {
        VStack(spacing: 10) {
            AppleInnerTile(cornerRadius: 15, padding: 13) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color(hex: 0x34D399))
                            Text("发现新版本 \(release.tagName)")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(ShadcnTokens.foreground)
                        }
                        Spacer()
                        if let size = release.zipAsset?.size, size > 0 {
                            ShadcnBadge(text: Self.formatBytes(size), variant: .outline)
                        }
                    }

                    Text("当前版本 v\(store.currentAppVersion) → \(release.tagName)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(ShadcnTokens.mutedForeground)

                    if !release.releaseNotes.isEmpty {
                        Divider().background(Color.white.opacity(0.08))

                        ScrollView(.vertical, showsIndicators: true) {
                            Text(release.releaseNotes)
                                .font(.system(size: 11))
                                .foregroundStyle(ShadcnTokens.foreground.opacity(0.88))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 130)
                    }
                }
            }

            Button {
                Task { await store.installAvailableUpdate() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("下载并自动更新至 \(release.tagName)")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(ShadcnTokens.background)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9.5)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color(hex: 0x4ADE80))
                )
            }
            .buttonStyle(ShadcnPressableStyle(pressedScale: 0.97))

            HStack(spacing: 8) {
                Button {
                    NSWorkspace.shared.open(release.htmlURL)
                } label: {
                    Text("在 GitHub 查看详情")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ShadcnTokens.mutedForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                }
                .buttonStyle(ShadcnPressableStyle(pressedScale: 0.95))

                Button {
                    store.skipUpdateVersion(release.tagName)
                    onBack()
                } label: {
                    Text("跳过此版本")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                }
                .buttonStyle(ShadcnPressableStyle(pressedScale: 0.95))
            }
        }
    }

    private func progressCard(
        release: GitHubReleaseInfo,
        stageTitle: String,
        stageDetail: String,
        progress: Double,
        indeterminate: Bool
    ) -> some View {
        AppleInnerTile(cornerRadius: 15, padding: 14) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(stageTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ShadcnTokens.foreground)
                    Spacer()
                }

                if !indeterminate {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: 0x38BDF8), Color(hex: 0x4ADE80)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, geo.size.width * CGFloat(progress)))
                                .animation(.easeOut(duration: 0.15), value: progress)
                        }
                    }
                    .frame(height: 6)
                }

                Text(stageDetail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
            }
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
