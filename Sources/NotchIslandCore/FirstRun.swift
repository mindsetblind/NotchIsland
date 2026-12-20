/// Whether to greet the user with the introduction.
public enum FirstRun {
    /// - Parameters:
    ///   - seen: the saved mark; nil = this version never ran here.
    ///   - hasSettings: something else is already saved, so an earlier version was in use.
    public static func shouldGreet(seen: Bool?, hasSettings: Bool) -> Bool {
        seen.map { !$0 } ?? !hasSettings
    }
}
