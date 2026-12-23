import Foundation

/// Two running copies fight over the agents' socket, the hot keys and the notch itself. The one that
/// started later steps aside.
public enum SingleInstance {
    public struct Copy: Equatable, Sendable {
        public let pid: Int32
        public let launched: Date?
        public init(pid: Int32, launched: Date?) { self.pid = pid; self.launched = launched }
    }

    /// The copy that was here before me, if any. Started at the same moment: the lower pid counts as earlier,
    /// so exactly one of the two gives way.
    public static func earlier(than me: Copy, among running: [Copy]) -> Copy? {
        running.filter { $0.pid != me.pid }.filter { other in
            guard let mine = me.launched, let theirs = other.launched, mine != theirs else { return other.pid < me.pid }
            return theirs < mine
        }.min { $0.pid < $1.pid }
    }
}
