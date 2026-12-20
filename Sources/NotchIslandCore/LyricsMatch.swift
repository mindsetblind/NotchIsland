import Foundation

/// Finding a song's words when the exact title + album + length isn't in the lyrics library:
/// the same recording is often listed there under another album or without "Remastered 2011".
public enum LyricsMatch {
    /// "Song - Remastered 2011 (feat. X)" → "Song". "Live", "Remix" and the like stay: those are other recordings.
    public static func cleanTitle(_ title: String) -> String {
        let extra = #"(?:\d{4}\s+)?(?:digital(?:ly)?\s+)?(?:remaster|feat\b|ft\b|featuring|with\s|bonus track|explicit|mono\b|stereo\b|single version|album version|original version|deluxe|from\s)"#
        var out = title
        for pattern in [#"\s*[\(\[]\s*"# + extra + #"[^\)\]]*[\)\]]"#, #"\s+[-–—]\s+"# + extra + ".*$", #"\s+(?:feat|ft)\.\s.*$"#] {
            out = out.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? title : out
    }

    /// Spotify lists artists as "A, B", Apple Music as "A & B": the library may have either, or only A.
    public static func firstArtist(_ artist: String) -> String {
        let cut = artist.range(of: #",\s|\s&\s|\s\(?(?:feat|ft)\.?\s"#, options: [.regularExpression, .caseInsensitive])
        let first = cut.map { String(artist[..<$0.lowerBound]) } ?? artist
        return first.isEmpty ? artist : first
    }

    /// How much longer than `duration` the real track may be: with crossfade on (up to 12 s) Spotify leaves
    /// the tail out of the length it reports. The start is untouched, so the words still line up.
    public static let spotifyCutTail = 12.0

    /// Could a recording of `length` be the one the player calls `duration` long?
    public static func fits(_ length: Double, duration: Double, cutTail: Double = 0) -> Bool {
        length >= duration - 3 && length <= duration + 3 + cutTail
    }

    /// The synced words from a search answer (a JSON array) that fit this recording: same title, and the closest
    /// length, at most 3 s off (plus `cutTail`) — otherwise the lines would run ahead of the voice.
    public static func pick(from data: Data, title: String, duration: Double, cutTail: Double = 0) -> SyncedLyrics? {
        guard let found = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        let wanted = key(title)
        return found.compactMap { item -> (off: Double, lrc: String)? in
            guard let lrc = item["syncedLyrics"] as? String, let length = (item["duration"] as? NSNumber)?.doubleValue,
                  let name = item["trackName"] as? String, key(name) == wanted,
                  fits(length, duration: duration, cutTail: cutTail) else { return nil }
            return (abs(length - duration), lrc)
        }
        .sorted { $0.off < $1.off }
        .lazy.compactMap { SyncedLyrics(lrc: $0.lrc) }.first
    }

    private static func key(_ title: String) -> String {
        cleanTitle(title).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}
