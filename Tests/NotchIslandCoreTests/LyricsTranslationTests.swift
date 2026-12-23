import Testing
@testable import NotchIslandCore

@Suite("Translating a song's words")
struct LyricsTranslationTests {
    private func song(_ lines: [String]) throws -> SyncedLyrics {
        try #require(SyncedLyrics(lrc: lines.enumerated().map { "[00:\($0 + 10).00] \($1)" }.joined(separator: "\n")))
    }

    @Test func findsTheLanguageOfTheSong() throws {
        #expect(LyricsTranslation.source(of: try song(["The rain keeps falling on the window", "I should have called you back"])) == "en")
        #expect(LyricsTranslation.source(of: try song(["La lluvia cae sobre la ventana", "Yo debería haberte llamado"])) == "es")
    }

    @Test func aRussianSongIsNotTranslated() throws {
        #expect(LyricsTranslation.source(of: try song(["Дождь стучит в моё окно", "Я так и не перезвонил тебе", "Baby, прости"])) == nil)
    }

    @Test func wordlessSongsAreNotTranslated() throws {
        #expect(LyricsTranslation.source(of: try song(["♪", "..."])) == nil)
    }

    @Test func aRepeatedLineIsTranslatedOnce() throws {
        let s = try song(["Hold on", "♪", "Stay here", "", "Hold on"])
        #expect(LyricsTranslation.lines(of: s, from: "en") == ["Hold on", "Stay here"])
    }

    @Test func russianLinesOfAMixedSongStay() throws {
        let s = try song(["Hold on to me", "Держись за меня"])
        #expect(LyricsTranslation.lines(of: s, from: "en") == ["Hold on to me"])
        #expect(LyricsTranslation.lines(of: try song(["Тримай мене"]), from: "uk") == ["Тримай мене"])
    }

    @Test func aTranslationThatRepeatsTheLineIsHidden() {
        #expect(LyricsTranslation.shown("la la la!", under: "La, la, la") == nil)
        #expect(LyricsTranslation.shown("  ", under: "Hey") == nil)
        #expect(LyricsTranslation.shown(nil, under: "Hey") == nil)
        #expect(LyricsTranslation.shown(" Держись ", under: "Hold on") == "Держись")
    }
}
