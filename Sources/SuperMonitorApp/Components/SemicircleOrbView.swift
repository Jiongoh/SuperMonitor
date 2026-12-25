import AppKit
import SuperMonitorCore
import SwiftUI

/// Unified geometry for the ALWAYS-FULL 360° black circular orb.
/// The panel is always a fixed square centered on the circle; when docked, its center sits flush on the screen border
/// and the screen boundary naturally clips off the outer half (no view swapping or abrupt size jumps).
enum OrbGeometry {
    /// Full expanded circle radius when hovered, dragging, or inspecting details.
    static let radius: CGFloat = 88
    static let diameter: CGFloat = radius * 2
    /// Transparent outer margin around the full 360° rim so two-layer shadows and neon bloom fade to 0% with zero clipping.
    static let glowBleed: CGFloat = 48
    /// Compact idle scale when resting on the screen edge (~55pt effective radius).
    static let restScale: CGFloat = 0.62
    static let restRadius: CGFloat = radius * restScale
    static let innerHubRadius: CGFloat = 18

    /// Fixed square panel dimensions for the 360° circle + unclipped glow margin.
    static let panelSide: CGFloat = diameter + glowBleed * 2
    static let panelSize: CGSize = CGSize(width: panelSide, height: panelSide)
    static let circleCenter: CGPoint = CGPoint(x: panelSide / 2, y: panelSide / 2)

    /// Computes the `(start, end)` SwiftUI degrees for sector `index` (0..<4) given:
    /// - `midAngleDeg`: center orientation of the 4-sector fan
    /// - `morph`: 0.0 = 4 × 45° (180° docked semicircle), 1.0 = 4 × 90° (360° full spinning wheel)
    static func sectorAngles(for index: Int, midAngleDeg: Double, morph: Double) -> (start: Double, end: Double) {
        let clampedMorph = min(max(morph, 0.0), 1.0)
        let sectorSpan = 45.0 + 45.0 * clampedMorph
        let totalSpan = sectorSpan * 4.0
        let fanStart = midAngleDeg - totalSpan / 2.0
        let start = fanStart + Double(index) * sectorSpan
        return (start, start + sectorSpan)
    }

    /// Returns which of the 4 providers owns a given local SwiftUI point inside the visible orb, or nil if outside.
    static func hitProvider(
        at point: CGPoint,
        midAngleDeg: Double,
        morph: Double,
        clipRect: CGRect,
        activeRadius: CGFloat = radius
    ) -> AgentProvider? {
        guard clipRect.contains(point) else { return nil }
        let dx = point.x - circleCenter.x
        let dy = point.y - circleCenter.y
        let dist = hypot(dx, dy)
        let scaleFactor = activeRadius / radius
        guard dist <= activeRadius else { return nil }
        guard dist >= innerHubRadius * scaleFactor else { return nil }

        let pointDeg = atan2(dy, dx) * 180.0 / .pi
        let clampedMorph = min(max(morph, 0.0), 1.0)
        let sectorSpan = 45.0 + 45.0 * clampedMorph
        let totalSpan = sectorSpan * 4.0
        let fanStart = midAngleDeg - totalSpan / 2.0

        // Normalize angle relative to fanStart into [0, 360)
        var rel = (pointDeg - fanStart).truncatingRemainder(dividingBy: 360.0)
        if rel < 0 { rel += 360.0 }
        guard rel <= totalSpan else { return nil }

        let idx = min(3, max(0, Int(rel / sectorSpan)))
        return AgentProvider.allCases[idx]
    }

    static func isInsideVisibleOrb(
        _ point: CGPoint,
        clipRect: CGRect,
        activeRadius: CGFloat = radius
    ) -> Bool {
        guard clipRect.contains(point) else { return false }
        let dx = point.x - circleCenter.x
        let dy = point.y - circleCenter.y
        return hypot(dx, dy) <= activeRadius
    }
}

/// A single wedge shape anchored at the circle center.
struct OrbSectorShape: Shape {
    let center: CGPoint
    let outerRadius: CGFloat
    let innerRadius: CGFloat
    let startAngle: Angle
    let endAngle: Angle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: center,
            radius: outerRadius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: innerRadius,
            startAngle: endAngle,
            endAngle: startAngle,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

/// Outer arc tracing a sector or rim, smoothly animatable via `progress` (0...1).
struct OrbSectorArcShape: Shape {
    let center: CGPoint
    let radius: CGFloat
    let startAngle: Angle
    let endAngle: Angle
    var progress: Double = 1.0

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0.001 else { return path }
        let span = endAngle.degrees - startAngle.degrees
        let currentEnd = Angle.degrees(startAngle.degrees + span * clamped)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: currentEnd,
            clockwise: false
        )
        return path
    }
}

/// Pure timestamp-driven fade envelope for smooth neon warm-up (fade-in) and gentle afterglow (fade-out).
private struct GlowEnvelope: Equatable {
    var isActive: Bool = false
    var baseValue: Double = 0.0
    var changedAt: TimeInterval = 0.0
    var fadeInDuration: TimeInterval = 0.85
    var fadeOutDuration: TimeInterval = 1.25

    func value(at now: TimeInterval) -> Double {
        let elapsed = max(0, now - changedAt)
        if isActive {
            let t = min(1.0, elapsed / max(0.01, fadeInDuration))
            let eased = 1.0 - pow(1.0 - t, 3.0)
            return baseValue + (1.0 - baseValue) * eased
        } else {
            let t = min(1.0, elapsed / max(0.01, fadeOutDuration))
            let eased = 1.0 - pow(1.0 - t, 2.4)
            return max(0.0, baseValue * (1.0 - eased))
        }
    }

    mutating func transition(to active: Bool, at now: TimeInterval) {
        guard active != isActive else { return }
        baseValue = value(at: now)
        isActive = active
        changedAt = now
    }
}

/// Unified always-full 360° obsidian orb.
/// - Docked: centered on screen border (outer half naturally clipped by screen edge); 4 sectors span 4×45° = 180°.
/// - Hover: smoothly springs larger from compact resting scale while staying docked.
/// - Dragging: physically pulls out from the screen edge revealing the complete 360° circle while its 4 sectors
///   smoothly fan open from 4×45° → 4×90° and rotate continuously!
/// - Released: glides back into the nearest edge/corner while spinning gracefully down and folding 4×90° → 4×45°.
struct SemicircleOrbView: View {
    @ObservedObject var store: MonitorStore
    var onDragBegan: (CGPoint) -> Void
    var onDragMoved: (CGPoint) -> Void
    var onDragEnded: (CGPoint) -> Void

    @State private var dragStartScreenPoint: CGPoint?
    @State private var isDraggingWindow = false
    @State private var pressedProvider: AgentProvider?
    @State private var hoverCollapseWorkItem: DispatchWorkItem?

    // Smooth neon warm-up / afterglow fade envelopes
    @State private var globalNeonEnvelope = GlowEnvelope()
    @State private var sectorEnvelopes: [AgentProvider: GlowEnvelope] = Dictionary(
        uniqueKeysWithValues: AgentProvider.allCases.map { ($0, GlowEnvelope()) }
    )
    @State private var retainedNeonProviders: [AgentProvider] = []
    @State private var isAfterglowActive: Bool = false
    @State private var afterglowStopWorkItem: DispatchWorkItem?

    private let center = OrbGeometry.circleCenter
    private let panelSize = OrbGeometry.panelSize

    private var isActivated: Bool { store.isOrbActivated }
    private var currentHitRadius: CGFloat {
        isActivated ? OrbGeometry.radius : OrbGeometry.restRadius
    }

    private var activeWorkingSignature: [AgentProvider] {
        AgentProvider.allCases.filter { store.isWorking($0) }
    }

    private var shouldRunTimeline: Bool {
        store.hasAnyWorkingProvider || isAfterglowActive || store.isDraggingOrb || store.isOrbSettling
    }

    private var visualScale: CGFloat {
        if store.isDraggingOrb || store.isOrbSettling {
            return 1.0
        }
        return isActivated ? 1.0 : OrbGeometry.restScale
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !shouldRunTimeline)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            unifiedOrbCanvas(time: time)
        }
        .frame(width: panelSize.width, height: panelSize.height)
        .mask(screenBoundaryMask)
        .contentShape(Rectangle())
        .onChange(of: activeWorkingSignature) { _, newWorking in
            syncGlowEnvelopes(with: newWorking)
        }
        .onAppear {
            syncGlowEnvelopes(with: activeWorkingSignature)
        }
        .onContinuousHover { phase in
            guard !store.isDraggingOrb else { return }
            switch phase {
            case .active(let location):
                let inside = OrbGeometry.isInsideVisibleOrb(
                    location,
                    clipRect: store.orbClipRect,
                    activeRadius: currentHitRadius
                )
                if inside {
                    hoverCollapseWorkItem?.cancel()
                    hoverCollapseWorkItem = nil
                    if !store.isOrbHovered {
                        store.isOrbHovered = true
                    }
                    let hit = OrbGeometry.hitProvider(
                        at: location,
                        midAngleDeg: store.orbMidAngleDeg,
                        morph: store.orbMorph,
                        clipRect: store.orbClipRect,
                        activeRadius: currentHitRadius
                    )
                    if store.hoveredProvider != hit {
                        store.hoveredProvider = hit
                    }
                } else {
                    store.hoveredProvider = nil
                    scheduleHoverCollapse()
                }
            case .ended:
                store.hoveredProvider = nil
                scheduleHoverCollapse()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let screenPt = NSEvent.mouseLocation
                    if dragStartScreenPoint == nil {
                        dragStartScreenPoint = screenPt
                        pressedProvider = OrbGeometry.hitProvider(
                            at: value.startLocation,
                            midAngleDeg: store.orbMidAngleDeg,
                            morph: store.orbMorph,
                            clipRect: store.orbClipRect,
                            activeRadius: currentHitRadius
                        )
                        isDraggingWindow = false
                    }

                    if let start = dragStartScreenPoint {
                        let moved = hypot(screenPt.x - start.x, screenPt.y - start.y)
                        if !isDraggingWindow && moved > 5 {
                            isDraggingWindow = true
                            pressedProvider = nil
                            hoverCollapseWorkItem?.cancel()
                            hoverCollapseWorkItem = nil
                            onDragBegan(screenPt)
                        }
                        if isDraggingWindow {
                            onDragMoved(screenPt)
                        }
                    }
                }
                .onEnded { value in
                    let screenPt = NSEvent.mouseLocation
                    if isDraggingWindow {
                        onDragEnded(screenPt)
                    } else if let tapped = pressedProvider ?? OrbGeometry.hitProvider(
                        at: value.location,
                        midAngleDeg: store.orbMidAngleDeg,
                        morph: store.orbMorph,
                        clipRect: store.orbClipRect,
                        activeRadius: currentHitRadius
                    ) {
                        store.toggleSelection(tapped)
                    }
                    dragStartScreenPoint = nil
                    isDraggingWindow = false
                    pressedProvider = nil
                }
        )
    }

    /// Slices the 360° circle cleanly at the physical screen border so the hidden half never bleeds onto another monitor,
    /// while naturally uncovering the full circle pixel-by-pixel as you pull it away from the screen edge.
    private var screenBoundaryMask: some View {
        let rect = store.orbClipRect
        return Rectangle()
            .frame(width: max(0, rect.width), height: max(0, rect.height))
            .position(x: rect.midX, y: rect.midY)
            .frame(width: panelSize.width, height: panelSize.height)
    }

    private func syncGlowEnvelopes(with active: [AgentProvider]) {
        let now = Date().timeIntervalSinceReferenceDate
        let hasAny = !active.isEmpty

        if hasAny {
            retainedNeonProviders = active
            afterglowStopWorkItem?.cancel()
            afterglowStopWorkItem = nil
            isAfterglowActive = true
        } else if globalNeonEnvelope.isActive || globalNeonEnvelope.value(at: now) > 0.001 {
            isAfterglowActive = true
            afterglowStopWorkItem?.cancel()
            let stopItem = DispatchWorkItem {
                isAfterglowActive = false
                if activeWorkingSignature.isEmpty {
                    retainedNeonProviders = []
                }
            }
            afterglowStopWorkItem = stopItem
            DispatchQueue.main.asyncAfter(deadline: .now() + globalNeonEnvelope.fadeOutDuration + 0.12, execute: stopItem)
        }

        globalNeonEnvelope.transition(to: hasAny, at: now)
        for provider in AgentProvider.allCases {
            var env = sectorEnvelopes[provider] ?? GlowEnvelope()
            env.transition(to: active.contains(provider), at: now)
            sectorEnvelopes[provider] = env
        }
    }

    private func scheduleHoverCollapse() {
        guard store.isOrbHovered else { return }
        hoverCollapseWorkItem?.cancel()
        let item = DispatchWorkItem { [weak store] in
            guard let store, !store.isDraggingOrb else { return }
            store.isOrbHovered = false
            store.hoveredProvider = nil
        }
        hoverCollapseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11, execute: item)
    }

    // MARK: - Unified 360° Circle Canvas (Continuous Morph 180° ↔ 360°)

    @ViewBuilder
    private func unifiedOrbCanvas(time: TimeInterval) -> some View {
        let morph = store.orbMorph
        let midAngle = store.orbMidAngleDeg
        let sectorSpan = 45.0 + 45.0 * morph
        let fanStart = midAngle - sectorSpan * 2.0

        let neonIntensity = globalNeonEnvelope.value(at: time)
        let showNeon = neonIntensity > 0.002 && !retainedNeonProviders.isEmpty
        let neonProviders = retainedNeonProviders
        let globalBreath = showNeon ? (0.5 - 0.5 * cos(time * .pi * 1.10)) : 0.0
        let neonPhaseDegrees = (time * 72.0 + midAngle * 0.4).truncatingRemainder(dividingBy: 360.0)

        ZStack {
            // 0. Two-layer Apple natural drop shadow (tight contact + wide ambient; fades cleanly to 0% inside 48pt glowBleed)
            Circle()
                .fill(Color.black.opacity(0.30))
                .frame(width: OrbGeometry.diameter - 2, height: OrbGeometry.diameter - 2)
                .blur(radius: 4)
                .offset(y: 1)
                .position(center)

            Circle()
                .fill(Color.black.opacity(0.42 + 0.08 * morph))
                .frame(width: OrbGeometry.diameter - 2, height: OrbGeometry.diameter - 2)
                .blur(radius: 14 + 2 * morph)
                .offset(y: 4 * morph)
                .position(center)

            if showNeon {
                // Per-active-sector directional colored outer glow shadow (rotates & fans smoothly with the sector!)
                ForEach(Array(AgentProvider.allCases.enumerated()), id: \.element.id) { index, provider in
                    let sectorIntensity = (sectorEnvelopes[provider] ?? GlowEnvelope()).value(at: time)
                    if sectorIntensity > 0.002 {
                        let angles = OrbGeometry.sectorAngles(for: index, midAngleDeg: midAngle, morph: morph)
                        let sectorBreath = 0.5 - 0.5 * cos((time * .pi * 1.15) + Double(index) * 0.65)
                        OrbSectorArcShape(
                            center: center,
                            radius: OrbGeometry.radius + 1,
                            startAngle: .degrees(angles.start),
                            endAngle: .degrees(angles.end),
                            progress: 1.0
                        )
                        .stroke(
                            provider.brandLinearGradient(opacity: (0.42 + 0.36 * sectorBreath) * sectorIntensity),
                            style: StrokeStyle(lineWidth: 10, lineCap: .round)
                        )
                        .blur(radius: 12 + 4 * sectorBreath)
                    }
                }

                // Full 360° flowing neon outer edge halo
                let outerNeonColors = AgentProvider.compositeNeonColors(
                    for: neonProviders,
                    opacity: (0.45 + 0.30 * globalBreath) * neonIntensity
                )
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: outerNeonColors,
                            center: .center,
                            angle: .degrees(neonPhaseDegrees)
                        ),
                        lineWidth: 11
                    )
                    .frame(width: OrbGeometry.diameter, height: OrbGeometry.diameter)
                    .blur(radius: 13)
                    .position(center)
            } else if morph > 0.01 {
                // Subtle cool-silver rotational aura while spinning in idle mode
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [
                                Color.white.opacity(0.03 * morph),
                                Color.white.opacity(0.22 * morph),
                                Color.white.opacity(0.04 * morph),
                                Color.white.opacity(0.16 * morph),
                                Color.white.opacity(0.03 * morph)
                            ],
                            center: .center,
                            angle: .degrees(midAngle * 1.3)
                        ),
                        lineWidth: 8
                    )
                    .frame(width: OrbGeometry.diameter + 1, height: OrbGeometry.diameter + 1)
                    .blur(radius: 10)
                    .position(center)
            }

            // 1. Always-complete 360° pure black obsidian disk
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(hex: store.isDraggingOrb ? 0x15151B : 0x0E0E12),
                            Color(hex: 0x050507)
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: OrbGeometry.radius
                    )
                )
                .frame(width: OrbGeometry.diameter - 1, height: OrbGeometry.diameter - 1)
                .position(center)

            // 1b. Subtle flowing neon inner rim sheen when agents are working
            if showNeon {
                let bodyNeonColors = AgentProvider.compositeNeonColors(
                    for: neonProviders,
                    opacity: (0.14 + 0.12 * globalBreath) * neonIntensity
                )
                Circle()
                    .fill(
                        AngularGradient(
                            colors: bodyNeonColors,
                            center: .center,
                            angle: .degrees(neonPhaseDegrees)
                        )
                    )
                    .frame(width: OrbGeometry.diameter - 1, height: OrbGeometry.diameter - 1)
                    .mask(
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [.clear, .white.opacity(0.35), .white],
                                    center: .center,
                                    startRadius: OrbGeometry.innerHubRadius + 6,
                                    endRadius: OrbGeometry.radius
                                )
                            )
                            .frame(width: OrbGeometry.diameter - 1, height: OrbGeometry.diameter - 1)
                    )
                    .position(center)
            }

            // 2. Four continuously morphing & rotating sectors (4×45° ↔ 4×90°)
            ForEach(Array(AgentProvider.allCases.enumerated()), id: \.element.id) { index, provider in
                sectorLayer(for: provider, index: index, midAngle: midAngle, morph: morph, time: time)
            }

            // 3. Radial divider spokes — smoothly open from 180° fan to 360° cross without any pop!
            Path { path in
                let spokeCount = morph > 0.995 ? 4 : 5
                for k in 0..<spokeCount {
                    let deg = fanStart + Double(k) * sectorSpan
                    let rad = deg * .pi / 180.0
                    let innerPt = CGPoint(
                        x: center.x + cos(rad) * OrbGeometry.innerHubRadius,
                        y: center.y + sin(rad) * OrbGeometry.innerHubRadius
                    )
                    let outerPt = CGPoint(
                        x: center.x + cos(rad) * (OrbGeometry.radius - 1),
                        y: center.y + sin(rad) * (OrbGeometry.radius - 1)
                    )
                    path.move(to: innerPt)
                    path.addLine(to: outerPt)
                }
            }
            .stroke(ShadcnTokens.border.opacity(isActivated ? 0.88 : 0.65), lineWidth: 0.95)

            // 4. Center precision obsidian core hub
            Circle()
                .fill(Color(hex: 0x050507))
                .frame(width: OrbGeometry.innerHubRadius * 2, height: OrbGeometry.innerHubRadius * 2)
                .overlay(
                    Circle()
                        .stroke(
                            store.isDraggingOrb
                                ? ShadcnTokens.foreground.opacity(0.55)
                                : ShadcnTokens.borderStrong.opacity(0.75),
                            lineWidth: 0.95
                        )
                )
                .position(center)

            // Subtle tactile center dot
            Circle()
                .fill(
                    store.isRefreshing
                        ? ShadcnTokens.info
                        : (store.isDraggingOrb ? ShadcnTokens.foreground.opacity(0.85) : ShadcnTokens.subtleForeground.opacity(0.65))
                )
                .frame(width: store.isDraggingOrb ? 5.0 : 4.2, height: store.isDraggingOrb ? 5.0 : 4.2)
                .shadow(color: store.isDraggingOrb ? ShadcnTokens.foreground.opacity(0.45) : .clear, radius: 4)
                .position(center)

            // 5. Complete 360° outer rim finish (crossfades smoothly between obsidian rim, spin specular, and flowing neon)
            let idleRimFactor = max(0.0, 1.0 - neonIntensity)
            if idleRimFactor > 0.002 {
                if morph > 0.01 {
                    Circle()
                        .stroke(
                            AngularGradient(
                                colors: [
                                    ShadcnTokens.borderStrong.opacity(0.35 * idleRimFactor),
                                    ShadcnTokens.foreground.opacity((0.35 + 0.30 * morph) * idleRimFactor),
                                    ShadcnTokens.borderStrong.opacity(0.35 * idleRimFactor),
                                    ShadcnTokens.foreground.opacity((0.25 + 0.25 * morph) * idleRimFactor),
                                    ShadcnTokens.borderStrong.opacity(0.35 * idleRimFactor)
                                ],
                                center: .center,
                                angle: .degrees(midAngle * 1.3)
                            ),
                            lineWidth: 1.3
                        )
                        .frame(width: OrbGeometry.diameter - 1.6, height: OrbGeometry.diameter - 1.6)
                        .position(center)
                } else {
                    Circle()
                        .stroke(
                            ShadcnTokens.borderStrong.opacity((isActivated ? 0.52 : 0.36) * idleRimFactor),
                            lineWidth: 2.0
                        )
                        .frame(width: OrbGeometry.diameter - 1.8, height: OrbGeometry.diameter - 1.8)
                        .blur(radius: 1.2)
                        .position(center)

                    Circle()
                        .stroke(
                            ShadcnTokens.borderStrong.opacity((isActivated ? 0.44 : 0.28) * idleRimFactor),
                            lineWidth: 0.85
                        )
                        .frame(width: OrbGeometry.diameter - 1.6, height: OrbGeometry.diameter - 1.6)
                        .position(center)
                }
            }

            if showNeon {
                let midGlowColors = AgentProvider.compositeNeonColors(
                    for: neonProviders,
                    opacity: (0.68 + 0.25 * globalBreath) * neonIntensity
                )
                let coreTubeColors = AgentProvider.compositeNeonColors(
                    for: neonProviders,
                    opacity: 0.92 * neonIntensity
                )

                Circle()
                    .stroke(
                        AngularGradient(colors: midGlowColors, center: .center, angle: .degrees(neonPhaseDegrees)),
                        lineWidth: 4.0
                    )
                    .frame(width: OrbGeometry.diameter - 1.6, height: OrbGeometry.diameter - 1.6)
                    .blur(radius: 3.5)
                    .position(center)

                Circle()
                    .stroke(
                        AngularGradient(colors: coreTubeColors, center: .center, angle: .degrees(neonPhaseDegrees)),
                        lineWidth: 1.5
                    )
                    .frame(width: OrbGeometry.diameter - 1.6, height: OrbGeometry.diameter - 1.6)
                    .position(center)
            }
        }
        // Scales strictly around the exact center of the 360° circle (which sits flush on the screen border when docked!)
        .scaleEffect(visualScale, anchor: .center)
        .animation(.spring(response: 0.30, dampingFraction: 0.74), value: visualScale)
    }

    @ViewBuilder
    private func sectorLayer(
        for provider: AgentProvider,
        index: Int,
        midAngle: Double,
        morph: Double,
        time: TimeInterval
    ) -> some View {
        let angles = OrbGeometry.sectorAngles(for: index, midAngleDeg: midAngle, morph: morph)
        let isSelected = !store.isDraggingOrb && store.selectedProvider == provider && store.isDetailPresented
        let isHovered = !store.isDraggingOrb && store.hoveredProvider == provider
        let isPressed = pressedProvider == provider && !isDraggingWindow
        let glowIntensity = (sectorEnvelopes[provider] ?? GlowEnvelope()).value(at: time)
        let showGlow = glowIntensity > 0.002
        let state = store.state(for: provider)

        let breath: Double = showGlow
            ? (0.5 - 0.5 * cos((time * .pi * 1.15) + Double(index) * 0.65))
            : 0.0

        let sectorMidDeg = (angles.start + angles.end) / 2.0
        let sectorMidRad = sectorMidDeg * .pi / 180.0
        let iconRadius = OrbGeometry.radius * (0.59 - 0.03 * morph)
        let iconPoint = CGPoint(
            x: center.x + cos(sectorMidRad) * iconRadius,
            y: center.y + sin(sectorMidRad) * iconRadius
        )

        ZStack {
            // Sector fill highlight on hover / selection
            OrbSectorShape(
                center: center,
                outerRadius: OrbGeometry.radius - 1,
                innerRadius: OrbGeometry.innerHubRadius,
                startAngle: .degrees(angles.start),
                endAngle: .degrees(angles.end)
            )
            .fill(sectorFillColor(isSelected: isSelected, isHovered: isHovered, isPressed: isPressed))
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .animation(.easeOut(duration: 0.18), value: isSelected)
            .animation(.easeOut(duration: 0.10), value: isPressed)

            // Breathing ambient sector wash (fades smoothly in & out with glowIntensity)
            if showGlow {
                OrbSectorShape(
                    center: center,
                    outerRadius: OrbGeometry.radius - 1,
                    innerRadius: OrbGeometry.innerHubRadius,
                    startAngle: .degrees(angles.start),
                    endAngle: .degrees(angles.end)
                )
                .fill(
                    provider == .antigravity
                        ? AnyShapeStyle(provider.brandLinearGradient(opacity: (0.08 + 0.14 * breath) * glowIntensity))
                        : AnyShapeStyle(provider.brandThemeColor.opacity((0.07 + 0.13 * breath) * glowIntensity))
                )
            }

            // Outer rim micro-gauge track (adapts padding smoothly from 4° at 45° sector to 7° at 90° sector)
            let pad = 4.0 + 3.0 * morph
            let arcStart = angles.start + pad
            let arcEnd = angles.end - pad
            let gaugeRadius = OrbGeometry.radius - 5.5

            OrbSectorArcShape(
                center: center,
                radius: gaugeRadius,
                startAngle: .degrees(arcStart),
                endAngle: .degrees(arcEnd),
                progress: 1.0
            )
            .stroke(
                ShadcnTokens.accent.opacity(0.85),
                style: StrokeStyle(
                    lineWidth: (isHovered || isSelected) ? 3.2 : (2.4 + 0.8 * glowIntensity),
                    lineCap: .round,
                    dash: isDisconnected(state) ? [3, 3] : []
                )
            )

            // Idle remaining quota rim arc
            let baseArcProgress = remainingRatio(for: state) ?? 0
            let baseArcWidth: CGFloat = (isHovered || isSelected) ? 3.4 : (2.5 + 0.9 * glowIntensity)
            let idleArcOpacity = max(0.0, 1.0 - glowIntensity)

            if idleArcOpacity > 0.002 {
                OrbSectorArcShape(
                    center: center,
                    radius: gaugeRadius,
                    startAngle: .degrees(arcStart),
                    endAngle: .degrees(arcEnd),
                    progress: baseArcProgress
                )
                .stroke(
                    rimAccentColor(for: state).opacity(idleArcOpacity),
                    style: StrokeStyle(lineWidth: baseArcWidth, lineCap: .round)
                )
                .shadow(
                    color: (isHovered || isSelected) ? rimAccentColor(for: state).opacity(0.45 * idleArcOpacity) : .clear,
                    radius: 4
                )
            }

            // Working brand-colored rim arc
            if showGlow {
                let activeArcProgress = max(baseArcProgress, 0.25)
                OrbSectorArcShape(
                    center: center,
                    radius: gaugeRadius,
                    startAngle: .degrees(arcStart),
                    endAngle: .degrees(arcEnd),
                    progress: activeArcProgress
                )
                .stroke(
                    provider.isMulticolorBrand
                        ? AnyShapeStyle(provider.brandLinearGradient(opacity: (0.70 + 0.30 * breath) * glowIntensity))
                        : AnyShapeStyle(provider.brandThemeColor.opacity((0.68 + 0.32 * breath) * glowIntensity)),
                    style: StrokeStyle(lineWidth: baseArcWidth, lineCap: .round)
                )
                .shadow(
                    color: (provider.isMulticolorBrand ? provider.brandThemeColor : provider.brandGlowColor)
                        .opacity((0.45 + 0.42 * breath) * glowIntensity),
                    radius: 4 + 4 * breath
                )
            }

            // Soft layered breathing halo behind active agent icon
            if showGlow {
                Circle()
                    .fill(
                        provider == .antigravity
                            ? AnyShapeStyle(provider.brandAngularGradient(opacity: (0.26 + 0.34 * breath) * glowIntensity, phaseDegrees: time * 42))
                            : AnyShapeStyle(provider.brandGlowColor.opacity((0.18 + 0.28 * breath) * glowIntensity))
                    )
                    .frame(width: 25 + 8 * breath, height: 25 + 8 * breath)
                    .blur(radius: 7 + 4 * breath)
                    .position(iconPoint)
            }

            // Upright agent icon smoothly orbiting inside its expanding/folding sector
            let baseIconScale: CGFloat = isPressed ? 0.88 : (isSelected ? 1.15 : (isHovered ? 1.09 : 1.0))
            let workingBreathScale: CGFloat = CGFloat(1.0 + 0.08 * breath * glowIntensity)

            ZStack {
                if idleArcOpacity > 0.002 {
                    AgentBrandIcon(
                        provider: provider,
                        size: 20,
                        color: idleIconColor(for: state, isSelected: isSelected, isHovered: isHovered)
                    )
                    .opacity(idleArcOpacity)
                }

                if showGlow {
                    AgentBrandIcon(
                        provider: provider,
                        size: 20,
                        color: provider.brandThemeColor.opacity(0.76 + 0.24 * breath),
                        useBrandGradient: provider.isMulticolorBrand,
                        gradientOpacity: 0.78 + 0.22 * breath
                    )
                    .opacity(glowIntensity)
                }
            }
            .scaleEffect(baseIconScale * workingBreathScale)
            .shadow(
                color: showGlow
                    ? (provider == .antigravity ? Color(hex: 0xFBBC05).opacity((0.35 + 0.35 * breath) * glowIntensity) : provider.brandThemeColor.opacity((0.55 + 0.45 * breath) * glowIntensity))
                    : ((isSelected || isHovered) ? ShadcnTokens.foreground.opacity(0.28) : .clear),
                radius: showGlow ? (4 + 5 * breath) : 6
            )
            .position(iconPoint)
            .animation(ShadcnMotion.microSpring, value: isPressed)
            .animation(ShadcnMotion.microSpring, value: isSelected)
            .animation(ShadcnMotion.microSpring, value: isHovered)
        }
    }

    private func sectorFillColor(isSelected: Bool, isHovered: Bool, isPressed: Bool) -> Color {
        if isPressed { return Color(hex: 0x2B2B33) }
        if isSelected { return Color(hex: 0x22222A) }
        if isHovered { return Color(hex: 0x17171D) }
        return .clear
    }

    private func isDisconnected(_ state: ProviderFetchState) -> Bool {
        if case .disconnected = state { return true }
        return false
    }

    private func remainingRatio(for state: ProviderFetchState) -> Double? {
        switch state {
        case .ready(let report):
            guard let pct = report.primaryRemainingPercent else { return nil }
            return min(max(pct / 100.0, 0.04), 1.0)
        case .error:
            return 1.0
        case .idle, .loading, .disconnected:
            return nil
        }
    }

    private func rimAccentColor(for state: ProviderFetchState) -> Color {
        switch state {
        case .ready(let report):
            switch report.tightestWindow?.healthLevel ?? .healthy {
            case .healthy: return ShadcnTokens.foreground.opacity(0.9)
            case .warning: return ShadcnTokens.warning
            case .critical: return ShadcnTokens.destructive
            }
        case .error:
            return ShadcnTokens.destructive.opacity(0.85)
        default:
            return ShadcnTokens.subtleForeground
        }
    }

    private func idleIconColor(
        for state: ProviderFetchState,
        isSelected: Bool,
        isHovered: Bool
    ) -> Color {
        if case .disconnected = state {
            return (isSelected || isHovered) ? ShadcnTokens.mutedForeground : ShadcnTokens.subtleForeground
        }
        if case .error = state {
            return Color(hex: 0xFCA5A5)
        }
        return (isSelected || isHovered) ? ShadcnTokens.foreground : ShadcnTokens.foreground.opacity(0.88)
    }
}
