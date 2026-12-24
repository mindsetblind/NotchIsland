import Foundation
import Testing
@testable import NotchIslandCore

struct CoverLightTests {
    typealias RGB = CoverPalette.RGB

    @Test func aCoverGivesItsColoursStrongestFirst() {
        // Mostly deep blue, some magenta, a few orange pixels, black around.
        var pixels: [RGB] = []
        pixels += Array(repeating: RGB(0.1, 0.2, 0.9), count: 250)
        pixels += Array(repeating: RGB(0.9, 0.1, 0.7), count: 120)
        pixels += Array(repeating: RGB(1, 0.55, 0.1), count: 60)
        pixels += Array(repeating: RGB(0, 0, 0), count: 146)
        let hues = CoverLight.hues(from: pixels)
        #expect(hues.count == 3)
        #expect(abs(hues[0].h - 228) <= 4)
        #expect(abs(hues[1].h - 315) <= 4)
        #expect(abs(hues[2].h - 32) <= 4)
    }

    @Test func greyCoversLeaveTheLightAlone() {
        let pixels = (0..<576).map { (i: Int) -> RGB in
            let grey = Double(i % 10) / 10
            return RGB(grey, grey, grey)
        }
        #expect(CoverLight.hues(from: pixels).isEmpty)
    }

    @Test func fadedColoursAreMadeRicher() {
        let pixels = Array(repeating: RGB(0.75, 0.55, 0.55), count: 576)
        let hue = CoverLight.hues(from: pixels).first
        #expect(hue?.s ?? 0 >= 65)
    }

    @Test func onlyLitColourLampsAreTouchedAndColoursGoRound() {
        let lamps = [
            HomeLamp(id: "c", name: "C", isOn: true, colorModel: "hsv"),
            HomeLamp(id: "a", name: "A", isOn: true, colorModel: "hsv"),
            HomeLamp(id: "off", name: "Off", isOn: false, colorModel: "hsv"),
            HomeLamp(id: "white", name: "White", isOn: true),
            HomeLamp(id: "b", name: "B", isOn: true, color: .hsv(h: 10, s: 80, v: 100), colorModel: "hsv"),
        ]
        let hues = [CoverLight.Hue(h: 220, s: 90), CoverLight.Hue(h: 10, s: 80)]
        let commands = CoverLight.paint(lamps, with: hues)
        // a gets the first colour, b already has the second, c wraps round to the first.
        #expect(commands.map(\.lampID) == ["a", "c"])
        #expect(commands.map(\.action) == [.hsv(h: 220, s: 90, v: 100), .hsv(h: 220, s: 90, v: 100)])
    }

    @Test func aLampGoesBackUnlessSomeoneChangedIt() {
        let painted = CoverLight.Hue(h: 220, s: 90)
        let stillOurs = HomeLamp(id: "a", name: "A", isOn: true, color: .hsv(h: 220, s: 90, v: 100), colorModel: "hsv")
        #expect(CoverLight.restore(stillOurs, was: .temperature(2700), painted: painted) == .temperature(2700))
        let changed = HomeLamp(id: "a", name: "A", isOn: true, color: .hsv(h: 120, s: 50, v: 100), colorModel: "hsv")
        #expect(CoverLight.restore(changed, was: .temperature(2700), painted: painted) == nil)
    }

    @Test func whatALampWasSurvivesARestart() throws {
        let saved: [String: CoverLight.Painted] = [
            "a": .init(was: .temperature(2700), hue: .init(h: 220, s: 90)),
            "b": .init(was: .hsv(h: 10, s: 80, v: 60), hue: .init(h: 5, s: 70)),
            "c": .init(was: nil, hue: .init(h: 1, s: 65)),
        ]
        #expect(try JSONDecoder().decode([String: CoverLight.Painted].self, from: JSONEncoder().encode(saved)) == saved)
    }
}
