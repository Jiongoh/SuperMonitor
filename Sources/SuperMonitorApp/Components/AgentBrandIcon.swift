import SuperMonitorCore
import SwiftUI

/// Bespoke crisp vector marks for each of the 4 agents inside the black semicircle orb and detail panel.
/// Supports monochrome idle rendering and rich brand-color / Google 4-color gradient rendering when active.
struct AgentBrandIcon: View {
    let provider: AgentProvider
    var size: CGFloat = 20
    var color: Color = ShadcnTokens.foreground
    var useBrandGradient: Bool = false
    var gradientOpacity: Double = 1.0

    var body: some View {
        Group {
            if useBrandGradient && provider.isMulticolorBrand {
                let style = provider.brandLinearGradient(opacity: gradientOpacity)
                switch provider {
                case .codex:
                    CodexMark()
                        .stroke(style, style: StrokeStyle(lineWidth: max(1.4, size * 0.085), lineCap: .round, lineJoin: .round))
                case .claude:
                    ClaudeStarburstMark()
                        .stroke(style, style: StrokeStyle(lineWidth: max(1.5, size * 0.095), lineCap: .round))
                case .gemini:
                    GeminiSparkleMark()
                        .fill(style)
                case .antigravity:
                    AntigravityDeltaMark()
                        .stroke(style, style: StrokeStyle(lineWidth: max(1.65, size * 0.10), lineCap: .round, lineJoin: .round))
                }
            } else {
                switch provider {
                case .codex:
                    CodexMark()
                        .stroke(color, style: StrokeStyle(lineWidth: max(1.4, size * 0.085), lineCap: .round, lineJoin: .round))
                case .claude:
                    ClaudeStarburstMark()
                        .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.095), lineCap: .round))
                case .gemini:
                    GeminiSparkleMark()
                        .fill(color)
                case .antigravity:
                    AntigravityDeltaMark()
                        .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size * 0.09), lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// OpenAI / Codex inspired geometric hexagonal terminal knot.
private struct CodexMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outerR = min(rect.width, rect.height) * 0.45
        let innerR = outerR * 0.44

        // Outer hexagon
        for i in 0..<6 {
            let angle = CGFloat(i) * (.pi / 3) - .pi / 6
            let pt = CGPoint(x: c.x + cos(angle) * outerR, y: c.y + sin(angle) * outerR)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()

        // Interlocking inner aperture lines (3 rotated chords)
        for i in 0..<6 {
            let a1 = CGFloat(i) * (.pi / 3) - .pi / 6
            let a2 = a1 + (.pi / 3)
            let p1 = CGPoint(x: c.x + cos(a1) * innerR, y: c.y + sin(a1) * innerR)
            let p2 = CGPoint(x: c.x + cos(a2) * outerR * 0.88, y: c.y + sin(a2) * outerR * 0.88)
            path.move(to: p1)
            path.addLine(to: p2)
        }

        // Core hexagon
        for i in 0..<6 {
            let angle = CGFloat(i) * (.pi / 3) - .pi / 6
            let pt = CGPoint(x: c.x + cos(angle) * innerR, y: c.y + sin(angle) * innerR)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }
}

/// Anthropic / Claude inspired 8-ray geometric starburst spark.
private struct ClaudeStarburstMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let rLong = min(rect.width, rect.height) * 0.44
        let rShort = min(rect.width, rect.height) * 0.34
        let innerGap = min(rect.width, rect.height) * 0.08

        for i in 0..<8 {
            let angle = CGFloat(i) * (.pi / 4) - (.pi / 8)
            let len = (i % 2 == 0) ? rLong : rShort
            let start = CGPoint(x: c.x + cos(angle) * innerGap, y: c.y + sin(angle) * innerGap)
            let end = CGPoint(x: c.x + cos(angle) * len, y: c.y + sin(angle) * len)
            path.move(to: start)
            path.addLine(to: end)
        }
        return path
    }
}

/// Google Gemini inspired sleek 4-point concave star.
private struct GeminiSparkleMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cx = rect.midX
        let cy = rect.midY
        let r = min(rect.width, rect.height) * 0.48

        let top = CGPoint(x: cx, y: cy - r)
        let right = CGPoint(x: cx + r, y: cy)
        let bottom = CGPoint(x: cx, y: cy + r)
        let left = CGPoint(x: cx - r, y: cy)

        path.move(to: top)
        path.addQuadCurve(to: right, control: CGPoint(x: cx + r * 0.08, y: cy - r * 0.08))
        path.addQuadCurve(to: bottom, control: CGPoint(x: cx + r * 0.08, y: cy + r * 0.08))
        path.addQuadCurve(to: left, control: CGPoint(x: cx - r * 0.08, y: cy + r * 0.08))
        path.addQuadCurve(to: top, control: CGPoint(x: cx - r * 0.08, y: cy - r * 0.08))
        path.closeSubpath()
        return path
    }
}

/// Google Antigravity inspired ascending delta chevron with orbital arc.
private struct AntigravityDeltaMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height

        // Ascending A / delta silhouette
        let apex = CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.14)
        let leftFoot = CGPoint(x: rect.minX + w * 0.18, y: rect.minY + h * 0.84)
        let rightFoot = CGPoint(x: rect.minX + w * 0.82, y: rect.minY + h * 0.84)

        path.move(to: leftFoot)
        path.addCurve(
            to: apex,
            control1: CGPoint(x: rect.minX + w * 0.30, y: rect.minY + h * 0.46),
            control2: CGPoint(x: rect.minX + w * 0.41, y: rect.minY + h * 0.20)
        )
        path.addCurve(
            to: rightFoot,
            control1: CGPoint(x: rect.minX + w * 0.59, y: rect.minY + h * 0.20),
            control2: CGPoint(x: rect.minX + w * 0.70, y: rect.minY + h * 0.46)
        )

        // Subtle gravity-defying arch crossbar
        path.move(to: CGPoint(x: rect.minX + w * 0.31, y: rect.minY + h * 0.66))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.69, y: rect.minY + h * 0.66),
            control: CGPoint(x: rect.minX + w * 0.50, y: rect.minY + h * 0.52)
        )
        return path
    }
}
