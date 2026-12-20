import AppKit
import NotchIslandCore
import QuartzCore
import SwiftUI

/// The blurred, slowly drifting colour of the cover behind the collapsed island and the mini player.
/// Four soft radial gradients moved by Core Animation at a low frame rate: the app itself does no
/// per-frame work, and nothing is animated at all while `moving` is off.
struct CoverGlowView: NSViewRepresentable {
    let palette: CoverPalette
    let moving: Bool
    let opacity: Double
    /// Width kept black in the middle, around the physical notch. nil = none (mini player).
    var notch: CGSize?
    /// From the middle of this view to the notch (a long menu pushes the island off centre).
    var notchOffset: CGFloat = 0

    func makeNSView(context: Context) -> CoverGlowNSView { CoverGlowNSView() }
    func updateNSView(_ view: CoverGlowNSView, context: Context) {
        view.update(palette: palette, moving: moving, opacity: Float(opacity), notch: notch, notchOffset: notchOffset)
    }
}

final class CoverGlowNSView: NSView {
    private struct Blob {
        let layer = CAGradientLayer()
        let x: CGFloat           // centre, share of the width
        let from: CGSize, to: CGSize
        let duration: Double
        let light: Bool
    }

    private let field = CALayer()
    private let shade = CAGradientLayer()
    private let shadeMask = CAGradientLayer()
    private let blobs = [
        Blob(x: 0.04, from: CGSize(width: -14, height: -10), to: CGSize(width: 54, height: 12), duration: 14, light: true),
        Blob(x: 0.32, from: CGSize(width: 26, height: 12), to: CGSize(width: -56, height: -10), duration: 9, light: false),
        Blob(x: 0.96, from: CGSize(width: 22, height: 12), to: CGSize(width: -54, height: -10), duration: 12, light: true),
        Blob(x: 0.68, from: CGSize(width: -22, height: -10), to: CGSize(width: 56, height: 12), duration: 11, light: false),
    ]
    private var palette: CoverPalette?
    private var moving = false
    private var notch: CGSize?
    private var notchOffset: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        field.opacity = 0
        layer?.addSublayer(field)
        for b in blobs {
            b.layer.type = .radial
            b.layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            b.layer.endPoint = CGPoint(x: 1, y: 1)
            b.layer.locations = [0, 0.45, 1]
            field.addSublayer(b.layer)
        }
        shade.startPoint = CGPoint(x: 0, y: 0.5)
        shade.endPoint = CGPoint(x: 1, y: 0.5)
        shade.colors = [NSColor.black.withAlphaComponent(0), .black, .black, NSColor.black.withAlphaComponent(0)].map(\.cgColor)
        shadeMask.startPoint = CGPoint(x: 0.5, y: 1)   // top → bottom (layers are y-up here)
        shadeMask.endPoint = CGPoint(x: 0.5, y: 0)
        shadeMask.colors = [NSColor.black, .black, .clear].map(\.cgColor)
        shadeMask.locations = [0, 0.6, 1]
        shade.mask = shadeMask
        layer?.addSublayer(shade)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(palette: CoverPalette, moving: Bool, opacity: Float, notch: CGSize?, notchOffset: CGFloat) {
        if palette != self.palette {
            // The old colour flows into the new one.
            let first = self.palette == nil
            self.palette = palette
            for b in blobs {
                let c = NSColor(Color(b.light ? palette.glow : palette.deep))
                let colors = [c, c.withAlphaComponent(0.5), c.withAlphaComponent(0)].map(\.cgColor)
                if !first {
                    let flow = CABasicAnimation(keyPath: "colors")
                    flow.fromValue = b.layer.presentation()?.colors ?? b.layer.colors
                    flow.toValue = colors
                    flow.duration = 1.8
                    flow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    b.layer.add(flow, forKey: "flow")
                }
                still { b.layer.colors = colors }
            }
        }
        if notch != self.notch || notchOffset != self.notchOffset {
            self.notch = notch
            self.notchOffset = notchOffset
            needsLayout = true
        }
        if field.opacity != opacity {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = field.presentation()?.opacity ?? field.opacity
            fade.duration = 0.9
            field.add(fade, forKey: "fade")
            still { field.opacity = opacity }
        }
        if moving != self.moving {
            self.moving = moving
            blobs.forEach(moving ? start : freeze)
        }
    }

    override func layout() {
        super.layout()
        still {
            field.frame = bounds
            let size = CGSize(width: max(170, bounds.width * 0.62), height: max(96, bounds.height * 2.6))
            for b in blobs {
                b.layer.bounds = CGRect(origin: .zero, size: size)
                b.layer.position = CGPoint(x: bounds.width * b.x, y: 0)
            }
            shade.isHidden = notch == nil
            if let notch {
                let w = notch.width + 70
                shade.frame = CGRect(x: (bounds.width - w) / 2 + notchOffset, y: bounds.height - notch.height - 6, width: w, height: notch.height + 6)
                let edge = 35 / w
                shade.locations = [0, NSNumber(value: edge), NSNumber(value: 1 - edge), 1]
                shadeMask.frame = shade.bounds
            }
        }
    }

    /// Core Animation drops a layer's animations when its view leaves the window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, moving else { return }
        blobs.forEach(start)
    }

    private func start(_ b: Blob) {
        // From wherever it stopped to the start of the loop, then the loop itself: no jumps.
        let lead = animation(from: b.layer.presentation()?.transform ?? b.layer.transform, to: Self.shift(b.from, 0.95), 3)
        let loop = animation(from: Self.shift(b.from, 0.95), to: Self.shift(b.to, 1.25), b.duration)
        loop.autoreverses = true
        loop.repeatCount = .infinity
        loop.beginTime = b.layer.convertTime(CACurrentMediaTime(), from: nil) + 3
        still { b.layer.transform = Self.shift(b.from, 0.95) }
        b.layer.add(lead, forKey: "lead")
        b.layer.add(loop, forKey: "drift")
    }

    private func freeze(_ b: Blob) {
        let now = b.layer.presentation()?.transform ?? b.layer.transform
        still { b.layer.transform = now }
        b.layer.removeAnimation(forKey: "lead")
        b.layer.removeAnimation(forKey: "drift")
    }

    private func animation(from: CATransform3D, to: CATransform3D, _ duration: Double) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // So slow that a low rate looks the same and costs the battery far less.
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 20, preferred: 12)
        return a
    }

    private static func shift(_ d: CGSize, _ scale: CGFloat) -> CATransform3D {
        CATransform3DScale(CATransform3DMakeTranslation(d.width, d.height, 0), scale, scale, 1)
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
