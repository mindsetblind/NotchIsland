import Foundation
import Testing
@testable import NotchIslandCore

@Suite struct MelodyTests {
    static let rate = 22050.0

    /// A voice: harmonics, vibrato, a slide into each note and a softer consonant before it.
    static func sing(_ notes: [(pitch: Double, seconds: Double)], detune: Double = 0, dip: Double = 0.25, breath: Float = 0.01) -> [Float] {
        var out: [Float] = [Float](repeating: 0, count: Int(0.2 * rate)), phase = 0.0, last = notes[0].pitch, state: UInt32 = 3
        for note in notes {
            for n in 0..<Int(note.seconds * rate) {
                let t = Double(n) / rate, slide = min(1, t / 0.04)
                let vibrato = t > 0.2 ? 0.25 * sin(2 * .pi * 5.5 * t) : 0
                let p = last + (note.pitch - last) * slide + vibrato + detune
                phase += 440 * pow(2, (p - 69) / 12) / rate
                let level = (t < 0.05 ? dip + (1 - dip) * t / 0.05 : 1) * min(1, (note.seconds - t) / 0.02)
                state = state &* 1664525 &+ 1013904223
                let voice = (1...6).reduce(0.0) { $0 + sin(2 * .pi * phase * Double($1)) / Double($1) }
                out.append(Float(0.2 * level * voice) + breath * (Float(state) / Float(UInt32.max) - 0.5))
            }
            last = note.pitch
        }
        return out + [Float](repeating: 0, count: Int(0.3 * rate))
    }

    @Test func aTuneComesOutAsItWasSung() {
        let tune: [(Double, Double)] = [(57, 0.4), (60, 0.4), (64, 0.6), (62, 0.3), (60, 0.3), (57, 0.8)]
        let notes = Melody.notes(in: Self.sing(tune.map { (pitch: $0.0, seconds: $0.1) }), rate: Self.rate)
        #expect(notes.map(\.pitch) == [57, 60, 64, 62, 60, 57])
        for (note, start) in zip(notes, [0.2, 0.6, 1.0, 1.6, 1.9, 2.2]) { #expect(abs(note.start - start) < 0.06, "\(note.start) \(start)") }
    }

    @Test(arguments: [-0.45, -0.3, 0.2, 0.4]) func outOfTuneVoiceKeepsItsIntervals(detune: Double) {
        let notes = Melody.notes(in: Self.sing([(55, 0.5), (59, 0.5), (62, 0.5)], detune: detune), rate: Self.rate)
        #expect(zip(notes.dropFirst(), notes).map { $0.pitch - $1.pitch } == [4, 3])
    }

    @Test func repeatedSyllablesAreSeparateNotes() {
        let notes = Melody.notes(in: Self.sing([(60, 0.3), (60, 0.3), (60, 0.3), (67, 0.4)]), rate: Self.rate)
        #expect(notes.map(\.pitch) == [60, 60, 60, 67])
    }

    @Test(arguments: [41.0, 88]) func lowVoiceAndWhistle(pitch: Double) {
        #expect(Melody.notes(in: Self.sing([(pitch, 0.6)]), rate: Self.rate).map(\.pitch) == [Int(pitch)])
    }

    @Test func silenceAndNoiseAreNoNotes() {
        #expect(Melody.notes(in: [Float](repeating: 0, count: 44100), rate: Self.rate).isEmpty)
        #expect(Melody.notes(in: [], rate: Self.rate).isEmpty)
        var noise = [Float](repeating: 0, count: 44100), state: UInt32 = 7
        for i in noise.indices { state = state &* 1664525 &+ 1013904223; noise[i] = Float(state) / Float(UInt32.max) - 0.5 }
        #expect(Melody.notes(in: noise, rate: Self.rate).isEmpty)
    }

    @Test func gridAndOverlaps() {
        let notes = [MelodyNote(start: 1.07, length: 0.9, pitch: 60), .init(start: 1.96, length: 0.1, pitch: 62), .init(start: 2.6, length: 1, pitch: 64)]
        let free = Melody.onGrid(notes, fromFirst: false)
        #expect(free.map(\.start) == [1, 2, 2.5] && free.map(\.length) == [1, 0.25, 1])
        #expect(Melody.onGrid(notes, fromFirst: true).map(\.start) == [0, 1, 1.5])
        // Everyone is late by the same 0.13 of a beat, which alone would jump to the next step.
        let late = Melody.onGrid([0.12, 0.64, 1.13, 1.61, 2.14].map { .init(start: $0, length: 0.4, pitch: 60) }, fromFirst: false)
        #expect(late.map(\.start) == [0, 0.5, 1, 1.5, 2])
        let close = Melody.onGrid([.init(start: 0, length: 0.1, pitch: 60), .init(start: 0.1, length: 0.8, pitch: 62)], fromFirst: false)
        #expect(close.map(\.pitch) == [62])
    }

    @Test func strayNotesMoveIntoTheKey() {
        let aMinor = AudioAnalysis.Key(tonic: 9, isMinor: true)
        let notes = [MelodyNote(start: 0, length: 1, pitch: 57), .init(start: 1, length: 1, pitch: 61, exact: 60.6), .init(start: 2, length: 1, pitch: 61, exact: 61.4)]
        #expect(Melody.inKey(notes, aMinor).map(\.pitch) == [57, 60, 62])
        #expect(Melody.key(of: [57, 60, 64, 62, 60, 59, 57, 57].enumerated().map { .init(start: Double($0), length: 1, pitch: $1) }) == aMinor)
        #expect(Melody.key(of: [.init(start: 0, length: 1, pitch: 57)]) == nil)
    }

    @Test func midiSurvivesWritingAndReading() throws {
        let file = MIDINotes(tempo: 142, notes: [.init(start: 0, length: 0.5, pitch: 60, velocity: 90), .init(start: 0.5, length: 0.5, pitch: 60, velocity: 100),
                                                 .init(start: 40, length: 2.25, pitch: 67, velocity: 64)])
        let back = try #require(MIDINotes(data: file.data))
        #expect(back.notes == file.notes)
        #expect(abs(back.tempo - 142) < 0.01)
    }

    @Test func readsRunningStatusAndRefusesJunk() throws {
        let track: [UInt8] = [0, 0x90, 60, 80, 0x60, 60, 0, 0, 64, 80, 0x60, 64, 0, 0, 0xFF, 0x2F, 0]
        let head: [UInt8] = Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 0, 0x60] + Array("MTrk".utf8) + [0, 0, 0, UInt8(track.count)]
        let file = try #require(MIDINotes(data: Data(head + track)))
        #expect(file.notes.map(\.pitch) == [60, 64] && file.notes.map(\.start) == [0, 1] && file.tempo == 120)
        #expect(MIDINotes(data: Data("not a midi file".utf8)) == nil)
        for n in 0..<(head.count + track.count) { _ = MIDINotes(data: Data((head + track).prefix(n))) }
    }

    @Test func aTuneSungInAChosenKeyLandsOnItsScale() {
        let aMinor = AudioAnalysis.Key(tonic: 9, isMinor: true)
        // A C D E sung: the D# slip and the G# (not in A natural minor) move to the nearest step.
        let sung = [(57.1, 57), (60.2, 60), (62.8, 63), (64.0, 64), (68.4, 68)].enumerated().map { i, p in
            MelodyNote(start: Double(i), length: 1, pitch: p.1, exact: p.0)
        }
        let fitted = Melody.fitted(sung, to: aMinor)
        #expect(fitted.map(\.pitch) == [57, 60, 62, 64, 69])
        #expect(fitted.map(\.start) == sung.map(\.start))
    }

    @Test func aVoiceFlatAsAWholeIsLiftedBeforeFitting() {
        // C major scale sung 45 cents flat: rounding alone would turn E into D# and so on.
        let cMajor = AudioAnalysis.Key(tonic: 0, isMinor: false)
        let sung = [60, 62, 64, 65, 67, 69, 71, 72].enumerated().map { i, p in
            MelodyNote(start: Double(i), length: 1, pitch: p, exact: Double(p) - 0.45)
        }
        #expect(Melody.fitted(sung, to: cMajor).map(\.pitch) == [60, 62, 64, 65, 67, 69, 71, 72])
    }

    @Test func aTuneAlreadyInKeyStaysAsSung() {
        let gMajor = AudioAnalysis.Key(tonic: 7, isMinor: false)
        let sung = [67, 71, 74, 66, 67].enumerated().map { i, p in MelodyNote(start: Double(i), length: 0.5, pitch: p, exact: Double(p) + 0.1) }
        #expect(Melody.fitted(sung, to: gMajor).map(\.pitch) == [67, 71, 74, 66, 67])
    }
}
