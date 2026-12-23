import Foundation

/// Decides whether an alert lights the edge of the notch. An alert that was interrupted comes back
/// from the queue, and one on screen may be updated: neither is news, so neither lights it again.
public struct RayGate {
    /// The same alert counts as news again after this long.
    public var quiet: TimeInterval
    private var last: [ActivityID: Date] = [:]

    public init(quiet: TimeInterval = 10) { self.quiet = quiet }

    public mutating func fires(_ id: ActivityID, at now: Date) -> Bool {
        last = last.filter { now.timeIntervalSince($0.value) < quiet }
        let isNews = last[id] == nil
        // Counted from the latest showing, so an alert that keeps updating stays one alert.
        last[id] = now
        return isNews
    }
}
