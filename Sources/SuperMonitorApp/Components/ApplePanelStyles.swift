import AppKit
import SuperMonitorCore
import SwiftUI

// MARK: - Native macOS Vibrancy Glass Material

struct AppleVisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// Apple Liquid-Glass / Dark Vibrancy panel surface with subtle directional specular rim.
struct AppleGlassPanelSurface: View {
    var cornerRadius: CGFloat = 21
    var accentTint: Color? = nil

    var body: some View {
        ZStack {
            AppleVisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
            Color(hex: 0x09090D).opacity(0.68)
            if let accentTint {
                LinearGradient(
                    colors: [accentTint.opacity(0.11), .clear, .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.24),
                            Color.white.opacity(0.08),
                            Color.white.opacity(0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
        )
    }
}

/// Shared Apple-style frosted inner tile container.
struct AppleInnerTile<Content: View>: View {
    var cornerRadius: CGFloat = 15
    var padding: CGFloat = 12
    var tint: Color? = nil
    @ViewBuilder let content: Content

    @State private var isHovered = false

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.075 : 0.05))
                    .overlay {
                        if let tint {
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .fill(tint.opacity(0.08))
                        }
                    }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(isHovered ? 0.16 : 0.08),
                        lineWidth: 0.75
                    )
            )
            .animation(.easeOut(duration: 0.16), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Formatting Helpers

enum QuotaFormatters {
    static func percent(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))%"
        }
        return String(format: "%.1f%%", value)
    }

    static func compactCountdown(resetsAt: Date?) -> String {
        guard let resetsAt else { return "满额可用" }
        let diff = resetsAt.timeIntervalSinceNow
        if diff <= 0 { return "即将重置" }
        let mins = Int(diff / 60)
        let d = mins / 1440
        let h = (mins % 1440) / 60
        let m = mins % 60
        if d > 0 { return "\(d)天\(h)h 后重置" }
        if h > 0 { return "\(h)h \(m)m 后重置" }
        return "\(max(1, m))m 后重置"
    }

    static func resetClock(resetsAt: Date?) -> String? {
        guard let resetsAt else { return nil }
        return clockFormatter.string(from: resetsAt)
    }

    static func barGradient(for provider: AgentProvider, level: QuotaHealthLevel) -> LinearGradient {
        switch level {
        case .critical:
            return LinearGradient(colors: [Color(hex: 0xEF4444), Color(hex: 0xFB7185)], startPoint: .leading, endPoint: .trailing)
        case .warning:
            return LinearGradient(colors: [Color(hex: 0xF59E0B), Color(hex: 0xFDE047)], startPoint: .leading, endPoint: .trailing)
        case .healthy:
            return provider.brandLinearGradient(opacity: 1.0)
        }
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}

// MARK: - 方案 C: Apple Screen Time / Storage Capsule Bar (@shadcn/chart-bar-horizontal)

struct QuotaCapsuleBarBody: View {
    let report: ProviderQuotaReport

    private var heroWindow: QuotaWindow? {
        report.tightestWindow ?? report.windows.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let hero = heroWindow {
                AppleInnerTile(cornerRadius: 16, padding: 14, tint: report.provider.brandThemeColor) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(report.windows.count > 1 ? "当前最紧缺窗口 · \(hero.title)" : hero.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(ShadcnTokens.mutedForeground)
                                HStack(alignment: .firstTextBaseline, spacing: 5) {
                                    Text(QuotaFormatters.percent(hero.remainingPercent))
                                        .font(.system(size: 30, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(ShadcnTokens.foreground)
                                        .contentTransition(.numericText())
                                    Text("可用")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(ShadcnTokens.mutedForeground)
                                }
                            }
                            Spacer()
                            Text(QuotaFormatters.compactCountdown(resetsAt: hero.resetsAt))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(report.provider.brandGlowColor)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(report.provider.brandThemeColor.opacity(0.16)))
                        }

                        // Thick Apple Storage / Screen-Time segmented capsule bar
                        GeometryReader { proxy in
                            let remainingRatio = max(0.02, min(1.0, hero.remainingPercent / 100.0))
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.09))

                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(QuotaFormatters.barGradient(for: report.provider, level: hero.healthLevel))
                                    .frame(width: max(12, proxy.size.width * remainingRatio))
                                    .animation(ShadcnMotion.progressFill, value: remainingRatio)
                            }
                        }
                        .frame(height: 12)

                        HStack {
                            Text("0%")
                            Spacer()
                            Text("已用 \(QuotaFormatters.percent(hero.clampedUsedPercent))")
                                .foregroundStyle(ShadcnTokens.mutedForeground)
                            Spacer()
                            Text("100%")
                        }
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(ShadcnTokens.subtleForeground)
                    }
                }
            }

            // Show breakdown grid when provider has 2+ windows
            if report.windows.count > 1 {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(report.windows) { window in
                        AppleInnerTile(cornerRadius: 14, padding: 11) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(window.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(ShadcnTokens.foreground)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(QuotaFormatters.percent(window.remainingPercent))
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(ShadcnTokens.foreground)
                                        .contentTransition(.numericText())
                                }

                                ShadcnProgress(
                                    value: window.remainingPercent / 100.0,
                                    tint: windowTint(for: window),
                                    height: 5
                                )

                                Text(QuotaFormatters.compactCountdown(resetsAt: window.resetsAt))
                                    .font(.system(size: 10))
                                    .foregroundStyle(ShadcnTokens.mutedForeground)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }

            if let credits = report.resetCredits, credits.availableCount > 0 {
                AppleResetCreditsTile(credits: credits)
            }
        }
    }

    private func windowTint(for window: QuotaWindow) -> Color {
        switch window.healthLevel {
        case .critical: return Color(hex: 0xEF4444)
        case .warning:  return Color(hex: 0xF59E0B)
        case .healthy:  return report.provider.brandThemeColor
        }
    }
}

// MARK: - 方案 D: Apple Watch / Battery Widget Radial Rings (@shadcn/chart-radial-text)

struct QuotaRadialRingsBody: View {
    let report: ProviderQuotaReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if report.windows.count == 1, let single = report.windows.first {
                // Single-window hero radial card (e.g. Codex Session)
                AppleRadialRingTile(window: single, provider: report.provider, isHeroSingle: true)
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(report.windows) { window in
                        AppleRadialRingTile(window: window, provider: report.provider, isHeroSingle: false)
                    }
                }
            }

            if let credits = report.resetCredits, credits.availableCount > 0 {
                AppleResetCreditsTile(credits: credits)
            }
        }
    }
}

private struct AppleRadialRingTile: View {
    let window: QuotaWindow
    let provider: AgentProvider
    let isHeroSingle: Bool
    @State private var isHovered = false

    private var ringRatio: Double {
        min(max(window.remainingPercent / 100.0, 0), 1)
    }

    private var ringGradient: AngularGradient {
        switch window.healthLevel {
        case .critical:
            return AngularGradient(colors: [Color(hex: 0xEF4444), Color(hex: 0xFB7185), Color(hex: 0xEF4444)], center: .center)
        case .warning:
            return AngularGradient(colors: [Color(hex: 0xF59E0B), Color(hex: 0xFDE047), Color(hex: 0xF59E0B)], center: .center)
        case .healthy:
            if provider == .antigravity {
                if window.groupName.localizedCaseInsensitiveContains("gemini") {
                    return AngularGradient(
                        colors: [Color(hex: 0x4285F4), Color(hex: 0x34A853), Color(hex: 0xFBBC05), Color(hex: 0xEA4335), Color(hex: 0x4285F4)],
                        center: .center
                    )
                }
                return AngularGradient(
                    colors: [Color(hex: 0xE07A5F), Color(hex: 0xF59E0B), Color(hex: 0xE07A5F)],
                    center: .center
                )
            }
            let stops = provider.brandGradientColors + [provider.brandGradientColors.first ?? provider.brandThemeColor]
            return AngularGradient(colors: stops, center: .center)
        }
    }

    private var ringGlowColor: Color {
        switch window.healthLevel {
        case .critical: return Color(hex: 0xEF4444)
        case .warning:  return Color(hex: 0xF59E0B)
        case .healthy:  return provider.brandThemeColor
        }
    }

    var body: some View {
        let ringDiameter: CGFloat = isHeroSingle ? 86 : 68
        let strokeWidth: CGFloat = isHeroSingle ? 8.0 : 6.5

        AppleInnerTile(cornerRadius: 16, padding: isHeroSingle ? 15 : 12) {
            if isHeroSingle {
                HStack(spacing: 16) {
                    ringGauge(diameter: ringDiameter, strokeWidth: strokeWidth)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(window.title)
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Text("已用 \(QuotaFormatters.percent(window.clampedUsedPercent)) · 剩余 \(QuotaFormatters.percent(window.remainingPercent))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                        Text(QuotaFormatters.compactCountdown(resetsAt: window.resetsAt))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(provider.brandGlowColor)
                            .padding(.top, 2)
                    }
                    Spacer()
                }
            } else {
                VStack(spacing: 8) {
                    ringGauge(diameter: ringDiameter, strokeWidth: strokeWidth)

                    VStack(spacing: 2) {
                        Text(window.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.foreground)
                            .lineLimit(1)

                        Text(QuotaFormatters.compactCountdown(resetsAt: window.resetsAt))
                            .font(.system(size: 10))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private func ringGauge(diameter: CGFloat, strokeWidth: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: strokeWidth)

            Circle()
                .trim(from: 0, to: max(0.02, ringRatio))
                .stroke(
                    ringGradient,
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: ringGlowColor.opacity(isHovered ? 0.55 : 0.25), radius: isHovered ? 6 : 3)
                .animation(ShadcnMotion.progressFill, value: ringRatio)

            VStack(spacing: 0) {
                Text("\(Int(window.remainingPercent.rounded()))%")
                    .font(.system(size: isHeroSingle ? 20 : 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ShadcnTokens.foreground)
                    .contentTransition(.numericText())
                Text("剩余")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(ShadcnTokens.subtleForeground)
            }
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(isHovered ? 1.04 : 1.0)
        .animation(ShadcnMotion.microSpring, value: isHovered)
    }
}

// MARK: - Shared Reset Credits & Placeholder Tiles

private struct AppleResetCreditsTile: View {
    let credits: ResetCreditSummary

    var body: some View {
        AppleInnerTile(cornerRadius: 14, padding: 11) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color(hex: 0x10B981).opacity(0.18))
                        .frame(width: 26, height: 26)
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0x34D399))
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(credits.title ?? "免费重置额度")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ShadcnTokens.foreground)
                    if let exp = QuotaFormatters.resetClock(resetsAt: credits.nextExpiresAt) {
                        Text("有效期至 \(exp)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                    }
                }

                Spacer()

                Text("\(credits.availableCount) 次可用")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(hex: 0x6EE7B7))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color(hex: 0x10B981).opacity(0.16)))
            }
        }
    }
}

/// Clean Apple Glass disconnected card (e.g. Claude CLI not yet installed or signed in).
struct AppleDisconnectedBody: View {
    let provider: AgentProvider
    let style: QuotaDisplayStyle
    let title: String
    let detail: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            AppleInnerTile(cornerRadius: 16, padding: 14, tint: provider.brandThemeColor) {
                HStack(alignment: .center, spacing: 14) {
                    if style == .radialRings {
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.11), style: StrokeStyle(lineWidth: 6, dash: [5, 5]))
                                .frame(width: 58, height: 58)
                            Image(systemName: "terminal")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(provider.brandThemeColor)
                        }
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(provider.brandThemeColor.opacity(0.18))
                                .frame(width: 42, height: 42)
                            Image(systemName: "terminal")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(provider.brandThemeColor)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ShadcnTokens.foreground)
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .lineSpacing(2)
                    }
                }
            }

            HStack(spacing: 8) {
                AppleInnerTile(cornerRadius: 12, padding: 9) {
                    HStack(spacing: 6) {
                        Image(systemName: "link.badge.plus")
                            .font(.system(size: 11.5))
                            .foregroundStyle(provider.brandThemeColor)
                        Text("仅使用官方 CLI 连接，不读取浏览器 Cookie")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ShadcnTokens.mutedForeground)
                            .lineLimit(1)
                    }
                }

                Button(action: onRetry) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("重新检测")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(ShadcnTokens.foreground)
                    .padding(.horizontal, 11)
                    .frame(height: 35)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.09))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )
                }
                .buttonStyle(ShadcnPressableStyle(pressedScale: 0.94))
            }
        }
    }
}
