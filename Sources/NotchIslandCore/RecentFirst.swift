/// A list where what was added last comes first.
public enum RecentFirst {
    /// `new` in its own order, then the rest; nothing twice.
    public static func adding<T: Hashable>(_ new: [T], to old: [T]) -> [T] {
        var seen = Set<T>()
        return (new + old).filter { seen.insert($0).inserted }
    }
}
