import AppKit
import NotchIslandCore
import QuartzCore
import SwiftUI

/// One run of light along the edge of the collapsed island: something happened, and its colour says what.
struct EdgeRay: Equatable {
    let id: Int
    let color: Color
}

extension IslandActivity {
    /// The colour of the ray for this event. nil = no ray: lasting states, something still going on,
    /// something that went away.
    var rayColor: Color? {
        switch self {
        case .music, .agent: return nil
        case .charging: return Notice.Tint.green.color
        case .device(let event): return event.connected ? Color(hex: "#DCE8FF") : nil
        case .color(let hex): return Color(hex: hex)
        case .agentPeek(let peek):
            if peek.mood == .attention { return IslandColor.yellow }
            return peek.agent == .claude ? Color(hex: "#D97757") : Color(hex: "#DCE8FF")
        case .notice(let notice):
            if notice.spinning { return nil }
            return notice.agent == nil ? notice.tint.color : IslandColor.yellow
        }
    }
}

/// Two lights run down the edge from the top corners, meet under the notch and flare up.
/// Lies behind the island, so only the outer half of the light is seen and the content stays clean.
/// Core Animation does all of it: the app itself does nothing per frame, and nothing at all between rays.
struct EdgeRayView: NSViewRepresentable {
    let ray: EdgeRay?
    /// The island's silhouette, flares included.
    let size: CGSize
    let topRadius: CGFloat
    let bottomRadius: CGFloat

    /// Room for the glow around the island.
    static let margin: CGFloat = 70

    func makeNSView(context: Context) -> EdgeRayNSView { EdgeRayNSView(shown: ray?.id) }
    func updateNSView(_ view: EdgeRayNSView, context: Context) {
        view.update(ray: ray, size: size, topRadius: topRadius, bottomRadius: bottomRadius)
    }
}

final class EdgeRayNSView: NSView {
    /// The island settles into its new size first.
    static let delay = 0.38
    static let run = 0.8, flare = 1.25

    private let root = CALayer()
    private var shown: Int?
    private var size = CGSize.zero, topRadius: CGFloat = 0, bottomRadius: CGFloat = 0
    private var endsAt: CFTimeInterval = 0
    private var pending: DispatchWorkItem?

    init(shown: Int?) {
        self.shown = shown
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(root)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(ray: EdgeRay?, size: CGSize, topRadius: CGFloat, bottomRadius: CGFloat) {
        if size != self.size {
            self.size = size
            self.topRadius = topRadius
            self.bottomRadius = bottomRadius
            // The edge moved away from under the light.
            if CACurrentMediaTime() < endsAt { putOut() }
        }
        guard let ray, ray.id != shown else { return }
        shown = ray.id
        pending?.cancel()
        let color = NSColor(ray.color)
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.play(color) } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }

    private func putOut() {
        endsAt = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.duration = 0.15
        still { root.opacity = 0 }
        root.add(fade, forKey: "out")
    }

    // MARK: - The light

    private func play(_ color: NSColor) {
        guard window != nil, size.width > 0 else { return }
        let now = CACurrentMediaTime()
        endsAt = now + Self.run + Self.flare
        still {
            root.removeAllAnimations()
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            root.opacity = 1
            root.frame = bounds
            let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.maxY)
            let half = halfEdge(from: origin)
            var flip = CGAffineTransform(translationX: 2 * bounds.midX, y: 0).scaledBy(x: -1, y: 1)
            let other = half.copy(using: &flip) ?? half
            let whole = CGMutablePath()
            whole.addPath(half)
            whole.addPath(other)

            // The glow lies free, the bright lines only along the edge.
            let halo = CALayer(), line = CALayer()
            for l in [halo, line] { l.frame = root.bounds; root.addSublayer(l) }
            let edge = CAShapeLayer()
            edge.frame = root.bounds
            edge.path = whole
            edge.fillColor = nil
            edge.strokeColor = .black
            edge.lineWidth = 6   // the inner half is behind the island
            line.mask = edge

            for path in [half, other] {
                run(path, in: halo, color: color, core: color, radius: 24, strength: 0.75, late: 0, at: now)
                // The tail: smaller, dimmer lights that follow.
                for (late, radius, strength) in [(0.13, 15.0, 0.4), (0.085, 18.0, 0.6), (0.04, 21.0, 0.85), (0, 17.0, 1.0)] {
                    run(path, in: line, color: color, core: late == 0 ? .white : color, radius: radius, strength: Float(strength), late: late, at: now)
                }
            }
            let bottom = CGPoint(x: bounds.midX, y: origin.y - size.height)
            let meet = now + Self.run * 0.93
            burst(in: line, at: bottom, size: CGSize(width: size.width * 1.15, height: size.height * 2.4), color: color, core: .white, strength: 1, from: 0.12, start: meet)
            burst(in: halo, at: bottom, size: CGSize(width: size.width * 1.1, height: Self.glowHeight), color: color, core: color, strength: 0.75, from: 0.3, start: meet)
        }
    }

    private static let glowHeight: CGFloat = 104

    /// The left half of `NotchShape`'s edge, from the top corner to the middle of the bottom (y up).
    private func halfEdge(from o: CGPoint) -> CGPath {
        let t = topRadius, b = min(bottomRadius, size.height / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x, y: o.y - y) }
        let path = CGMutablePath()
        path.move(to: p(0, 0))
        path.addQuadCurve(to: p(t, t), control: p(t, 0))
        path.addLine(to: p(t, size.height - b))
        path.addQuadCurve(to: p(t + b, size.height), control: p(t, size.height))
        path.addLine(to: p(size.width / 2, size.height))
        return path
    }

    private func spot(_ size: CGSize, color: NSColor, core: NSColor) -> CAGradientLayer {
        let l = CAGradientLayer()
        l.type = .radial
        l.startPoint = CGPoint(x: 0.5, y: 0.5)
        l.endPoint = CGPoint(x: 1, y: 1)
        l.colors = [core, color.withAlphaComponent(0.55), color.withAlphaComponent(0.16), color.withAlphaComponent(0)].map(\.cgColor)
        l.locations = [0, 0.35, 0.68, 1]
        l.bounds = CGRect(origin: .zero, size: size)
        l.opacity = 0   // lit by the animation only: nothing to clean up after it
        return l
    }

    private func run(_ path: CGPath, in parent: CALayer, color: NSColor, core: NSColor, radius: CGFloat, strength: Float, late: Double, at now: CFTimeInterval) {
        let l = spot(CGSize(width: radius * 2, height: radius * 2), color: color, core: core)
        parent.addSublayer(l)
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.calculationMode = .paced
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.6, 1)
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, strength, strength, 0]
        light.keyTimes = [0, 0.12, 0.88, 1]
        let group = CAAnimationGroup()
        group.animations = [move, light]
        for a in group.animations ?? [] { a.duration = Self.run }
        group.duration = Self.run
        group.beginTime = l.convertTime(now + late, from: nil)
        l.add(group, forKey: "run")
    }

    private func burst(in parent: CALayer, at center: CGPoint, size: CGSize, color: NSColor, core: NSColor, strength: Float, from: CGFloat, start: CFTimeInterval) {
        let l = spot(size, color: color, core: core)
        l.position = center
        parent.addSublayer(l)
        let grow = CABasicAnimation(keyPath: "transform.scale.x")
        grow.fromValue = from
        grow.toValue = 1
        grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.8, 0.3, 1)
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, strength, strength * 0.45, 0]
        light.keyTimes = [0, 0.08, 0.45, 1]
        let group = CAAnimationGroup()
        group.animations = [grow, light]
        for a in group.animations ?? [] { a.duration = Self.flare }
        group.duration = Self.flare
        group.beginTime = l.convertTime(start, from: nil)
        l.add(group, forKey: "burst")
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
