import Foundation

/// Moves a line of lyrics that is wider than the island: the beginning stands still for a moment, then
/// the text runs to its end and waits there until the next line.
public struct LineScroll: Equatable, Sendable {
    /// Seconds after the line starts.
    public let begins: Double
    public let ends: Double

    /// - Parameters:
    ///   - characters: the length of the line.
    ///   - shown: seconds until the next line; nil for the last one.
    public init(characters: Int, shown: Double?) {
        // Before an instrumental part a line stays long after it has been sung: don't crawl along with it.
        let sung = max(3, Double(characters) * 0.14)
        let time = max(0.3, min(shown ?? sung, sung))
        begins = time * 0.15
        ends = time * 0.85
    }

    /// 0 = the beginning of the line is visible, 1 = its end.
    public func progress(at elapsed: Double) -> Double {
        min(1, max(0, (elapsed - begins) / (ends - begins)))
    }
}
