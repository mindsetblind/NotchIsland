import AppKit
import QuartzCore
import SwiftUI

/// How the eyes look: while an agent works they turn into its mark.
enum EyeLook: Equatable {
    case eyes
    case claude   // square pixels in Claude's own colour
    case codex    // a white terminal prompt: >_

    init(_ agent: CodingAgent) { self = agent == .claude ? .claude : .codex }

    var color: Color {
        switch self {
        case .eyes: return IslandColor.cyan
        case .claude: return Color(hex: "#D97757")
        case .codex: return .white
        }
    }

    static func looks(mood: PetMood, workers: [CodingAgent]) -> [EyeLook] {
        mood == .working && !workers.isEmpty ? workers.map(EyeLook.init) : [.eyes]
    }
}

/// The simplest pet: two glowing eyes. Core Animation runs the loops.
struct EyesView: View {
    let mood: PetMood
    var gaze: CGFloat?
    var workers: [CodingAgent] = []

    var body: some View {
        let looks = EyeLook.looks(mood: mood, workers: workers)
        if Snapshots.active {
            Canvas { ctx, size in
                let shape = EyesShape(mood: mood, look: looks[0], height: size.height)
                for part in shape.parts(in: size) + shape.extras(in: size) {
                    let color = part.color ?? looks[0].color
                    // The shape's y points up, the canvas's down.
                    let path = Path(part.path).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: part.frame.minX, ty: size.height - part.frame.minY))
                    if part.lineWidth > 0 {
                        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: part.lineWidth, lineCap: .round, lineJoin: .round))
                    } else {
                        ctx.fill(path, with: .color(color))
                    }
                }
            }
        } else {
            EyesLayerView(mood: mood, looks: looks, gaze: gaze ?? 0)
        }
    }
}

/// The two marks of the face; y points up.
private struct EyesShape {
    struct Part {
        var frame: CGRect
        var path: CGPath        // in the frame's own coordinates
        var lineWidth: CGFloat  // 0: filled
        var color: Color? = nil // nil: the look's own
    }

    private var size: CGSize
    private var gap: CGFloat
    private var dy: CGFloat = 0
    private let look: EyeLook
    private let height: CGFloat
    private let isArc: Bool
    private let mood: PetMood
    static let pink = Color(hex: "#FF7A9E")

    init(mood: PetMood, look: EyeLook, height h: CGFloat) {
        self.look = look
        height = h
        self.mood = mood
        isArc = mood == .happy || mood == .munching || mood == .presenting || mood == .petted
        size = CGSize(width: h * 0.32, height: h * 0.6)
        gap = h * 0.28
        if look == .claude {
            size = CGSize(width: h * 0.32, height: h * 0.44)
            gap = h * 0.26
            return
        }
        switch mood {
        case .attention, .gaping, .scared, .listening: size = CGSize(width: h * 0.38, height: h * 0.76); gap = h * 0.24
        case .working, .thinking: size.height = h * 0.44
        case .sleeping: size.height = h * 0.14
        case .sad, .failed: size.height = h * 0.3; dy = -h * 0.1
        case .happy, .munching, .presenting: size = CGSize(width: h * 0.44, height: h * 0.28)
        case .petted: size = CGSize(width: h * 0.44, height: h * 0.2); dy = h * 0.08
        case .loving: size = CGSize(width: h * 0.56, height: h * 0.52); gap = h * 0.14
        case .waking: size = CGSize(width: h * 0.36, height: h * 0.12); dy = h * 0.2
        case .hushed: size.height = h * 0.46; dy = h * 0.18
        default: break
        }
    }

    /// Blushing cheeks, a yawning mouth.
    func extras(in box: CGSize) -> [Part] {
        guard look == .eyes else { return [] }
        let h = height, mid = CGPoint(x: box.width / 2, y: box.height / 2)
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ height: CGFloat, _ color: Color?) -> Part {
            Part(frame: CGRect(x: x - w / 2, y: y - height / 2, width: w, height: height),
                 path: CGPath(ellipseIn: CGRect(x: 0, y: 0, width: w, height: height), transform: nil), lineWidth: 0, color: color)
        }
        switch mood {
        case .petted: return [-1, 1].map { oval(mid.x + $0 * h * 0.52, mid.y - h * 0.2, h * 0.26, h * 0.15, Self.pink) }
        case .waking: return [oval(mid.x, mid.y - h * 0.18, h * 0.28, h * 0.36, nil)]
        case .hushed:
            // Lips sealed: a small x.
            let side = h * 0.2, p = CGMutablePath()
            p.addLines(between: [.zero, CGPoint(x: side, y: side)])
            p.addLines(between: [CGPoint(x: 0, y: side), CGPoint(x: side, y: 0)])
            return [Part(frame: CGRect(x: mid.x - side / 2, y: mid.y - h * 0.38, width: side, height: side), path: p, lineWidth: h * 0.09)]
        default: return []
        }
    }

    private static func heart(_ s: CGSize) -> CGPath {
        let p = CGMutablePath(), w = s.width, h = s.height
        p.move(to: CGPoint(x: w / 2, y: 0))
        p.addCurve(to: CGPoint(x: 0, y: h * 0.68), control1: CGPoint(x: w * 0.3, y: h * 0.18), control2: CGPoint(x: 0, y: h * 0.4))
        p.addCurve(to: CGPoint(x: w / 2, y: h * 0.78), control1: CGPoint(x: 0, y: h * 1.08), control2: CGPoint(x: w * 0.4, y: h * 1.1))
        p.addCurve(to: CGPoint(x: w, y: h * 0.68), control1: CGPoint(x: w * 0.6, y: h * 1.1), control2: CGPoint(x: w, y: h * 1.08))
        p.addCurve(to: CGPoint(x: w / 2, y: 0), control1: CGPoint(x: w, y: h * 0.4), control2: CGPoint(x: w * 0.7, y: h * 0.18))
        p.closeSubpath()
        return p
    }

    func parts(in box: CGSize) -> [Part] {
        let h = height, mid = CGPoint(x: box.width / 2, y: box.height / 2)
        if look == .codex {
            let chevron = CGSize(width: h * 0.28, height: h * 0.5), cursor = h * 0.36, between = h * 0.22
            let x = mid.x - (chevron.width + between + cursor) / 2
            let p = CGMutablePath()
            p.addLines(between: [CGPoint(x: 0, y: chevron.height), CGPoint(x: chevron.width, y: chevron.height / 2), .zero])
            let line = CGMutablePath()
            line.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: cursor, y: 0)])
            let bottom = mid.y - chevron.height / 2
            return [Part(frame: CGRect(origin: CGPoint(x: x, y: bottom), size: chevron), path: p, lineWidth: h * 0.13),
                    Part(frame: CGRect(x: x + chevron.width + between, y: bottom, width: cursor, height: 0), path: line, lineWidth: h * 0.13)]
        }
        let path: CGPath
        if mood == .loving, look == .eyes {
            path = Self.heart(size)
        } else if isArc {
            let p = CGMutablePath()
            p.move(to: .zero)
            p.addQuadCurve(to: CGPoint(x: size.width, y: 0), control: CGPoint(x: size.width / 2, y: size.height * 2))
            path = p
        } else if look == .claude {
            path = CGPath(rect: CGRect(origin: .zero, size: size), transform: nil)
        } else {
            let r = min(size.width, size.height) / 2
            path = CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: r, cornerHeight: r, transform: nil)
        }
        return [-1, 1].map { side in
            let center = CGPoint(x: mid.x + side * (gap + size.width) / 2, y: mid.y + dy)
            return Part(frame: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                        path: path, lineWidth: isArc ? h * 0.12 : 0, color: mood == .loving && look == .eyes ? Self.pink : nil)
        }
    }
}

private struct EyesLayerView: NSViewRepresentable {
    let mood: PetMood
    let looks: [EyeLook]
    let gaze: CGFloat
    func makeNSView(context: Context) -> EyesNSView { EyesNSView() }
    func updateNSView(_ view: EyesNSView, context: Context) { view.update(mood: mood, looks: looks, gaze: gaze) }
}

final class EyesNSView: NSView {
    private let face = CALayer()
    private let eyes = [CAShapeLayer(), CAShapeLayer()]
    private let extras = [CAShapeLayer(), CAShapeLayer()]
    private var mood: PetMood?
    private var looks: [EyeLook] = [.eyes]
    private var look = EyeLook.eyes
    /// Two agents at once: the pet shows them in turn.
    private var turns: Timer?
    private var gaze: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(face)
        for e in eyes {
            e.lineCap = .round
            e.lineJoin = .round
            e.shadowOpacity = 0.9
            e.shadowOffset = .zero
            face.addSublayer(e)
        }
        for e in extras {
            e.opacity = 0
            face.addSublayer(e)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(mood: PetMood, looks: [EyeLook], gaze: CGFloat) {
        if gaze != self.gaze { self.gaze = gaze; lookAside() }
        guard mood != self.mood || looks != self.looks else { return }
        let first = self.mood == nil
        self.mood = mood
        self.looks = looks
        if !looks.contains(look) {
            turn(to: looks[0], animated: !first)
        } else {
            place(animated: !first)
            animate()
        }
        schedule()
    }

    /// Changes the marks behind a blink.
    private func turn(to new: EyeLook, animated: Bool) {
        look = new
        guard animated, window != nil, !IslandModel.reduceMotion else {
            place(animated: false)
            return animate()
        }
        let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
        blink.values = [1, 0.08, 1]
        blink.duration = 0.28
        face.add(blink, forKey: "turn")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.place(animated: false)
            self?.animate()
        }
    }

    private func schedule() {
        turns?.invalidate()
        turns = nil
        guard looks.count > 1, window != nil else { return }
        turns = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.looks.count > 1 else { return }
                let i = self.looks.firstIndex(of: self.look) ?? 0
                self.turn(to: self.looks[(i + 1) % self.looks.count], animated: true)
            }
        }
        turns?.tolerance = 0.3
    }

    override func layout() {
        super.layout()
        place(animated: false)
        animate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { animate() }
        schedule()
    }

    private func lookAside() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        face.transform = CATransform3DMakeTranslation(gaze * bounds.height * 0.16, 0, 0)
        CATransaction.commit()
    }

    private func place(animated: Bool) {
        guard let mood, bounds.height > 0 else { return }
        let shape = EyesShape(mood: mood, look: look, height: bounds.height)
        let parts = shape.parts(in: bounds.size), more = shape.extras(in: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        // Not `frame`: it is undefined while the gaze shifts the face.
        face.bounds = bounds
        face.position = CGPoint(x: bounds.midX, y: bounds.midY)
        for (i, e) in extras.enumerated() {
            guard i < more.count else { e.opacity = 0; continue }
            let part = more[i]
            e.bounds = CGRect(origin: .zero, size: part.frame.size)
            e.position = CGPoint(x: part.frame.midX, y: part.frame.midY)
            e.path = part.path
            let color = NSColor(part.color ?? look.color).cgColor
            e.lineWidth = part.lineWidth
            e.lineCap = .round
            e.fillColor = part.lineWidth > 0 ? nil : color
            e.strokeColor = part.lineWidth > 0 ? color : nil
            e.opacity = part.color == nil ? 0.9 : 0.75
        }
        for (e, part) in zip(eyes, parts) {
            let color = NSColor(part.color ?? look.color).cgColor
            e.bounds = CGRect(origin: .zero, size: part.frame.size)
            e.position = CGPoint(x: part.frame.midX, y: part.frame.midY)
            e.path = part.path
            e.lineWidth = part.lineWidth
            e.fillColor = part.lineWidth > 0 ? nil : color
            e.strokeColor = part.lineWidth > 0 ? color : nil
            e.shadowColor = color
            e.shadowRadius = bounds.height * 0.16
            // Only the cyan eyes glow brightly: a glow would blur the pixels and the prompt.
            e.shadowOpacity = look == .eyes ? 0.9 : 0.45
            e.opacity = mood == .sleeping ? 0.7 : 1
        }
        CATransaction.commit()
    }

    private func animate() {
        face.removeAnimation(forKey: "mood")
        (eyes + extras).forEach { $0.removeAnimation(forKey: "mood") }
        guard let mood, window != nil, !IslandModel.reduceMotion else { return }
        let h = bounds.height
        switch look {
        case .eyes: break
        case .claude:
            // Pixels do not glide, they step.
            return face.add(steps("position.x", [bounds.midX - h * 0.12, bounds.midX + h * 0.12], 1.8), forKey: "mood")
        case .codex:
            return eyes[1].add(steps("opacity", [1, 0.15], 1), forKey: "mood")
        }
        switch mood {
        case .dancing, .raving:
            let hard = mood == .raving
            if hard { face.add(loop("position.y", bounds.midY - h * 0.08, bounds.midY + h * 0.18, 0.24), forKey: "mood") }
            for (i, e) in eyes.enumerated() {
                let a = hard ? loop("transform.scale.y", 0.4, 1.35, 0.24) : loop("transform.scale.y", 0.55, 1.2, 0.5)
                a.timeOffset = i == 0 ? 0 : 0.35
                e.add(a, forKey: "mood")
            }
        case .working, .thinking: face.add(loop("position.x", bounds.midX - h * 0.18, bounds.midX + h * 0.18, 1.2), forKey: "mood")
        case .happy, .munching, .presenting: face.add(loop("position.y", bounds.midY - h * 0.04, bounds.midY + h * 0.1, 0.3), forKey: "mood")
        case .scared: face.add(loop("position.x", bounds.midX - h * 0.03, bounds.midX + h * 0.03, 0.06), forKey: "mood")
        case .petted: face.add(loop("transform.rotation.z", -0.09, 0.09, 0.45), forKey: "mood")
        case .loving: eyes.forEach { $0.add(loop("transform.scale", 0.88, 1.12, 0.4), forKey: "mood") }
        case .waking:
            // One long yawn.
            let a = CAKeyframeAnimation(keyPath: "transform.scale")
            a.values = [0.2, 1, 1.12, 1, 0.2]
            a.keyTimes = [0, 0.3, 0.5, 0.75, 1]
            a.duration = 2.6
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            extras[0].add(a, forKey: "mood")
        case .sleeping: break
        default:
            let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
            a.values = [1, 1, 0.12, 1]
            a.keyTimes = [0, 0.94, 0.97, 1]
            a.duration = mood == .attention ? 2.6 : 4
            a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            eyes.forEach { $0.add(a, forKey: "mood") }
        }
    }

    private func steps(_ key: String, _ values: [CGFloat], _ duration: Double) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.calculationMode = .discrete
        a.duration = duration
        a.repeatCount = .infinity
        return a
    }

    private func loop(_ key: String, _ from: CGFloat, _ to: CGFloat, _ duration: Double) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        return a
    }
}
