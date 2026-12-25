import Foundation

/// Which screen border the half-circle orb is flush against.
/// The outer half of the circle is clipped by this edge, so only the inner 180° semicircle is visible.
public enum DockEdge: String, CaseIterable, Codable, Sendable {
    case left
    case right
    case top
    case bottom
}

/// All 4 screen corners where the orb can dock cleanly (flush against an edge with full 180° semicircle visible).
public enum ScreenCornerDock: String, CaseIterable, Codable, Identifiable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        }
    }

    public var shortSymbol: String {
        switch self {
        case .topLeft: return "↖"
        case .topRight: return "↗"
        case .bottomLeft: return "↙"
        case .bottomRight: return "↘"
        }
    }

    /// Default edge orientation for each corner so the outer half is hidden off-screen
    /// and the visible 180° semicircle faces cleanly inward.
    public var defaultEdge: DockEdge {
        switch self {
        case .topLeft, .bottomLeft: return .left
        case .topRight, .bottomRight: return .right
        }
    }
}

/// Full docking position: which edge the circle is clipped against, plus a normalized position (0...1) along that edge.
public struct OrbDockPosition: Codable, Equatable, Sendable {
    public var edge: DockEdge
    /// Normalized position along the docked edge (0 = near top/left, 1 = near bottom/right).
    public var normalizedOffset: Double

    public init(edge: DockEdge, normalizedOffset: Double) {
        self.edge = edge
        self.normalizedOffset = min(max(normalizedOffset, 0), 1)
    }

    public static func corner(_ corner: ScreenCornerDock) -> OrbDockPosition {
        switch corner {
        case .topLeft:
            return OrbDockPosition(edge: .left, normalizedOffset: 0.08)
        case .topRight:
            return OrbDockPosition(edge: .right, normalizedOffset: 0.08)
        case .bottomLeft:
            return OrbDockPosition(edge: .left, normalizedOffset: 0.92)
        case .bottomRight:
            return OrbDockPosition(edge: .right, normalizedOffset: 0.92)
        }
    }

    public var nearestCorner: ScreenCornerDock {
        switch edge {
        case .left:
            return normalizedOffset < 0.5 ? .topLeft : .bottomLeft
        case .right:
            return normalizedOffset < 0.5 ? .topRight : .bottomRight
        case .top:
            return normalizedOffset < 0.5 ? .topLeft : .topRight
        case .bottom:
            return normalizedOffset < 0.5 ? .bottomLeft : .bottomRight
        }
    }
}
