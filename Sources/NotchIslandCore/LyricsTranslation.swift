import Foundation
import NaturalLanguage

/// What to translate in a song, and which translation goes under the line being sung.
public enum LyricsTranslation {
    /// The app speaks Russian, so that is what songs are translated into.
    public static let target = "ru"

    /// The language most of the song is in; nil when there is nothing to translate (already Russian, or unclear).
    public static func source(of lyrics: SyncedLyrics) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(lyrics.lines.map(\.text).joined(separator: "\n"))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.5,
              best.key != .undetermined, best.key.rawValue != target else { return nil }
        return best.key.rawValue
    }

    /// Every line once: a chorus isn't translated again. Russian lines of a mixed song stay as they are.
    public static func lines(of lyrics: SyncedLyrics, from source: String) -> [String] {
        let cyrillicSource = ["uk", "bg", "kk"].contains(source)
        var seen = Set<String>()
        return lyrics.lines.map(\.text).filter { text in
            guard text.contains(where: \.isLetter), cyrillicSource || !isCyrillic(text) else { return false }
            return seen.insert(text).inserted
        }
    }

    /// nil when the translation says the same thing as the line ("Hey" stays one line).
    public static func shown(_ translation: String?, under line: String) -> String? {
        guard let text = translation?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, key(text) != key(line) else { return nil }
        return text
    }

    private static func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    private static func isCyrillic(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        return letters.filter { (0x400...0x52F).contains($0.value) }.count * 2 > letters.count
    }
}
