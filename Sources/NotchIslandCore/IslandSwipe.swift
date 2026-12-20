/// A two-finger swipe over the collapsed island: sideways changes the track once, up and down turns the
/// volume. The first points decide which; a gesture never does both.
public struct IslandSwipe: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case next, previous
        /// Percent to add to the volume.
        case volume(Int)
    }

    private enum Axis { case undecided, sideways, vertical }
    private var axis = Axis.undecided
    private var dx = 0.0, dy = 0.0
    private var done = false
    private var spent = 0

    static let decide = 8.0
    static let trackDistance = 40.0
    static let pointsPerPercent = 3.0

    public init() {}

    /// `dx`, `dy`: how far the fingers moved since the last call; right and up are positive.
    public mutating func move(dx: Double, dy: Double) -> Action? {
        self.dx += dx
        self.dy += dy
        if axis == .undecided {
            guard max(abs(self.dx), abs(self.dy)) >= Self.decide else { return nil }
            if abs(self.dx) > 1.5 * abs(self.dy) {
                axis = .sideways
            } else if abs(self.dy) > 1.5 * abs(self.dx) {
                axis = .vertical
                self.dy = 0   // the volume starts from here, without a jump
            }
            return nil
        }
        switch axis {
        case .sideways:
            guard !done, abs(self.dx) >= Self.trackDistance else { return nil }
            done = true
            return self.dx < 0 ? .next : .previous
        case .vertical:
            let total = Int((self.dy / Self.pointsPerPercent).rounded(.towardZero))
            let step = total - spent
            guard step != 0 else { return nil }
            spent = total
            return .volume(step)
        case .undecided: return nil
        }
    }
}
