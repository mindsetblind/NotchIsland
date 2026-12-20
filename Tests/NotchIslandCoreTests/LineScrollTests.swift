import Testing
@testable import NotchIslandCore

@Suite("A long line of lyrics runs with the singing")
struct LineScrollTests {
    @Test func startsLateAndArrivesBeforeTheNextLine() {
        let s = LineScroll(characters: 50, shown: 4)
        #expect(s.progress(at: 0) == 0)
        #expect(s.progress(at: 0.5) == 0)
        #expect(abs(s.progress(at: 2) - 0.5) < 0.001)
        #expect(s.progress(at: 3.5) == 1)
        #expect(s.progress(at: 60) == 1)
    }

    @Test func doesNotCrawlThroughAnInstrumentalPart() {
        let s = LineScroll(characters: 50, shown: 40)
        #expect(s.ends < 8)
        #expect(LineScroll(characters: 50, shown: nil) == s)
    }

    @Test func survivesTwoLinesAtTheSameMoment() {
        let s = LineScroll(characters: 50, shown: 0)
        #expect(s.ends > s.begins)
    }

    @Test func spanFollowsTheShownLine() throws {
        let l = try #require(SyncedLyrics(lrc: "[00:10.00] one\n[00:12.00]\n[00:15.00] two\n[00:18.00]\n[00:40.00] three"))
        #expect(l.span(at: 5) == nil)
        #expect(l.span(at: 11)?.start == 10)
        #expect(l.span(at: 11)?.end == 12)
        // The short pause keeps the first line: it is still the same one, not a new start.
        #expect(l.span(at: 13)?.start == 10)
        #expect(l.span(at: 30) == nil)
        #expect(l.span(at: 41)?.start == 40)
        #expect(l.span(at: 41)?.end == nil)
    }
}
