import AppKit
import Combine
import SuperMonitorCore
import SwiftUI

/// Custom NSHostingView that passes mouse events outside the visible portion of the 360° circle straight through
/// to underlying windows, and provides a native right-click context menu.
final class SemicircleOrbHostingView<Content: View>: NSHostingView<Content> {
    var activeRadiusProvider: () -> CGFloat = { OrbGeometry.restRadius }
    var clipRectProvider: () -> CGRect = { CGRect(origin: .zero, size: OrbGeometry.panelSize) }
    var isDraggingProvider: () -> Bool = { false }
    var contextMenuBuilder: (() -> NSMenu)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let swiftUIPoint = CGPoint(x: point.x, y: bounds.height - point.y)
        if isDraggingProvider() {
            let c = OrbGeometry.circleCenter
            guard hypot(swiftUIPoint.x - c.x, swiftUIPoint.y - c.y) <= OrbGeometry.radius + 6 else {
                return nil
            }
            return super.hitTest(point)
        }
        guard OrbGeometry.isInsideVisibleOrb(
            swiftUIPoint,
            clipRect: clipRectProvider(),
            activeRadius: activeRadiusProvider()
        ) else {
            return nil
        }
        return super.hitTest(point)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        return contextMenuBuilder?()
    }
}

/// Non-activating borderless floating NSPanel for the unified 360° orb.
/// Overrides `constrainFrameRect` so the 360° window can center cleanly on any screen border (outer half clipped by screen).
final class FloatingOrbPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

/// Keyable floating NSPanel for the expanded shadcn-styled quota detail popover.
final class DetailPopoverPanel: NSPanel {
    var onEscapePressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Allow the transparent 48pt shadow buffer to extend near screen edges without shifting the visible card.
        return frameRect
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscapePressed?()
            return
        }
        super.keyDown(with: event)
    }
}

/// Smooth 120fps damped spring physics animator for NSPanel frame transitions.
@MainActor
final class SpringFrameAnimator {
    private var timer: DispatchSourceTimer?
    private var currentFrame: CGRect = .zero
    private var targetFrame: CGRect = .zero
    private var velX: CGFloat = 0
    private var velY: CGFloat = 0
    private var velW: CGFloat = 0
    private var velH: CGFloat = 0

    func animate(
        panel: NSPanel,
        to target: CGRect,
        stiffness: CGFloat = 290,
        damping: CGFloat = 24,
        onStep: ((CGRect) -> Void)? = nil,
        onComplete: (() -> Void)? = nil
    ) {
        cancel()
        currentFrame = panel.frame
        targetFrame = target
        velX = 0
        velY = 0
        velW = 0
        velH = 0

        let dt: CGFloat = 1.0 / 120.0
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .microseconds(8333))
        timer.setEventHandler { [weak self, weak panel] in
            guard let self, let panel else { return }

            func step(_ val: inout CGFloat, _ vel: inout CGFloat, target: CGFloat) {
                let force = (target - val) * stiffness
                let dampForce = vel * damping
                vel += (force - dampForce) * dt
                val += vel * dt
            }

            var x = self.currentFrame.origin.x
            var y = self.currentFrame.origin.y
            var w = self.currentFrame.size.width
            var h = self.currentFrame.size.height

            step(&x, &self.velX, target: self.targetFrame.origin.x)
            step(&y, &self.velY, target: self.targetFrame.origin.y)
            step(&w, &self.velW, target: self.targetFrame.size.width)
            step(&h, &self.velH, target: self.targetFrame.size.height)

            self.currentFrame = CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
            panel.setFrame(self.currentFrame, display: true)
            onStep?(self.currentFrame)

            let posDelta = abs(self.targetFrame.origin.x - x)
                + abs(self.targetFrame.origin.y - y)
                + abs(self.targetFrame.size.width - w)
                + abs(self.targetFrame.size.height - h)
            let speed = abs(self.velX) + abs(self.velY) + abs(self.velW) + abs(self.velH)

            if posDelta < 0.35 && speed < 1.5 {
                panel.setFrame(self.targetFrame, display: true)
                onStep?(self.targetFrame)
                self.cancel()
                onComplete?()
            }
        }
        self.timer = timer
        timer.resume()
    }

    func cancel() {
        timer?.cancel()
        timer = nil
    }
}

/// Orchestrates the ALWAYS-FULL 360° orb panel, its continuous sector fan-out/fan-in + spin kinematics,
/// dynamic screen-border clipping, the anchored shadcn detail popover, and backup menu bar controls.
@MainActor
final class FloatingOrbController: NSObject {
    let store: MonitorStore

    private var orbPanel: FloatingOrbPanel!
    private var detailPanel: DetailPopoverPanel!
    private var statusItem: NSStatusItem?

    private let orbSpringAnimator = SpringFrameAnimator()
    private let detailSpringAnimator = SpringFrameAnimator()
    private var detailAnimationGeneration: Int = 0

    // Unified 120fps kinematic loop for smooth drag spin-up & release settle (0% CPU when idle)
    private var kinematicTimer: DispatchSourceTimer?
    private var angularVelocityDegPerSec: Double = 0.0
    private var settleStartTime: TimeInterval = 0
    private var settleDuration: TimeInterval = 0.56
    private var settleStartMorph: Double = 0
    private var settleStartAngle: Double = 0
    private var settleTargetAngle: Double = 0
    private var activeDragScreen: NSScreen?

    private var dragGrabOffset: CGVector = .zero
    private var dragCurrentMousePoint: CGPoint = .zero
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var screenChangeObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    private let cornerInset: CGFloat = 24
    private let popoverGap: CGFloat = 12
    private let detailCardWidth: CGFloat = 392
    private let detailShadowInset: CGFloat = QuotaDetailPanelView.shadowInset

    init(store: MonitorStore) {
        self.store = store
        super.init()
        setupOrbPanel()
        setupDetailPanel()
        setupStatusItem()
        setupObservers()
        bindStoreCallbacks()
        applyWindowLevels()
        let screen = activeScreen()
        applyOrbFrame(for: store.dockPosition, on: screen, animated: false)
        store.orbMidAngleDeg = MonitorStore.dockedMidAngle(for: store.dockPosition.edge)
        store.orbMorph = 0.0
        updateScreenClipRect(for: orbPanel.frame, on: screen)
    }

    func show() {
        orbPanel.orderFrontRegardless()
        store.start()
    }

    func toggleOrbVisibility() {
        if orbPanel.isVisible {
            hideDetailPanel()
            orbPanel.orderOut(nil)
        } else {
            let screen = activeScreen()
            applyOrbFrame(for: store.dockPosition, on: screen, animated: false)
            updateScreenClipRect(for: orbPanel.frame, on: screen)
            orbPanel.orderFrontRegardless()
        }
    }

    // MARK: - Panel Setup

    private func setupOrbPanel() {
        let panel = FloatingOrbPanel(
            contentRect: NSRect(origin: .zero, size: OrbGeometry.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = false

        let rootView = SemicircleOrbView(
            store: store,
            onDragBegan: { [weak self] mousePt in
                self?.handleDragBegan(at: mousePt)
            },
            onDragMoved: { [weak self] mousePt in
                self?.handleDragMoved(to: mousePt)
            },
            onDragEnded: { [weak self] mousePt in
                self?.handleDragEnded(at: mousePt)
            }
        )

        let hosting = SemicircleOrbHostingView(rootView: rootView)
        hosting.activeRadiusProvider = { [weak self] in
            guard let self else { return OrbGeometry.restRadius }
            return self.store.isOrbActivated ? (OrbGeometry.radius + 4) : (OrbGeometry.restRadius + 2)
        }
        hosting.clipRectProvider = { [weak self] in
            self?.store.orbClipRect ?? CGRect(origin: .zero, size: OrbGeometry.panelSize)
        }
        hosting.isDraggingProvider = { [weak self] in
            self?.store.isDraggingOrb ?? false
        }
        hosting.contextMenuBuilder = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.orbPanel = panel
    }

    private func setupDetailPanel() {
        let initialSize = CGSize(
            width: detailCardWidth + detailShadowInset * 2,
            height: 440 + detailShadowInset * 2
        )
        let panel = DetailPopoverPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.onEscapePressed = { [weak self] in
            self?.store.closePanel()
        }

        let detailView = QuotaDetailPanelView(
            store: store,
            onClose: { [weak self] in
                self?.store.closePanel()
            }
        )

        let hosting = NSHostingView(rootView: detailView)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.detailPanel = panel
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "SuperMonitor")
            button.image?.isTemplate = true
            button.toolTip = "SuperMonitor"
        }
        item.menu = buildContextMenu()
        self.statusItem = item
    }

    private func bindStoreCallbacks() {
        store.onSelectionChanged = { [weak self] selected in
            guard let self else { return }
            if selected != nil {
                self.showDetailPanel()
            } else {
                self.hideDetailPanel()
            }
        }

        store.onDockPositionChanged = { [weak self] position in
            guard let self, !self.store.isDraggingOrb else { return }
            let screen = self.activeDragScreen ?? self.orbPanel.screen ?? self.activeScreen()
            self.startSettleTransition(to: position, on: screen)
            if self.store.isDetailPresented {
                self.positionDetailPanel(animated: true)
            }
        }

        store.onForcePhysicalEdgeChanged = { [weak self] _ in
            guard let self else { return }
            let screen = self.orbPanel.screen ?? self.activeScreen()
            self.applyWindowLevels()
            self.applyOrbFrame(for: self.store.dockPosition, on: screen, animated: true)
            if self.store.isDetailPresented {
                self.positionDetailPanel(animated: true)
            }
            self.statusItem?.menu = self.buildContextMenu()
        }

        // Smoothly resize the open detail popover whenever switching agent tabs, display styles, settings, update view, project view, or fresh data.
        store.$selectedProvider
            .combineLatest(store.$states, store.$providerDisplayStyles, store.$isShowingAlertSettings)
            .combineLatest(store.$isShowingUpdatePanel, store.$updateState, store.$isAccessibilityTrusted)
            .combineLatest(store.$isShowingProjectUsage, store.$projectUsageReport)
            .debounce(for: .milliseconds(45), scheduler: RunLoop.main)
            .sink { [weak self] combined, _, _ in
                guard let self else { return }
                self.statusItem?.menu = self.buildContextMenu()
                guard combined.0.0 != nil, self.store.isDetailPresented, self.detailPanel.isVisible else { return }
                self.positionDetailPanel(animated: true)
            }
            .store(in: &cancellables)
    }

    private func setupObservers() {
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let screen = self.activeScreen()
                self.applyOrbFrame(for: self.store.dockPosition, on: screen, animated: false)
                self.updateScreenClipRect(for: self.orbPanel.frame, on: screen)
                if self.detailPanel.isVisible {
                    self.positionDetailPanel(animated: false)
                }
            }
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissDetailIfClickedOutside()
            }
        }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            self?.dismissDetailIfClickedOutside()
            return event
        }
    }

    // MARK: - Continuous Drag & Spin Kinematics (Always-Full 360° Circle!)

    private func handleDragBegan(at mousePoint: CGPoint) {
        orbSpringAnimator.cancel()
        stopKinematicLoop()
        if detailPanel.isVisible {
            store.closePanel()
        }

        // Preserve exact grab offset from current circle center so there is ZERO jump when dragging begins!
        let currentCenter = CGPoint(x: orbPanel.frame.midX, y: orbPanel.frame.midY)
        dragGrabOffset = CGVector(dx: currentCenter.x - mousePoint.x, dy: currentCenter.y - mousePoint.y)
        dragCurrentMousePoint = mousePoint
        activeDragScreen = screenContaining(point: mousePoint) ?? orbPanel.screen ?? activeScreen()

        store.isOrbSettling = false
        store.isDraggingOrb = true

        startDraggingKinematicLoop()
    }

    private func handleDragMoved(to mousePoint: CGPoint) {
        dragCurrentMousePoint = mousePoint
        if let screen = screenContaining(point: mousePoint) {
            activeDragScreen = screen
        }
        applyDraggedOrbPosition()
    }

    private func handleDragEnded(at mousePoint: CGPoint) {
        let screen = screenContaining(point: mousePoint) ?? activeDragScreen ?? activeScreen()
        activeDragScreen = screen
        let snapped = computeNearestDockPosition(for: mousePoint, on: screen)

        store.isDraggingOrb = false
        // Setting dockPosition invokes `onDockPositionChanged` -> `startSettleTransition` cleanly!
        if store.dockPosition == snapped {
            startSettleTransition(to: snapped, on: screen)
        } else {
            store.dockPosition = snapped
        }
    }

    private func applyDraggedOrbPosition() {
        let targetCenter = CGPoint(
            x: dragCurrentMousePoint.x + dragGrabOffset.dx,
            y: dragCurrentMousePoint.y + dragGrabOffset.dy
        )
        let origin = CGPoint(
            x: round(targetCenter.x - OrbGeometry.panelSide / 2),
            y: round(targetCenter.y - OrbGeometry.panelSide / 2)
        )
        orbPanel.setFrameOrigin(origin)
        let screen = activeDragScreen ?? activeScreen()
        updateScreenClipRect(for: orbPanel.frame, on: screen)
    }

    /// 120fps kinematic loop while dragging:
    /// - Smoothly fans the 4 sectors from 4×45° (morph=0) → 4×90° (morph=1)
    /// - Smoothly accelerates rotation velocity to 88°/sec
    /// - Gently centers the grabbed orb beneath the pointer (no abrupt snap!)
    private func startDraggingKinematicLoop() {
        stopKinematicLoop()
        let dt: Double = 1.0 / 120.0
        let targetOmega: Double = 88.0 // degrees/sec

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .microseconds(8333))
        timer.setEventHandler { [weak self] in
            guard let self, self.store.isDraggingOrb else { return }

            // Gently relax initial grab offset so the full circle glides smoothly onto cursor center
            self.dragGrabOffset.dx *= 0.88
            self.dragGrabOffset.dy *= 0.88
            if abs(self.dragGrabOffset.dx) < 0.25 { self.dragGrabOffset.dx = 0 }
            if abs(self.dragGrabOffset.dy) < 0.25 { self.dragGrabOffset.dy = 0 }
            self.applyDraggedOrbPosition()

            // Smoothly fan sectors open from 180° (0.0) → 360° (1.0) over ~0.42s
            if self.store.orbMorph < 1.0 {
                let next = min(1.0, self.store.orbMorph + (1.0 - self.store.orbMorph) * 0.11 + 0.008)
                self.store.orbMorph = next
            }

            // Smoothly ramp angular velocity from 0 → targetOmega
            self.angularVelocityDegPerSec += (targetOmega - self.angularVelocityDegPerSec) * 0.10
            self.store.orbMidAngleDeg += self.angularVelocityDegPerSec * dt
        }
        kinematicTimer = timer
        timer.resume()
    }

    /// Smoothly flies the 360° circle back onto the target screen edge while gracefully decelerating the spin
    /// and folding the 4×90° sectors back into the exact 4×45° inward-facing semicircle!
    private func startSettleTransition(to position: OrbDockPosition, on screen: NSScreen) {
        stopKinematicLoop()
        store.isOrbSettling = true

        // 1. Fly the panel back to the screen edge via 120fps damped spring, updating screen clip every frame.
        applyOrbFrame(for: position, on: screen, animated: true)

        // 2. Simultaneously fold morph (current → 0.0) and decelerate spin smoothly onto target edge angle.
        let targetBase = MonitorStore.dockedMidAngle(for: position.edge)
        let currentAngle = store.orbMidAngleDeg
        let currentMod = ((currentAngle.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
        var forwardDelta = targetBase - currentMod
        if forwardDelta < 0 { forwardDelta += 360.0 }

        // If actively spinning from a drag, ensure at least a graceful decelerating sweep;
        // if switching corners via button click from rest, take the shortest clean rotation!
        if angularVelocityDegPerSec > 12.0 {
            if forwardDelta < 75.0 { forwardDelta += 360.0 }
        } else if forwardDelta > 180.0 {
            forwardDelta -= 360.0
        }

        settleStartTime = Date().timeIntervalSinceReferenceDate
        settleDuration = store.orbMorph > 0.15 ? 0.58 : 0.36
        settleStartMorph = store.orbMorph
        settleStartAngle = currentAngle
        settleTargetAngle = currentAngle + forwardDelta
        angularVelocityDegPerSec = 0.0

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .microseconds(8333))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let elapsed = Date().timeIntervalSinceReferenceDate - self.settleStartTime
            let t = min(1.0, max(0.0, elapsed / self.settleDuration))

            // Smooth quintic/cubic ease-out so spin decelerates organically and sectors fold cleanly into the edge
            let easedAngle = 1.0 - pow(1.0 - t, 3.0)
            // Slightly smoother S-curve for sector folding so it folds progressively as the circle enters the border
            let easedMorph = t < 0.5
                ? 2.0 * t * t
                : 1.0 - pow(-2.0 * t + 2.0, 2.5) / 2.0

            self.store.orbMidAngleDeg = self.settleStartAngle + (self.settleTargetAngle - self.settleStartAngle) * easedAngle
            self.store.orbMorph = self.settleStartMorph * (1.0 - easedMorph)

            if t >= 1.0 {
                self.store.orbMorph = 0.0
                self.store.orbMidAngleDeg = MonitorStore.dockedMidAngle(for: self.store.dockPosition.edge)
                self.store.isOrbSettling = false
                self.activeDragScreen = nil
                self.stopKinematicLoop()
            }
        }
        kinematicTimer = timer
        timer.resume()
    }

    private func stopKinematicLoop() {
        kinematicTimer?.cancel()
        kinematicTimer = nil
    }

    // MARK: - Screen Clip & Nearest Edge Math

    /// Computes the exact local SwiftUI clipping rectangle inside the `228×228` orb panel corresponding to
    /// the active screen bounds, so any portion of the 360° circle outside the screen edge is cleanly clipped.
    private func updateScreenClipRect(for panelFrame: CGRect, on screen: NSScreen) {
        let clipBounds = store.forcePhysicalScreenEdge ? screen.frame : screen.visibleFrame
        let intersection = panelFrame.intersection(clipBounds)

        if intersection.isNull || intersection.isEmpty {
            store.orbClipRect = .zero
            return
        }

        // Convert AppKit bottom-left coordinates into SwiftUI top-left local coordinates.
        let localMinX = intersection.minX - panelFrame.minX
        let localMinY = panelFrame.maxY - intersection.maxY
        let localRect = CGRect(
            x: localMinX,
            y: localMinY,
            width: intersection.width,
            height: intersection.height
        )
        store.orbClipRect = localRect
    }

    private func computeNearestDockPosition(for point: CGPoint, on screen: NSScreen) -> OrbDockPosition {
        let frame = screen.frame
        let bounds = store.forcePhysicalScreenEdge ? frame : screen.visibleFrame

        let distLeft = abs(point.x - frame.minX)
        let distRight = abs(frame.maxX - point.x)
        let distTop = abs(bounds.maxY - point.y)
        let distBottom = abs(point.y - bounds.minY)

        let minDist = min(distLeft, distRight, distTop, distBottom)

        if minDist == distLeft || minDist == distRight {
            let edge: DockEdge = (minDist == distLeft) ? .left : .right
            let usableHeight = max(1, bounds.height - OrbGeometry.diameter - cornerInset * 2)
            let rawTopDist = (bounds.maxY - cornerInset - OrbGeometry.radius) - point.y
            let normalized = min(max(Double(rawTopDist / usableHeight), 0), 1)
            return OrbDockPosition(edge: edge, normalizedOffset: normalized)
        } else {
            let edge: DockEdge = (minDist == distTop) ? .top : .bottom
            let usableWidth = max(1, bounds.width - OrbGeometry.diameter - cornerInset * 2)
            let rawLeftDist = point.x - (bounds.minX + cornerInset + OrbGeometry.radius)
            let normalized = min(max(Double(rawLeftDist / usableWidth), 0), 1)
            return OrbDockPosition(edge: edge, normalizedOffset: normalized)
        }
    }

    // MARK: - Panel Frame Math

    private func applyWindowLevels() {
        if store.forcePhysicalScreenEdge {
            let aboveSystemBars = Int(CGWindowLevelForKey(.statusWindow)) + 1
            orbPanel.level = NSWindow.Level(rawValue: aboveSystemBars)
            detailPanel.level = NSWindow.Level(rawValue: aboveSystemBars + 1)
        } else {
            orbPanel.level = .floating
            detailPanel.level = .floating
        }
    }

    /// Computes the docked `228×228` panel frame so the 360° circle's CENTER lies flush on the docked screen edge!
    private func dockedOrbFrame(for position: OrbDockPosition, on screen: NSScreen) -> NSRect {
        let screenFrame = screen.frame
        let bounds = store.forcePhysicalScreenEdge ? screenFrame : screen.visibleFrame
        let halfPanel = OrbGeometry.panelSide / 2
        let center: CGPoint

        switch position.edge {
        case .left:
            let minCenterY = bounds.minY + cornerInset + OrbGeometry.radius
            let maxCenterY = max(minCenterY, bounds.maxY - cornerInset - OrbGeometry.radius)
            let cy = maxCenterY - CGFloat(position.normalizedOffset) * (maxCenterY - minCenterY)
            center = CGPoint(x: screenFrame.minX, y: round(cy))

        case .right:
            let minCenterY = bounds.minY + cornerInset + OrbGeometry.radius
            let maxCenterY = max(minCenterY, bounds.maxY - cornerInset - OrbGeometry.radius)
            let cy = maxCenterY - CGFloat(position.normalizedOffset) * (maxCenterY - minCenterY)
            center = CGPoint(x: screenFrame.maxX, y: round(cy))

        case .top:
            let minCenterX = bounds.minX + cornerInset + OrbGeometry.radius
            let maxCenterX = max(minCenterX, bounds.maxX - cornerInset - OrbGeometry.radius)
            let cx = minCenterX + CGFloat(position.normalizedOffset) * (maxCenterX - minCenterX)
            center = CGPoint(x: round(cx), y: bounds.maxY)

        case .bottom:
            let minCenterX = bounds.minX + cornerInset + OrbGeometry.radius
            let maxCenterX = max(minCenterX, bounds.maxX - cornerInset - OrbGeometry.radius)
            let cx = minCenterX + CGFloat(position.normalizedOffset) * (maxCenterX - minCenterX)
            center = CGPoint(x: round(cx), y: bounds.minY)
        }

        return NSRect(
            origin: CGPoint(x: round(center.x - halfPanel), y: round(center.y - halfPanel)),
            size: OrbGeometry.panelSize
        )
    }

    private func applyOrbFrame(for position: OrbDockPosition, on screen: NSScreen, animated: Bool) {
        let targetFrame = dockedOrbFrame(for: position, on: screen)
        if animated {
            orbSpringAnimator.animate(
                panel: orbPanel,
                to: targetFrame,
                stiffness: 230,
                damping: 24,
                onStep: { [weak self] current in
                    self?.updateScreenClipRect(for: current, on: screen)
                },
                onComplete: { [weak self] in
                    self?.updateScreenClipRect(for: targetFrame, on: screen)
                }
            )
        } else {
            orbSpringAnimator.cancel()
            orbPanel.setFrame(targetFrame, display: true)
            updateScreenClipRect(for: targetFrame, on: screen)
        }
    }

    private func showDetailPanel() {
        detailAnimationGeneration += 1
        let gen = detailAnimationGeneration
        detailSpringAnimator.cancel()

        if detailPanel.isVisible && store.isDetailPresented {
            positionDetailPanel(animated: true)
            detailPanel.makeKeyAndOrderFront(nil)
            return
        }

        store.isDetailPresented = false
        detailPanel.alphaValue = 1
        positionDetailPanel(animated: false)
        detailPanel.makeKeyAndOrderFront(nil)

        DispatchQueue.main.async { [weak self] in
            guard let self, self.detailAnimationGeneration == gen else { return }
            self.store.isDetailPresented = true
        }
    }

    private func hideDetailPanel() {
        detailAnimationGeneration += 1
        let gen = detailAnimationGeneration
        guard detailPanel.isVisible || store.isDetailPresented else {
            store.finishClosingPanel()
            return
        }

        store.isDetailPresented = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { [weak self] in
            guard let self, self.detailAnimationGeneration == gen else { return }
            self.detailPanel.orderOut(nil)
            self.store.finishClosingPanel()
        }
    }

    private func positionDetailPanel(animated: Bool) {
        let screen = orbPanel.screen ?? activeScreen()
        let dockedFrame = dockedOrbFrame(for: store.dockPosition, on: screen)
        let orbCenter = CGPoint(x: dockedFrame.midX, y: dockedFrame.midY)
        let visible = screen.visibleFrame

        let rawFittingHeight = detailPanel.contentView?.fittingSize.height ?? (640 + detailShadowInset * 2)
        let cardHeight = min(max(rawFittingHeight - detailShadowInset * 2, 360), 720)
        let panelSize = CGSize(
            width: detailCardWidth + detailShadowInset * 2,
            height: cardHeight + detailShadowInset * 2
        )

        var cardX: CGFloat
        var cardY: CGFloat

        switch store.dockPosition.edge {
        case .right:
            cardX = (orbCenter.x - OrbGeometry.radius) - detailCardWidth - popoverGap
            cardY = orbCenter.y - cardHeight / 2
        case .left:
            cardX = (orbCenter.x + OrbGeometry.radius) + popoverGap
            cardY = orbCenter.y - cardHeight / 2
        case .top:
            cardX = orbCenter.x - detailCardWidth / 2
            cardY = (orbCenter.y - OrbGeometry.radius) - cardHeight - popoverGap
        case .bottom:
            cardX = orbCenter.x - detailCardWidth / 2
            cardY = (orbCenter.y + OrbGeometry.radius) + popoverGap
        }

        let margin: CGFloat = 14
        cardX = min(max(cardX, visible.minX + margin), visible.maxX - detailCardWidth - margin)
        cardY = min(max(cardY, visible.minY + margin), visible.maxY - cardHeight - margin)

        let target = NSRect(
            origin: CGPoint(x: round(cardX - detailShadowInset), y: round(cardY - detailShadowInset)),
            size: panelSize
        )
        if animated {
            detailSpringAnimator.animate(panel: detailPanel, to: target, stiffness: 320, damping: 28)
        } else {
            detailSpringAnimator.cancel()
            detailPanel.setFrame(target, display: true)
        }
    }

    private func dismissDetailIfClickedOutside() {
        guard detailPanel.isVisible && store.isDetailPresented else { return }
        let pt = NSEvent.mouseLocation
        let orbCenter = CGPoint(x: orbPanel.frame.midX, y: orbPanel.frame.midY)
        let inOrb = hypot(pt.x - orbCenter.x, pt.y - orbCenter.y) <= OrbGeometry.radius + 6
        let visibleCardRect = detailPanel.frame.insetBy(dx: detailShadowInset - 2, dy: detailShadowInset - 2)
        let inDetail = visibleCardRect.contains(pt)
        if !inOrb && !inDetail {
            store.closePanel()
        }
    }

    private func activeScreen() -> NSScreen {
        NSScreen.main ?? NSScreen.screens.first!
    }

    private func screenContaining(point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    // MARK: - Context Menu & Status Item Menu

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let titleItem = NSMenuItem(title: "SuperMonitor · 额度监测", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "立即刷新全部额度", action: #selector(menuRefreshAll), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let projectItem = NSMenuItem(title: "项目 Token 消耗统计…", action: #selector(menuOpenProjectUsage), keyEquivalent: "p")
        projectItem.target = self
        menu.addItem(projectItem)

        let updateTitle: String = {
            if let release = store.hasVisibleAvailableUpdate {
                return "发现新版本 \(release.tagName) — 立即更新…"
            }
            return "检查更新… (v\(store.currentAppVersion))"
        }()
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(menuCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        if !store.isAccessibilityTrusted {
            let axItem = NSMenuItem(
                title: "申请辅助功能权限（Gemini 实时亮灯）…",
                action: #selector(menuRequestAccessibility),
                keyEquivalent: ""
            )
            axItem.target = self
            menu.addItem(axItem)
        }

        let demoBreathItem = NSMenuItem(title: "预览多 Agent 并发流光效果（8 秒）", action: #selector(menuDemoBreathingLights), keyEquivalent: "")
        demoBreathItem.target = self
        menu.addItem(demoBreathItem)

        let forceEdgeItem = NSMenuItem(
            title: "强制贴紧物理屏幕边缘（覆盖菜单栏/Dock）",
            action: #selector(menuToggleForcePhysicalEdge),
            keyEquivalent: ""
        )
        forceEdgeItem.target = self
        forceEdgeItem.state = store.forcePhysicalScreenEdge ? .on : .off
        menu.addItem(forceEdgeItem)

        let toggleItem = NSMenuItem(title: "显示 / 隐藏悬浮半圆", action: #selector(menuToggleVisibility), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 SuperMonitor", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func menuRefreshAll() {
        Task {
            await store.refreshAll(force: true)
        }
    }

    @objc private func menuOpenProjectUsage() {
        store.openProjectUsagePanel()
    }

    @objc private func menuCheckForUpdates() {
        store.openUpdatePanel(triggerCheck: true)
    }

    @objc private func menuRequestAccessibility() {
        store.requestAccessibilityPermission()
    }

    @objc private func menuDemoBreathingLights() {
        store.triggerBreathingLightDemo(durationSeconds: 8)
    }

    @objc private func menuToggleForcePhysicalEdge() {
        store.forcePhysicalScreenEdge.toggle()
    }

    @objc private func menuToggleVisibility() {
        toggleOrbVisibility()
    }

    @objc private func menuQuit() {
        store.stop()
        NSApp.terminate(nil)
    }
}
