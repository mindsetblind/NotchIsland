import AppKit
import QuartzCore
import SwiftUI

/// The simplest pet: two glowing eyes. Core Animation runs the loops.
struct EyesView: View {
    let mood: PetMood
    var gaze: CGFloat?

    var body: some View {
        if Snapshots.active {
            GeometryReader { geo in
                let s = EyesShape(mood: mood, height: geo.size.height)
                HStack(spacing: s.gap) {
                    ForEach(0..<2, id: \.self) { _ in
                        Capsule().fill(IslandColor.cyan).frame(width: s.size.width, height: s.size.height)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        } else {
            EyesLayerView(mood: mood, gaze: gaze ?? 0)
        }
    }
}

private struct EyesShape {
    var size: CGSize
    var gap: CGFloat
    var dy: CGFloat = 0

    init(mood: PetMood, height h: CGFloat) {
        size = CGSize(width: h * 0.32, height: h * 0.6)
        gap = h * 0.28
        switch mood {
        case .attention, .gaping, .scared, .listening: size = CGSize(width: h * 0.38, height: h * 0.76); gap = h * 0.24
        case .working, .thinking: size.height = h * 0.44
        case .sleeping: size.height = h * 0.14
        case .sad, .failed: size.height = h * 0.3; dy = -h * 0.1
        case .happy, .munching, .presenting: size = CGSize(width: h * 0.44, height: h * 0.28)
        default: break
        }
    }
}

private struct EyesLayerView: NSViewRepresentable {
    let mood: PetMood
    let gaze: CGFloat
    func makeNSView(context: Context) -> EyesNSView { EyesNSView() }
    func updateNSView(_ view: EyesNSView, context: Context) { view.update(mood: mood, gaze: gaze) }
}

final class EyesNSView: NSView {
    private let face = CALayer()
    private let eyes = [CAShapeLayer(), CAShapeLayer()]
    private var mood: PetMood?
    private var gaze: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(face)
        let cyan = NSColor(IslandColor.cyan).cgColor
        for e in eyes {
            e.fillColor = cyan
            e.lineCap = .round
            e.lineJoin = .round
            e.shadowColor = cyan
            e.shadowOpacity = 0.9
            e.shadowOffset = .zero
            face.addSublayer(e)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(mood: PetMood, gaze: CGFloat) {
        if gaze != self.gaze { self.gaze = gaze; look() }
        guard mood != self.mood else { return }
        let first = self.mood == nil
        self.mood = mood
        place(animated: !first)
        animate()
    }

    override func layout() {
        super.layout()
        place(animated: false)
        animate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { animate() }
    }

    private var isArc: Bool { mood == .happy || mood == .munching || mood == .presenting }

    private func look() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        face.transform = CATransform3DMakeTranslation(gaze * bounds.height * 0.16, 0, 0)
        CATransaction.commit()
    }

    private func place(animated: Bool) {
        guard let mood, bounds.height > 0 else { return }
        let s = EyesShape(mood: mood, height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        face.frame = bounds
        for (i, e) in eyes.enumerated() {
            let side: CGFloat = i == 0 ? -1 : 1
            e.bounds = CGRect(origin: .zero, size: s.size)
            e.position = CGPoint(x: bounds.midX + side * (s.gap + s.size.width) / 2, y: bounds.midY + s.dy)
            e.shadowRadius = bounds.height * 0.16
            e.opacity = mood == .sleeping ? 0.7 : 1
            let cyan = NSColor(IslandColor.cyan).cgColor
            if isArc {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 0, y: 0))
                p.addQuadCurve(to: CGPoint(x: s.size.width, y: 0), control: CGPoint(x: s.size.width / 2, y: s.size.height * 2))
                e.path = p
                e.fillColor = nil
                e.strokeColor = cyan
                e.lineWidth = bounds.height * 0.12
            } else {
                let r = min(s.size.width, s.size.height) / 2
                e.path = CGPath(roundedRect: CGRect(origin: .zero, size: s.size), cornerWidth: r, cornerHeight: r, transform: nil)
                e.fillColor = cyan
                e.strokeColor = nil
            }
        }
        CATransaction.commit()
    }

    private func animate() {
        face.removeAnimation(forKey: "mood")
        eyes.forEach { $0.removeAnimation(forKey: "mood") }
        guard let mood, window != nil, !IslandModel.reduceMotion else { return }
        let h = bounds.height
        switch mood {
        case .dancing:
            for (i, e) in eyes.enumerated() {
                let a = loop("transform.scale.y", 0.55, 1.2, 0.5)
                a.timeOffset = i == 0 ? 0 : 0.35
                e.add(a, forKey: "mood")
            }
        case .working, .thinking: face.add(loop("position.x", bounds.midX - h * 0.18, bounds.midX + h * 0.18, 1.2), forKey: "mood")
        case .happy, .munching, .presenting: face.add(loop("position.y", bounds.midY - h * 0.04, bounds.midY + h * 0.1, 0.3), forKey: "mood")
        case .scared: face.add(loop("position.x", bounds.midX - h * 0.03, bounds.midX + h * 0.03, 0.06), forKey: "mood")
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
