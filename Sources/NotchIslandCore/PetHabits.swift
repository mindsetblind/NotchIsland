import Foundation

/// The pointer goes back and forth over the pet: it is being stroked.
public struct StrokeDetector: Sendable {
    private var last: Double?
    /// Where the pointer turned last, and which way it goes since.
    private var turn = 0.0
    private var direction = 0.0
    private var turns: [Date] = []

    static let travel = 5.0
    static let window = 1.4

    public init() {}

    /// True while the last moves look like stroking: three turns within a moment.
    public mutating func move(x: Double, at now: Date) -> Bool {
        defer { last = x }
        guard let last else { turn = x; return false }
        let step = x - last
        if step != 0 {
            let way: Double = step > 0 ? 1 : -1
            if way != direction {
                if direction != 0, abs(last - turn) >= Self.travel { turns.append(now) }
                direction = way
                turn = last
            }
        }
        turns.removeAll { now.timeIntervalSince($0) > Self.window }
        return turns.count >= 3
    }

    public mutating func leave() { self = StrokeDetector() }
}

/// How long the Mac has been used without a break, so the pet knows when to yawn.
public struct LongWork: Sendable {
    public static let breakLength: TimeInterval = 5 * 60
    public static let tiring: TimeInterval = 90 * 60
    public static let again: TimeInterval = 20 * 60

    private var since: Date?
    private var checked: Date?
    private var yawned: Date?

    public init() {}

    /// `idle`: seconds since the last key or mouse event. True when it is time to yawn.
    public mutating func check(idle: TimeInterval, at now: Date) -> Bool {
        // Nobody asked for a while: the screen was off, which is a break too.
        let gap = checked.map { now.timeIntervalSince($0) } ?? 0
        checked = now
        guard idle < Self.breakLength else { since = nil; yawned = nil; return false }
        if since == nil || gap >= Self.breakLength { since = now; yawned = nil }
        guard let since, now.timeIntervalSince(since) >= Self.tiring,
              yawned.map({ now.timeIntervalSince($0) >= Self.again }) ?? true else { return false }
        yawned = now
        return true
    }
}
