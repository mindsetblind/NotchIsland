import Foundation

/// The room in the colours of the playing cover: which colours, and which lamp gets which.
public enum CoverLight {
    /// Lamp colour: hue 0…359, saturation 0…100.
    public struct Hue: Codable, Equatable, Sendable {
        public var h: Int, s: Int
        public init(h: Int, s: Int) { self.h = h; self.s = s }
    }

    /// What a lamp was before the music, and the colour it was given.
    public struct Painted: Codable, Equatable, Sendable {
        public let was: LampColor?, hue: Hue
        public init(was: LampColor?, hue: Hue) { self.was = was; self.hue = hue }
    }

    /// Up to `count` vivid colours of a cover, the strongest first. A colour that covers little of it
    /// still counts if it stands out, but a grey or black-and-white cover gives none: the lamps stay as
    /// they are. Faded colours are made richer, or a lamp would just look white.
    public static func hues(from pixels: [CoverPalette.RGB], count: Int = 3) -> [Hue] {
        let bins = 24
        var weight = [Double](repeating: 0, count: bins)
        var hueSum = [(x: Double, y: Double, s: Double)](repeating: (0, 0, 0), count: bins)
        for p in pixels {
            let (h, s, v) = CoverPalette.hsv(p)
            let w = s * s * v
            guard w > 0.02 else { continue }
            let i = min(bins - 1, Int(h * Double(bins)))
            weight[i] += w
            hueSum[i].x += cos(h * 2 * .pi) * w
            hueSum[i].y += sin(h * 2 * .pi) * w
            hueSum[i].s += s * w
        }
        guard !pixels.isEmpty, weight.reduce(0, +) / Double(pixels.count) > 0.015 else { return [] }
        // Neighbouring bins are one colour: keep the stronger and skip the bins next to it.
        var found: [Hue] = [], taken = Set<Int>()
        let top = weight.max() ?? 0
        for i in weight.indices.sorted(by: { weight[$0] > weight[$1] }) where found.count < count {
            guard weight[i] > top * 0.12, !taken.contains(i) else { continue }
            taken.formUnion([(i + bins - 1) % bins, i, (i + 1) % bins])
            let angle = atan2(hueSum[i].y, hueSum[i].x) / (2 * .pi)
            let h = Int(((angle < 0 ? angle + 1 : angle) * 360).rounded()) % 360
            let s = hueSum[i].s / weight[i]
            found.append(Hue(h: h, s: Int(min(100, max(65, s * 120)).rounded())))
        }
        return found
    }

    /// Commands for the lamps that are on and take colours: the colours go round them in a fixed order,
    /// so one cover always lights the room the same way. Lamps already that colour are left alone.
    public static func paint(_ lamps: [HomeLamp], with hues: [Hue]) -> [(lampID: String, action: LampAction)] {
        guard !hues.isEmpty else { return [] }
        let lit = lamps.filter { $0.isOn == true && $0.colorModel != nil }.sorted { $0.id < $1.id }
        return lit.enumerated().compactMap { i, lamp in
            let hue = hues[i % hues.count]
            if case let .hsv(h, s, _)? = lamp.color, Int(h.rounded()) == hue.h, Int(s.rounded()) == hue.s { return nil }
            // The lamp's own brightness: the colour changes, how bright the room is doesn't.
            return (lamp.id, .hsv(h: hue.h, s: hue.s, v: lamp.brightness ?? 100))
        }
    }

    /// Back to how a lamp was before the music, unless someone changed it since (then it stays theirs).
    public static func restore(_ lamp: HomeLamp, was: LampColor, painted: Hue) -> LampAction? {
        guard case let .hsv(h, s, _)? = lamp.color, abs(Int(h.rounded()) - painted.h) <= 3, abs(Int(s.rounded()) - painted.s) <= 3 else { return nil }
        switch was {
        case let .hsv(h, s, v): return .hsv(h: Int(h.rounded()), s: Int(s.rounded()), v: Int(v.rounded()))
        case let .temperature(k): return .temperature(k)
        case .rgb:
            let (r, g, b) = was.rgbComponents
            let (h, s, v) = CoverPalette.hsv(CoverPalette.RGB(r, g, b))
            return .hsv(h: Int((h * 360).rounded()) % 360, s: Int((s * 100).rounded()), v: Int((v * 100).rounded()))
        }
    }
}
