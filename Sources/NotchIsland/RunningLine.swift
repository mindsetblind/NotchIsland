import AppKit
import NotchIslandCore
import SwiftUI

/// A line of lyrics wider than the collapsed island. It runs once, in time with the singing.
/// Core Animation moves it, so the app itself doesn't wake up for every frame.
struct RunningLine: NSViewRepresentable {
    let text: String
    let color: Color
    let pace: LinePace
    var size: CGFloat = 12.5

    /// Free space on both sides; the text fades out inside it while it runs.
    static let margin: CGFloat = 16
    static func width(of text: String, size: CGFloat = 12.5) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width.rounded(.up)
    }

    func makeNSView(context: Context) -> RunningLineView { RunningLineView() }

    func updateNSView(_ view: RunningLineView, context: Context) {
        view.show(text, size: size, color: NSColor(color), pace: pace)
    }
}

final class RunningLineView: NSView {
    private let words = CALayer()
    private let edges = CAGradientLayer()
    private var text = ""
    private var color = NSColor.white
    private var size: CGFloat = 12.5
    private var pace: LinePace?
    private var laidOut = CGSize.zero

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        words.anchorPoint = .zero
        words.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        layer?.addSublayer(words)
        edges.startPoint = CGPoint(x: 0, y: 0.5)
        edges.endPoint = CGPoint(x: 1, y: 0.5)
        edges.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        edges.actions = ["position": NSNull(), "bounds": NSNull(), "locations": NSNull()]
        layer?.mask = edges
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Clicks belong to the island.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, size: CGFloat, color: NSColor, pace: LinePace) {
        if text != self.text || color != self.color || size != self.size {
            self.size = size
            self.text = text
            self.color = color
            draw()
        } else if pace == self.pace { return }
        self.pace = pace
        setAccessibilityValue(text)
        run()
    }

    override func layout() {
        super.layout()
        if bounds.size != laidOut { run() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        run()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        draw()
    }

    /// Drawn once as a picture: a text layer makes the letters thinner than the rest of the island.
    private func draw() {
        let scale = window?.backingScaleFactor ?? 2
        let font = NSFont.systemFont(ofSize: self.size)
        let height = ceil(font.ascender - font.descender + font.leading)
        let size = CGSize(width: RunningLine.width(of: text, size: self.size) + 2, height: height)
        words.bounds = CGRect(origin: .zero, size: size)
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (text as NSString).draw(at: .zero, withAttributes: [.font: font, .foregroundColor: color])
        NSGraphicsContext.restoreGraphicsState()
        words.contentsScale = scale
        words.contents = ctx.makeImage()
    }

    private func run() {
        guard let pace, window != nil, bounds.width > 0 else { return }
        laidOut = bounds.size
        let margin = RunningLine.margin
        let width = RunningLine.width(of: text, size: size)
        edges.frame = bounds
        let fade = NSNumber(value: Double((margin - 4) / bounds.width))
        edges.locations = [0, fade, NSNumber(value: 1 - fade.doubleValue), 1]

        let y = ((bounds.height - words.bounds.height) / 2).rounded()
        let from = margin, to = min(margin, bounds.width - margin - width)
        let scroll = LineScroll(characters: text.count, shown: pace.end.map { $0 - pace.start })
        let elapsed = pace.elapsed(at: Date())
        words.removeAnimation(forKey: "run")

        guard pace.moving else {
            words.position = CGPoint(x: from + (to - from) * scroll.progress(at: elapsed), y: y)
            return
        }
        words.position = CGPoint(x: to, y: y)
        guard elapsed < scroll.ends else { return }
        let move: CAPropertyAnimation
        if IslandModel.reduceMotion {
            // Without movement: the beginning of the line, then its end.
            let jump = CAKeyframeAnimation(keyPath: "position.x")
            jump.values = [from, to]
            jump.keyTimes = [0, 0.5, 1]
            jump.calculationMode = .discrete
            move = jump
        } else {
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = from
            slide.toValue = to
            slide.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            move = slide
        }
        move.duration = scroll.ends - scroll.begins
        move.beginTime = words.convertTime(CACurrentMediaTime(), from: nil) + scroll.begins - elapsed
        move.fillMode = .backwards
        words.add(move, forKey: "run")
    }
}
