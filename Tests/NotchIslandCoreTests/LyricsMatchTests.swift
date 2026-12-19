import Foundation
import Testing
@testable import NotchIslandCore

struct LyricsMatchTests {
    @Test func dropsWhatIsNotTheTitle() {
        #expect(LyricsMatch.cleanTitle("Song - Remastered 2011") == "Song")
        #expect(LyricsMatch.cleanTitle("Song - 2011 Remaster") == "Song")
        #expect(LyricsMatch.cleanTitle("Song (feat. Somebody) [Explicit]") == "Song")
        #expect(LyricsMatch.cleanTitle("Song - Live") == "Song - Live")
        #expect(LyricsMatch.cleanTitle("Dancing With Myself (Remix)") == "Dancing With Myself (Remix)")
        #expect(LyricsMatch.cleanTitle("Без - названия") == "Без - названия")
    }

    @Test func picksTheSameRecordingFromAnotherAlbum() throws {
        func item(_ name: String, _ length: Double, _ lrc: String?) -> [String: Any] {
            ["trackName": name, "duration": length, "syncedLyrics": lrc as Any? ?? NSNull()]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            item("Song", 200, nil), item("Song (Live)", 201, "[00:01.00] live"), item("Song", 240, "[00:01.00] long"),
            item("Song", 203, "[00:01.00] near"), item("Song (Remastered 2011)", 201, "[00:01.00] right"),
        ])
        #expect(LyricsMatch.pick(from: data, title: "Song - 2011 Remaster", duration: 200.6)?.line(at: 2) == "right")
        #expect(LyricsMatch.pick(from: data, title: "Song", duration: 300) == nil)
        #expect(LyricsMatch.pick(from: data, title: "Other", duration: 200) == nil)
        #expect(LyricsMatch.pick(from: Data("{}".utf8), title: "Song", duration: 200) == nil)
    }

    @Test func shortPausesKeepTheLine() throws {
        let lyrics = try #require(SyncedLyrics(lrc: "[00:10.00] one\n[00:12.00]\n[00:15.00] two\n[00:18.00]\n[00:40.00] three"))
        #expect(lyrics.line(at: 13) == "one")
        #expect(lyrics.line(at: 16) == "two")
        #expect(lyrics.line(at: 20) == nil)
        #expect(lyrics.line(at: 5) == nil)
    }
}
