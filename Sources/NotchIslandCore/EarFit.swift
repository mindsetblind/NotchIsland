import CoreGraphics

/// How wide the collapsed island is on each side of the notch, given where the active app's menus end.
/// It never disappears: the left side first shrinks, then its content moves to the right side.
public struct EarFit: Equatable, Sendable {
    public var left: CGFloat
    public var right: CGFloat
    /// The left content sits on the right too, before the right content.
    public var leftMoved = false

    public init(left: CGFloat, right: CGFloat, leftMoved: Bool = false) {
        self.left = left
        self.right = right
        self.leftMoved = leftMoved
    }

    /// - Parameters:
    ///   - ear: the normal width of each side.
    ///   - minLeft: the least the left content needs.
    ///   - menuRoom: points between the last menu title and the notch (.infinity = no menus there).
    public init(ear: CGFloat, minLeft: CGFloat, menuRoom: CGFloat) {
        if menuRoom >= ear {
            self.init(left: ear, right: ear)
        } else if menuRoom >= minLeft {
            self.init(left: menuRoom.rounded(.down), right: ear)
        } else {
            self.init(left: 0, right: ear + minLeft, leftMoved: true)
        }
    }

    /// From the notch centre to the island's centre.
    public var shift: CGFloat { (right - left) / 2 }
}
