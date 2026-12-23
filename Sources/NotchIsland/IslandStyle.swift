import NotchIslandCore
import SwiftUI

enum IslandColor {
    static let card = Color(hex: "#1C1C1F")
    static let petCard = Color(hex: "#101418")
    static let cyan = Color(hex: "#38E8FF")
    static let yellow = Color(hex: "#FFD84D")
    static let green = Color(hex: "#4FE3B0")
    static let red = Color(hex: "#FF5F6D")
    static let grey = Color(hex: "#8E8E93")
}

extension Color {
    init(_ c: CoverPalette.RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

extension CoverPalette {
    init(image: NSImage) {
        self = Self.pixels(of: image).map { .make(from: $0) } ?? .silver
    }

    /// A 24×24 thumbnail: plenty to tell a cover's colours.
    static func pixels(of image: NSImage) -> [RGB]? {
        let side = 24
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        var rect = CGRect(x: 0, y: 0, width: side, height: side)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let ctx = CGContext(data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return stride(from: 0, to: bytes.count, by: 4).map {
            RGB(Double(bytes[$0]) / 255, Double(bytes[$0 + 1]) / 255, Double(bytes[$0 + 2]) / 255)
        }
    }
}

/// The island's only hover effect: a touch lighter and a touch bigger.
struct SoftButtonStyle: ButtonStyle {
    var corner: CGFloat = 10
    var scale: CGFloat = 1.03

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(SoftHover(corner: corner, scale: scale))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct SoftHover: ViewModifier {
    var corner: CGFloat = 22
    var scale: CGFloat = 1.02
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(.white.opacity(hover ? 0.07 : 0)).allowsHitTesting(false))
            .scaleEffect(hover && !IslandModel.reduceMotion ? scale : 1)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

extension View {
    func islandCard(_ fill: Color = IslandColor.card) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Full-width button inside a card ("Взять цвет", "Начать").
struct CardButton: View {
    let title: String
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primary ? Color.black : .white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background(.white.opacity(primary ? 0.92 : 0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(SoftButtonStyle(corner: 10, scale: 1.02))
    }
}
