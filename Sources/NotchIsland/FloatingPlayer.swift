import AppKit
import NotchIslandCore
import SwiftUI

/// The player taken out of the island: a small strip or a square cover over other windows.
@MainActor
final class FloatingPlayer {
    static let shared = FloatingPlayer()

    enum Size: String {
        case mini, cover
        var size: CGSize { self == .mini ? CGSize(width: 340, height: 68) : CGSize(width: 320, height: 320) }
    }

    private var panel: NSPanel?
    private var moveObserver: Any?
    private weak var model: IslandModel?
    private(set) var size: Size = Size(rawValue: UserDefaults.standard.string(forKey: "floatingPlayerSize") ?? "") ?? .mini

    var isOpen: Bool { panel?.isVisible == true }

    func open(model: IslandModel) {
        self.model = model
        if panel == nil {
            panel = Self.makePanel()
            moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.savePosition() }
            }
        }
        guard let panel else { return }
        show(in: panel)
        let s = size.size
        let screen = NSScreen.main?.visibleFrame ?? .zero
        var origin = CGPoint(x: screen.maxX - s.width - 24, y: screen.maxY - s.height - 24)
        if let saved = UserDefaults.standard.string(forKey: "floatingPlayerOrigin").map(NSPointFromString),
           NSScreen.screens.contains(where: { $0.visibleFrame.intersects(CGRect(origin: saved, size: s).insetBy(dx: 30, dy: 30)) }) {
            origin = saved
        }
        panel.setFrame(CGRect(origin: origin, size: s), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
    }

    func close() {
        guard let panel else { return }
        savePosition()
        moveObserver.map(NotificationCenter.default.removeObserver)
        moveObserver = nil
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil); panel.contentView = nil }
        })
    }

    /// Grows or shrinks around its top edge, so the cover stays under the pointer.
    func toggleSize() {
        guard let panel else { return }
        size = size == .mini ? .cover : .mini
        UserDefaults.standard.set(size.rawValue, forKey: "floatingPlayerSize")
        let old = panel.frame, s = size.size
        var frame = CGRect(x: old.minX, y: old.maxY - s.height, width: s.width, height: s.height)
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX + 8), visible.maxX - s.width - 8)
            frame.origin.y = min(max(frame.minY, visible.minY + 8), visible.maxY - s.height - 8)
        }
        show(in: panel)
        panel.setFrame(frame, display: true, animate: !IslandModel.reduceMotion)
        savePosition()
    }

    private func savePosition() {
        if let panel { UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: "floatingPlayerOrigin") }
    }

    private func show(in panel: NSPanel) {
        guard let model else { return }
        panel.contentView = FirstMouseHostingView(rootView: FloatingPlayerView(model: model, size: size))
    }

    private static func makePanel() -> NSPanel {
        let p = DraggablePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return p
    }
}

/// Moves by any point, buttons included: SwiftUI takes every click, so the system's own
/// "movable by background" never starts. Only the progress bar keeps its drag for seeking.
private final class DraggablePanel: NSPanel {
    private var down: NSEvent?
    private static let seekHeight: CGFloat = 40

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let seeks = FloatingPlayer.shared.size == .cover && event.locationInWindow.y < Self.seekHeight
            down = seeks ? nil : event
        case .leftMouseUp:
            down = nil
        case .leftMouseDragged:
            guard let start = down else { break }
            let a = start.locationInWindow, b = event.locationInWindow
            guard hypot(a.x - b.x, a.y - b.y) > 4 else { return }
            down = nil
            // Let go of the button under the pointer without pressing it: the release lands far away.
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -9999, y: -9999), modifierFlags: [], timestamp: event.timestamp,
                                           windowNumber: windowNumber, context: nil, eventNumber: start.eventNumber, clickCount: 1, pressure: 0) {
                super.sendEvent(up)
            }
            performDrag(with: start)
            return
        default: break
        }
        super.sendEvent(event)
    }
}

struct FloatingPlayerView: View {
    @ObservedObject var model: IslandModel
    let size: FloatingPlayer.Size
    @State private var hover = false

    var body: some View {
        Group { if size == .mini { mini } else { cover } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .clipShape(RoundedRectangle(cornerRadius: size == .mini ? 22 : 26, style: .continuous))
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
            .contextMenu {
                Button("Другой размер") { FloatingPlayer.shared.toggleSize() }
                Button("Вернуть в остров") { FloatingPlayer.shared.close() }
            }
    }

    private var playing: Bool { model.nowPlaying?.isPlaying == true }

    private var mini: some View {
        HStack(spacing: 12) {
            Button { FloatingPlayer.shared.toggleSize() } label: { ArtworkView(image: model.artwork, size: 44, corner: 11) }
                .buttonStyle(SoftButtonStyle(corner: 11))
                .help("Увеличить")
                .accessibilityLabel("Увеличить окно плеера")
            VStack(alignment: .leading, spacing: 2) {
                Text(model.nowPlaying?.title ?? "Ничего не играет").font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                if let artist = model.nowPlaying?.artist, !artist.isEmpty {
                    Text(artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hover { small("menubar.arrow.up.rectangle", "Вернуть в остров") { FloatingPlayer.shared.close() }.transition(.opacity) }
            HStack(spacing: 0) {
                MacMediaButton(systemName: playing ? "pause.fill" : "play.fill", size: 18) { model.perform(.playPause) }
                    .accessibilityLabel(playing ? "Пауза" : "Играть")
                MacMediaButton(systemName: "forward.fill", size: 15) { model.perform(.next) }.accessibilityLabel("Дальше")
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if model.settings.coverGlow {
                CoverGlowView(palette: model.coverPalette, moving: model.glowMoves, opacity: model.glowOpacity)
            }
        }
    }

    private var cover: some View {
        GeometryReader { geo in
            ZStack {
                ArtworkView(image: model.artwork, size: geo.size.width, corner: 0)
                    .id(model.artwork.map(ObjectIdentifier.init)).transition(.opacity)
                LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom)
                if hover {
                    Color.black.opacity(0.35)
                    HStack(spacing: 14) {
                        MacMediaButton(systemName: "backward.fill", size: 20) { model.perform(.previous) }.accessibilityLabel("Назад")
                        Button { model.perform(.playPause) } label: {
                            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 24)).foregroundStyle(.black)
                                .frame(width: 60, height: 60)
                                .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(SoftButtonStyle(corner: 20))
                        .accessibilityLabel(playing ? "Пауза" : "Играть")
                        MacMediaButton(systemName: "forward.fill", size: 20) { model.perform(.next) }.accessibilityLabel("Дальше")
                    }
                    VStack {
                        HStack {
                            small("menubar.arrow.up.rectangle", "Вернуть в остров") { FloatingPlayer.shared.close() }
                            Spacer()
                            small("arrow.down.right.and.arrow.up.left", "Уменьшить") { FloatingPlayer.shared.toggleSize() }
                        }
                        Spacer()
                    }
                    .padding(10)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.nowPlaying?.title ?? "Ничего не играет").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(model.nowPlaying?.artist ?? "").font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if let np = model.nowPlaying, np.source != .youtube { LikeButton(model: model, size: 16) }
                    }
                    if let np = model.nowPlaying { ProgressRow(np: np, tint: Color(model.coverPalette.accent)) { model.seek(to: $0) } }
                }
                .padding(16)
            }
        }
    }

    private func small(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}
