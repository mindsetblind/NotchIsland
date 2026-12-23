import CoreGraphics
import Foundation

/// The line of a song hangs below the menu bar, over tabs and window buttons. It folds away while the
/// pointer is there and comes back a moment after it has left.
public struct LineYield: Equatable, Sendable {
    /// Long enough not to blink while the pointer goes from one tab to another.
    public static let returnAfter = 0.6
    /// The pointer is on its way: fold a little before it arrives.
    public static let approach: CGFloat = 12

    public private(set) var hidden = false
    private var leftAt: Date?

    public init() {}

    /// Returns the seconds until the line may come back, when somebody has to look again.
    public mutating func update(near: Bool, now: Date) -> Double? {
        if near {
            hidden = true
            leftAt = nil
            return nil
        }
        guard hidden else { return nil }
        let left = leftAt ?? now
        leftAt = left
        let wait = Self.returnAfter - now.timeIntervalSince(left)
        guard wait <= 0.001 else { return wait }
        hidden = false
        leftAt = nil
        return nil
    }

    /// Where the line is (or would be), in screen coordinates: right below the menu-bar strip.
    public static func zone(island: CGSize, strip: CGFloat, line: CGFloat, on s: ScreenInfo, shift: CGFloat = 0) -> CGRect {
        CGRect(x: s.frame.midX + shift - island.width / 2, y: s.frame.maxY - strip - line, width: island.width, height: line)
    }

    /// The strip itself is not "near": there the pointer is after the island.
    public static func isNear(_ p: CGPoint, zone: CGRect) -> Bool {
        p.x >= zone.minX - approach && p.x <= zone.maxX + approach && p.y >= zone.minY - approach && p.y < zone.maxY
    }

    public struct Window: Equatable, Sendable {
        public let owner: Int32
        public let layer: Int
        public let alpha: Double
        public let frame: CGRect
        public init(owner: Int32, layer: Int, alpha: Double, frame: CGRect) {
            self.owner = owner; self.layer = layer; self.alpha = alpha; self.frame = frame
        }
    }

    /// Is somebody's ordinary window under the line? The desktop, the menu bar and panels aren't ordinary (layer ≠ 0).
    public static func isCovered(_ zone: CGRect, by windows: [Window], me: Int32) -> Bool {
        let core = zone.insetBy(dx: 2, dy: 2)   // Touching edges is not covering.
        return windows.contains { $0.owner != me && $0.layer == 0 && $0.alpha > 0.05 && $0.frame.intersects(core) }
    }
}
