import Foundation
import Testing
@testable import NotchIslandCore

struct SampleFitTests {
    let am = AudioAnalysis.Key(tonic: 9, isMinor: true)
    let c = AudioAnalysis.Key(tonic: 0, isMinor: false)

    @Test func aLoopIsStretchedToTheBeat() {
        #expect(SampleFit.plan(tempo: 140, key: nil, toTempo: 150, toKey: nil) == SampleFit(rate: 150.0 / 140, semitones: 0))
        // Half time stays half time.
        #expect(SampleFit.plan(tempo: 72, key: nil, toTempo: 140, toKey: nil).rate == 140.0 / 144)
        #expect(SampleFit.plan(tempo: 140, key: nil, toTempo: 140, toKey: nil).changesNothing)
    }

    @Test func aKeyIsReachedTheShortWay() {
        // Am → Cm: three up. Am → F#m: three down, not nine up.
        #expect(SampleFit.plan(tempo: nil, key: am, toTempo: 140, toKey: .init(tonic: 0, isMinor: true)).semitones == 3)
        #expect(SampleFit.plan(tempo: nil, key: am, toTempo: 140, toKey: .init(tonic: 6, isMinor: true)).semitones == -3)
        // The relative major has the same notes.
        #expect(SampleFit.plan(tempo: nil, key: am, toTempo: 140, toKey: c).semitones == 0)
    }

    @Test func aHitIsTunedToTheTonic() {
        // An 808 ringing at G1 (31) in a beat in A minor goes up two.
        #expect(SampleFit.plan(tempo: nil, key: nil, pitch: 31.2, toTempo: 140, toKey: am).semitones == 2)
    }

    @Test(arguments: [43.65, 55.0, 98.0, 220.0])
    func findsTheNoteOfARingingHit(hertz: Double) throws {
        let rate = 44100.0
        let samples = (0..<Int(rate * 0.8)).map { i -> Float in
            let t = Double(i) / rate
            // A click, then a decaying tone with a little second harmonic.
            let click = i < 200 ? Float.random(in: -1...1) : 0
            return click + Float(exp(-t * 3) * (0.8 * sin(2 * .pi * hertz * t) + 0.2 * sin(4 * .pi * hertz * t)))
        }
        let found = try #require(SampleFit.pitch(samples, rate: rate))
        #expect(abs(found - (69 + 12 * log2(hertz / 440))) < 0.2)
    }

    @Test func noiseHasNoNote() {
        let samples = (0..<44100).map { _ in Float.random(in: -0.5...0.5) }
        #expect(SampleFit.pitch(samples, rate: 44100) == nil)
    }

    @Test func theNameSaysWhereItWent() {
        #expect(SampleFit.name("Kick", toTempo: 150, toKey: am) == "Kick (150 BPM, Am)")
    }

    @Test func keysReadBackFromTheirNames() {
        #expect(AudioAnalysis.Key(name: "Am") == am)
        #expect(AudioAnalysis.Key(name: "Bb")?.tonic == 10)
        #expect(AudioAnalysis.Key(name: "F#m?") == .init(tonic: 6, isMinor: true))
        #expect(AudioAnalysis.Key(name: "H") == nil)
    }
}
