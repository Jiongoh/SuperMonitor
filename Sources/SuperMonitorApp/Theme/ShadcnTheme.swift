import SuperMonitorCore
import SwiftUI

/// Design tokens and SwiftUI primitives mapped 1:1 from shadcn/ui dark zinc components
/// selected via the `@shadcn` MCP registry (`card`, `badge`, `progress`, `tabs`, `alert`, `button`, `separator`, `skeleton`, `popover`).
enum ShadcnTokens {
    static let background = Color(hex: 0x09090B)       // zinc-950
    static let card = Color(hex: 0x0C0C0F)             // elevated zinc-950
    static let muted = Color(hex: 0x18181B)            // zinc-900
    static let accent = Color(hex: 0x27272A)           // zinc-800
    static let border = Color(hex: 0x27272A)           // zinc-800
    static let borderStrong = Color(hex: 0x3F3F46)     // zinc-700
    static let foreground = Color(hex: 0xFAFAFA)       // zinc-50
    static let mutedForeground = Color(hex: 0xA1A1AA)  // zinc-400
    static let subtleForeground = Color(hex: 0x71717A) // zinc-500

    static let healthy = Color(hex: 0x22C55E)          // emerald-500
    static let warning = Color(hex: 0xF59E0B)          // amber-500
    static let destructive = Color(hex: 0xEF4444)      // red-500
    static let info = Color(hex: 0x38BDF8)             // sky-400

    static let radiusLG: CGFloat = 14
    static let radiusMD: CGFloat = 10
    static let radiusSM: CGFloat = 7
}

extension AgentProvider {
    /// Google's signature 4-color palette for Antigravity (Blue, Red, Yellow, Green).
    static let googleLogoColors: [Color] = [
        Color(hex: 0x4285F4), // Google Blue
        Color(hex: 0xEA4335), // Google Red
        Color(hex: 0xFBBC05), // Google Yellow
        Color(hex: 0x34A853)  // Google Green
    ]

    /// Signature brand theme color illuminated with a breathing light when this agent is actively working.
    var brandThemeColor: Color {
        switch self {
        case .codex:       return Color(hex: 0x10B981) // OpenAI / Codex emerald green
        case .claude:      return Color(hex: 0xE07A5F) // Anthropic / Claude warm terracotta
        case .gemini:      return Color(hex: 0x60A5FA) // Google Gemini luminous blue-violet
        case .antigravity: return Color(hex: 0x4285F4) // Primary anchor of Google 4-color palette
        }
    }

    /// Secondary harmonic glow color for soft layered breathing halos.
    var brandGlowColor: Color {
        switch self {
        case .codex:       return Color(hex: 0x34D399)
        case .claude:      return Color(hex: 0xF59E0B)
        case .gemini:      return Color(hex: 0xA78BFA)
        case .antigravity: return Color(hex: 0x34A853)
        }
    }

    /// Multi-stop brand gradient used for active icons, rim arcs, and breathing halos.
    var brandGradientColors: [Color] {
        switch self {
        case .codex:
            return [Color(hex: 0x10B981), Color(hex: 0x34D399)]
        case .claude:
            return [Color(hex: 0xE07A5F), Color(hex: 0xF59E0B)]
        case .gemini:
            return [Color(hex: 0x4285F4), Color(hex: 0x8B5CF6), Color(hex: 0xC084FC)]
        case .antigravity:
            return Self.googleLogoColors
        }
    }

    var isMulticolorBrand: Bool {
        self == .antigravity || self == .gemini
    }

    func brandLinearGradient(opacity: Double = 1.0) -> LinearGradient {
        LinearGradient(
            colors: brandGradientColors.map { $0.opacity(opacity) },
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func brandAngularGradient(opacity: Double = 1.0, phaseDegrees: Double = 0) -> AngularGradient {
        let stops = brandGradientColors + [brandGradientColors.first ?? brandThemeColor]
        return AngularGradient(
            colors: stops.map { $0.opacity(opacity) },
            center: .center,
            angle: .degrees(phaseDegrees)
        )
    }

    /// Builds a high-contrast flowing neon spectrum for either 1 active agent or multiple concurrent agents.
    /// - Single agent: dedicated signature palette with a luminous specular highlight comet.
    /// - Multiple agents: clean aurora stream weaving each active agent's signature color separated by deep contrast valleys so colors stay crisp and never turn muddy.
    static func compositeNeonColors(for active: [AgentProvider], opacity: Double = 1.0) -> [Color] {
        let ordered = AgentProvider.allCases.filter { active.contains($0) }
        guard !ordered.isEmpty else {
            return [ShadcnTokens.borderStrong.opacity(opacity * 0.4)]
        }

        if ordered.count == 1, let single = ordered.first {
            switch single {
            case .antigravity:
                // Full Google 4-color flowing neon with crisp white-tinted crest
                return [
                    Color(hex: 0x4285F4).opacity(opacity),
                    Color(hex: 0x93C5FD).opacity(opacity),
                    Color(hex: 0xEA4335).opacity(opacity),
                    Color(hex: 0xFBBC05).opacity(opacity),
                    Color(hex: 0x34A853).opacity(opacity),
                    Color(hex: 0x4285F4).opacity(opacity)
                ]
            case .codex:
                return [
                    Color(hex: 0x064E3B).opacity(opacity * 0.7),
                    Color(hex: 0x10B981).opacity(opacity),
                    Color(hex: 0xA7F3D0).opacity(opacity),
                    Color(hex: 0x34D399).opacity(opacity),
                    Color(hex: 0x064E3B).opacity(opacity * 0.7)
                ]
            case .claude:
                return [
                    Color(hex: 0x7C2D12).opacity(opacity * 0.75),
                    Color(hex: 0xE07A5F).opacity(opacity),
                    Color(hex: 0xFED7AA).opacity(opacity),
                    Color(hex: 0xF59E0B).opacity(opacity),
                    Color(hex: 0x7C2D12).opacity(opacity * 0.75)
                ]
            case .gemini:
                return [
                    Color(hex: 0x1E3A8A).opacity(opacity * 0.75),
                    Color(hex: 0x4285F4).opacity(opacity),
                    Color(hex: 0xDDD6FE).opacity(opacity),
                    Color(hex: 0xA78BFA).opacity(opacity),
                    Color(hex: 0x1E3A8A).opacity(opacity * 0.75)
                ]
            }
        }

        // Multiple concurrent agents: weave each active agent's crisp neon band with dark separator valleys
        var colors: [Color] = []
        for provider in ordered {
            colors.append(Color(hex: 0x09090B).opacity(opacity * 0.35))
            if provider == .antigravity {
                colors.append(Color(hex: 0x4285F4).opacity(opacity))
                colors.append(Color(hex: 0xEA4335).opacity(opacity))
                colors.append(Color(hex: 0xFBBC05).opacity(opacity))
                colors.append(Color(hex: 0x34A853).opacity(opacity))
            } else {
                colors.append(provider.brandThemeColor.opacity(opacity))
                colors.append(provider.brandGlowColor.opacity(opacity))
            }
        }
        if let first = colors.first {
            colors.append(first)
        }
        return colors
    }
}

/// Motion curves modeled after shadcn/ui (`@shadcn/popover`, `@shadcn/sheet`, `@shadcn/drawer`, `@shadcn/tabs`).
enum ShadcnMotion {
    static let popoverOpen = Animation.spring(response: 0.30, dampingFraction: 0.78, blendDuration: 0.08)
    static let popoverClose = Animation.easeInOut(duration: 0.16)
    static let tabSlide = Animation.spring(response: 0.28, dampingFraction: 0.80)
    static let microSpring = Animation.spring(response: 0.22, dampingFraction: 0.72)
    static let progressFill = Animation.spring(response: 0.48, dampingFraction: 0.84)
    static let edgeEmerge = Animation.spring(response: 0.36, dampingFraction: 0.72)
}

struct ShadcnPressableStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .animation(ShadcnMotion.microSpring, value: configuration.isPressed)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - @shadcn/card

struct ShadcnCard<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: Content

    init(padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ShadcnTokens.radiusMD, style: .continuous)
                    .fill(ShadcnTokens.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ShadcnTokens.radiusMD, style: .continuous)
                    .strokeBorder(ShadcnTokens.border, lineWidth: 1)
            )
    }
}

// MARK: - @shadcn/badge

enum ShadcnBadgeVariant {
    case `default`
    case secondary
    case outline
    case destructive
    case success
    case warning
}

struct ShadcnBadge: View {
    let text: String
    var variant: ShadcnBadgeVariant = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(backgroundColor)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 1)
            )
    }

    private var foregroundColor: Color {
        switch variant {
        case .default: return ShadcnTokens.background
        case .secondary: return ShadcnTokens.foreground
        case .outline: return ShadcnTokens.mutedForeground
        case .destructive: return Color(hex: 0xFCA5A5)
        case .success: return Color(hex: 0x86EFAC)
        case .warning: return Color(hex: 0xFCD34D)
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .default: return ShadcnTokens.foreground
        case .secondary: return ShadcnTokens.muted
        case .outline: return .clear
        case .destructive: return ShadcnTokens.destructive.opacity(0.16)
        case .success: return ShadcnTokens.healthy.opacity(0.14)
        case .warning: return ShadcnTokens.warning.opacity(0.16)
        }
    }

    private var borderColor: Color {
        switch variant {
        case .default: return .clear
        case .secondary: return ShadcnTokens.border
        case .outline: return ShadcnTokens.borderStrong
        case .destructive: return ShadcnTokens.destructive.opacity(0.35)
        case .success: return ShadcnTokens.healthy.opacity(0.30)
        case .warning: return ShadcnTokens.warning.opacity(0.35)
        }
    }
}

// MARK: - @shadcn/progress

struct ShadcnProgress: View {
    /// Progress value in 0...1 (representing remaining or used ratio).
    let value: Double
    var tint: Color = ShadcnTokens.foreground
    var height: CGFloat = 6

    private var clamped: Double {
        min(max(value, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(ShadcnTokens.accent)

                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(clamped > 0 ? height : 0, proxy.size.width * clamped))
                    .animation(ShadcnMotion.progressFill, value: clamped)
            }
        }
        .frame(height: height)
    }
}

// MARK: - @shadcn/separator

struct ShadcnSeparator: View {
    var body: some View {
        Rectangle()
            .fill(ShadcnTokens.border)
            .frame(height: 1)
    }
}

// MARK: - @shadcn/alert

enum ShadcnAlertVariant {
    case `default`
    case destructive
    case warning
}

struct ShadcnAlert: View {
    let icon: String
    let title: String
    let description: String
    var variant: ShadcnAlertVariant = .default

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(iconColor)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(titleColor)

                Text(description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(ShadcnTokens.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ShadcnTokens.radiusMD, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ShadcnTokens.radiusMD, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
    }

    private var iconColor: Color {
        switch variant {
        case .default: return ShadcnTokens.foreground
        case .destructive: return ShadcnTokens.destructive
        case .warning: return ShadcnTokens.warning
        }
    }

    private var titleColor: Color {
        switch variant {
        case .default: return ShadcnTokens.foreground
        case .destructive: return Color(hex: 0xFCA5A5)
        case .warning: return Color(hex: 0xFCD34D)
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .default: return ShadcnTokens.muted.opacity(0.7)
        case .destructive: return ShadcnTokens.destructive.opacity(0.10)
        case .warning: return ShadcnTokens.warning.opacity(0.10)
        }
    }

    private var borderColor: Color {
        switch variant {
        case .default: return ShadcnTokens.border
        case .destructive: return ShadcnTokens.destructive.opacity(0.35)
        case .warning: return ShadcnTokens.warning.opacity(0.35)
        }
    }
}

// MARK: - @shadcn/button

enum ShadcnButtonVariant {
    case secondary
    case ghost
    case outline
}

struct ShadcnIconButton: View {
    let systemName: String
    var helpText: String = ""
    var variant: ShadcnButtonVariant = .ghost
    var isSpinning: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? ShadcnTokens.foreground : ShadcnTokens.mutedForeground)
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .animation(
                    isSpinning
                        ? .linear(duration: 0.85).repeatForever(autoreverses: false)
                        : .default,
                    value: isSpinning
                )
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: ShadcnTokens.radiusSM, style: .continuous)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ShadcnTokens.radiusSM, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
        }
        .buttonStyle(ShadcnPressableStyle(pressedScale: 0.90))
        .help(helpText)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .secondary: return isHovered ? ShadcnTokens.accent : ShadcnTokens.muted
        case .ghost: return isHovered ? ShadcnTokens.accent.opacity(0.85) : .clear
        case .outline: return isHovered ? ShadcnTokens.muted : .clear
        }
    }

    private var borderColor: Color {
        switch variant {
        case .secondary: return ShadcnTokens.border
        case .ghost: return .clear
        case .outline: return ShadcnTokens.borderStrong
        }
    }
}

// MARK: - @shadcn/skeleton

struct ShadcnSkeleton: View {
    var height: CGFloat = 14
    var cornerRadius: CGFloat = 6
    @State private var pulse = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(ShadcnTokens.accent.opacity(pulse ? 0.35 : 0.7))
            .frame(height: height)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }
}
