import Foundation

/// The colours the island borrows from a cover: one readable accent and one deep shade for the glow.
public struct CoverPalette: Equatable, Sendable {
    public struct RGB: Equatable, Sendable {
        public var r: Double, g: Double, b: Double   // 0…1
        public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

        /// Perceived brightness, 0…1.
        public var luma: Double { 0.299 * r + 0.587 * g + 0.114 * b }

        func mixed(with other: RGB, _ t: Double) -> RGB {
            RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
        }
    }

    /// Progress bar, equalizer, liked heart.
    public var accent: RGB
    /// Text in the cover's colour (the lyrics line): the accent, much lighter.
    public var soft: RGB
    /// The two colours of the glow around the notch.
    public var glow: RGB
    public var deep: RGB

    public init(accent: RGB, soft: RGB, glow: RGB, deep: RGB) {
        self.accent = accent; self.soft = soft; self.glow = glow; self.deep = deep
    }

    /// Black-and-white covers (and no cover at all): silver glow, white accent.
    public static let silver = CoverPalette(accent: RGB(1, 1, 1), soft: RGB(0.89, 0.9, 0.92),
                                            glow: RGB(0.55, 0.58, 0.64), deep: RGB(0.24, 0.26, 0.3))

    /// Picks the dominant *colourful* hue. `pixels`: a small thumbnail is plenty (e.g. 24×24).
    public static func make(from pixels: [RGB]) -> CoverPalette {
        guard !pixels.isEmpty else { return silver }
        let bins = 12
        var weight = [Double](repeating: 0, count: bins)
        var sum = [RGB](repeating: RGB(0, 0, 0), count: bins)
        for p in pixels {
            let (h, s, v) = hsv(p)
            let w = s * s * v                 // vivid pixels decide; grey and black ones hardly count
            guard w > 0.02 else { continue }
            let i = min(bins - 1, Int(h * Double(bins)))
            weight[i] += w
            sum[i] = RGB(sum[i].r + p.r * w, sum[i].g + p.g * w, sum[i].b + p.b * w)
        }
        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }),
              weight.reduce(0, +) / Double(pixels.count) > 0.015 else { return silver }
        let w = weight[best]
        let main = RGB(sum[best].r / w, sum[best].g / w, sum[best].b / w)
        let accent = brightened(main)
        return CoverPalette(accent: accent, soft: accent.mixed(with: RGB(1, 1, 1), 0.55),
                            glow: accent, deep: accent.mixed(with: RGB(0, 0, 0), 0.55))
    }

    /// The accent is drawn on black: lift dark colours until they can be read, keeping the hue.
    private static func brightened(_ c: RGB) -> RGB {
        let top = max(c.r, c.g, c.b)
        guard top > 0 else { return silver.accent }
        let k = max(1, 0.85 / top)
        var out = RGB(min(1, c.r * k), min(1, c.g * k), min(1, c.b * k))
        // Pure blue/red stay dark to the eye even at full value.
        if out.luma < 0.45 { out = out.mixed(with: RGB(1, 1, 1), (0.45 - out.luma) / (1 - out.luma)) }
        return out
    }

    public static func hsv(_ p: RGB) -> (h: Double, s: Double, v: Double) {
        let hi = max(p.r, p.g, p.b), lo = min(p.r, p.g, p.b), d = hi - lo
        guard d > 0, hi > 0 else { return (0, 0, hi) }
        let h: Double
        if hi == p.r { h = ((p.g - p.b) / d).truncatingRemainder(dividingBy: 6) }
        else if hi == p.g { h = (p.b - p.r) / d + 2 }
        else { h = (p.r - p.g) / d + 4 }
        return ((h < 0 ? h + 6 : h) / 6, d / hi, hi)
    }
}
