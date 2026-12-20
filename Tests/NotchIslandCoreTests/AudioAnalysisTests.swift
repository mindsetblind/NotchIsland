import Foundation
import Testing
@testable import NotchIslandCore

@Suite struct AudioAnalysisTests {
    static let rate = 11025.0

    /// A bar of a plain beat: kick, snare on two and four, hats between.
    static func drums(bpm: Double, seconds: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int(seconds * rate))
        var state: UInt32 = 1
        func noise() -> Float { state = state &* 1664525 &+ 1013904223; return Float(state) / Float(UInt32.max) * 2 - 1 }
        let eighth = 30 / bpm, bar = "KhShKKSh"
        for (i, hit) in (0..<Int(seconds / eighth)).map({ ($0, bar[bar.index(bar.startIndex, offsetBy: $0 % 8)]) }) {
            let start = Int(Double(i) * eighth * rate)
            for n in 0..<1200 where start + n < out.count {
                let t = Double(n) / rate
                switch hit {
                case "K": out[start + n] += Float(sin(2 * .pi * 60 * t) * exp(-t * 30))
                case "S": out[start + n] += 0.6 * noise() * Float(exp(-t * 25))
                default: out[start + n] += 0.15 * noise() * Float(exp(-t * 90))
                }
            }
        }
        return out
    }

    static func chords(_ chords: [[Int]], seconds: Double = 2) -> [Float] {
        chords.flatMap { chord in
            (0..<Int(seconds * rate)).map { n in
                let t = Double(n) / rate
                return chord.reduce(Float(0)) { sum, note in
                    let hz = 440 * pow(2, Double(note - 69) / 12)
                    return sum + Float(sin(2 * .pi * hz * t) + 0.4 * sin(4 * .pi * hz * t) + 0.2 * sin(6 * .pi * hz * t)) * 0.1
                }
            }
        }
    }

    @Test(arguments: [84.0, 100, 128, 140]) func tempoOfASong(bpm: Double) throws {
        let found = try #require(AudioAnalysis.tempo(Self.drums(bpm: bpm, seconds: 40), rate: Self.rate, loop: false))
        #expect(abs(found - bpm) < 0.3, "found \(found)")
    }

    /// Drum and bass counts fast, hip-hop slow, and both sound the same: half is fine too.
    @Test func veryFastMayComeOutHalved() throws {
        let found = try #require(AudioAnalysis.tempo(Self.drums(bpm: 174, seconds: 40), rate: Self.rate, loop: false))
        #expect(abs(found - 174) < 0.3 || abs(found - 87) < 0.3, "found \(found)")
    }

    @Test(arguments: [90.0, 120, 128, 140]) func tempoOfALoop(bpm: Double) throws {
        let found = try #require(AudioAnalysis.tempo(Self.drums(bpm: bpm, seconds: 16 * 60 / bpm), rate: Self.rate, loop: true))
        #expect(abs(found - bpm) < 0.3, "found \(found)")
    }

    @Test func aHeldNoteHasNoTempo() {
        #expect(AudioAnalysis.tempo(Self.chords([[60, 64, 67]], seconds: 10), rate: Self.rate, loop: false) == nil)
    }

    @Test(arguments: 0..<12) func keys(shift: Int) {
        // I–V–vi–IV and i–VI–VII–i.
        let major = [[60, 64, 67], [67, 71, 74], [57, 60, 64], [65, 69, 72]].map { $0.map { $0 + shift } }
        #expect(AudioAnalysis.key(Self.chords(major + [major[0]]), rate: Self.rate) == .init(tonic: shift, isMinor: false))
        let minor = [[57, 60, 64], [53, 57, 60], [55, 59, 62], [57, 60, 64], [52, 56, 59], [57, 60, 64]].map { $0.map { $0 + shift } }
        #expect(AudioAnalysis.key(Self.chords(minor), rate: Self.rate) == .init(tonic: (9 + shift) % 12, isMinor: true))
    }

    @Test func drumsHaveNoKey() {
        var noise = [Float](repeating: 0, count: 60000), state: UInt32 = 7
        for i in noise.indices { state = state &* 1664525 &+ 1013904223; noise[i] = Float(state) / Float(UInt32.max) - 0.5 }
        #expect(AudioAnalysis.key(noise, rate: Self.rate) == nil)
    }

    @Test func waveformIsNormalised() {
        let bars = AudioAnalysis.waveform([Float](repeating: 0.1, count: 500) + [Float](repeating: -0.2, count: 500), count: 10)
        #expect(bars.count == 10)
        #expect(abs(bars[0] - 0.5) < 0.001 && bars[9] == 1)
        #expect(AudioAnalysis.waveform([], count: 10).isEmpty)
        #expect(AudioAnalysis.waveform([0.5, 0.5], count: 4).count == 4)
    }
}

@Suite struct AudioHintsTests {
    @Test func names() {
        let vocals = AudioHints(name: "Vocals - Mirror - 89bpm - Amaj")
        #expect(vocals.tempo == 89 && vocals.key == .init(tonic: 9, isMinor: false))
        let reese = AudioHints(name: "26_Dramatic_Drill_Reese_02_140BPM_F#_3345570")
        #expect(reese.tempo == 140 && reese.key?.name == "F#")
        #expect(AudioHints(name: "Pad Bb minor BPM 120").key?.name == "A#m")
        #expect(AudioHints(name: "Pad Bb minor BPM 120").tempo == 120)
        #expect(AudioHints(name: "A Day In The Life") == AudioHints())
        #expect(AudioHints(name: "FAI_174_DrumLoop_09").maybe == [174])
    }

    @Test func theWayBeatsAreShared() {
        func line(_ name: String) -> String { let h = AudioHints(name: name); return "\(h.tempo ?? 0) \(h.key?.name ?? "-")" }
        #expect(line("142 D#min sky @someone") == "142.0 D#m")
        #expect(line("147 rain c maj") == "147.0 C")
        #expect(line("145 some type C maj @someone") == "145.0 C")
        #expect(line("starter 139 c# phrygian @someone") == "0.0 C#m")
        #expect(AudioHints(name: "_139 sky").maybe == [139])
        #expect(line("808 am I ok") == "0.0 -")
        #expect(line("Snare - a b c") == "0.0 -")
    }

    @Test func aNumberInTheNameMustFitTheSound() {
        let hints = AudioHints(name: "FAI_174_DrumLoop_09")
        #expect(hints.settle(tempo: 87.2) == 174)
        #expect(hints.settle(tempo: 120) == 120)
        #expect(hints.settle(tempo: nil) == nil)
    }

    @Test func beatsInsideAWAV() {
        func u32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
        func wav(flags: UInt32) -> Data {
            Data(Array("RIFF".utf8) + u32(0) + Array("WAVE".utf8) + Array("junk".utf8) + u32(3) + [1, 2, 3, 0]
                + Array("acid".utf8) + u32(24) + u32(flags) + u32(60) + u32(0) + u32(8) + u32(0x40004) + u32(0x42700000))
        }
        #expect(AudioHints.beats(inWAV: wav(flags: 0)) == 8)
        #expect(AudioHints.beats(inWAV: wav(flags: 1)) == nil)
        #expect(AudioHints.beats(inWAV: Data("RIFFxxxxWAVE".utf8)) == nil)
        #expect(AudioHints.beats(inWAV: wav(flags: 0).prefix(40)) == nil)
    }
}
