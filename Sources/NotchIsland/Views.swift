import AppKit
import NotchIslandCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shape

/// Notch silhouette: concave flares at the top corners, rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = topRadius, b = min(bottomRadius, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Root

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @State private var shadowOn = false

    var body: some View {
        let size = model.islandSize
        let tr = model.topRadius

        // Only the black silhouette animates its size. Each content view is laid out once at its
        // final size and revealed by the mask, so text never re-flows mid-animation.
        // Black is the *background*, not a sibling layer: in a ZStack SwiftUI may draw an outgoing
        // view below its siblings during the removal transition, so the old content was hidden
        // behind the black fill and seemed to vanish in a single frame.
        ZStack(alignment: .top) {
            content
        }
        .frame(width: size.width + tr * 2, height: size.height, alignment: .top)
        .background {
            ZStack {
                Color.black
                if model.showsGlow {
                    CoverGlowView(palette: model.coverPalette, moving: model.glowMoves, opacity: model.glowOpacity, notch: model.notchSize,
                                  notchOffset: -model.islandShift)
                        .transition(.opacity)
                }
            }
        }
        .modifier(TranslationHost(translator: model.lyrics.translator))
        .clipShape(NotchShape(topRadius: tr, bottomRadius: model.bottomRadius))
        .background(alignment: .top) {
            EdgeRayView(ray: model.ray, size: CGSize(width: size.width + tr * 2, height: size.height), topRadius: tr, bottomRadius: model.bottomRadius)
                .frame(width: size.width + (tr + EdgeRayView.margin) * 2, height: size.height + EdgeRayView.margin)
                .fixedSize()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        // A blurred shadow re-rendered on every frame of a resize is expensive, so it only
        // fades in once the island has finished opening, and fades out fast when it closes.
        .shadow(color: .black.opacity(shadowOn ? 0.5 : 0), radius: shadowOn ? 16 : 0, y: shadowOn ? 6 : 0)
        .offset(x: model.islandShift)
        .onChange(of: model.isLarge) { _, large in
            if large {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    guard model.isLarge else { return }
                    withAnimation(.easeOut(duration: 0.2)) { shadowOn = true }
                }
            } else {
                // Fade it out quickly. (Removing it inside a no-animation transaction also killed the
                // collapse animation that runs in the same update — the island snapped shut in one frame.)
                withAnimation(.easeOut(duration: 0.15)) { shadowOn = false }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .contextMenu {
            Button("Настройки…") { model.openSettings() }
            if Updates.shared.available {
                Button("Проверить обновления…") { model.setHovering(false); Updates.shared.checkNow() }
            }
            Divider()
            Button("Spotify Client ID…") { SpotifySettings.askClientID(model: model) }
            if model.spotifyLoggedIn {
                Button("Выйти из Spotify") { model.spotifyLogout() }
            }
            Divider()
            Toggle("Запускать при входе", isOn: Binding(
                get: { LoginItem.isEnabled },
                set: { LoginItem.setEnabled($0) }
            ))
            Divider()
            Button("Выйти из NotchIsland") { NSApp.terminate(nil) }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .idle:
            if model.showsPet || model.micWidth(.idle) > 0 {
                compact(.idle) { PetEarView(model: model) }
            } else {
                Color.clear
            }
        case .music: compact(.music) { CompactMusicView(model: model) }
        case .charging: compact(.charging) { ChargingPeekView(model: model) }
        case .color:
            if case .color(let hex) = model.currentActivity { compact(.color) { ColorPeekView(model: model, hex: hex) } }
        case .device:
            if case .device(let event) = model.currentActivity { compact(.device) { DevicePeekView(model: model, event: event) } }
        case .permission:
            if let ask = model.claude.permissions.first {
                let s = model.size(for: .permission)
                PermissionCardView(model: model, claude: model.claude, ask: ask)
                    .frame(width: s.width, height: s.height, alignment: .top)
                    .transition(.islandContent(scale: 0.92))
            }
        case .agent: compact(.agent) { AgentCompactView(model: model, claude: model.claude) }
        case .agentPeek:
            if case .agentPeek(let peek) = model.currentActivity { compact(.agentPeek) { AgentPeekView(model: model, peek: peek) } }
        case .notice:
            if case .notice(let notice) = model.currentActivity { compact(.notice) { NoticeView(model: model, notice: notice) } }
        case .drop:
            let s = model.size(for: .drop)
            DropZoneView(model: model)
                .frame(width: s.width, height: s.height, alignment: .top)
                .transition(.islandContent(scale: 0.9))
        case .expanded:
            let s = model.size(for: .expanded)
            ExpandedView(model: model)
                .frame(width: s.width, height: s.height, alignment: .top)
                .transition(.islandContent(scale: 0.9))
        }
    }

    private func compact<C: View>(_ state: IslandState, @ViewBuilder _ ears: () -> C) -> some View {
        CompactIsland(model: model, state: state, ears: ears)
            .transition(.islandContent(scale: 0.8))
    }
}

/// Ears beside the notch and, when there is something to say, one line below it.
struct CompactIsland<Ears: View>: View {
    @ObservedObject var model: IslandModel
    let state: IslandState
    @ViewBuilder var ears: Ears

    var body: some View {
        let s = model.size(for: state)
        let line = model.compactLine(state)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ears.frame(height: model.notchSize.height)
                if model.micWidth(state) > 0 { MicEar(model: model).transition(.opacity) }
            }
            if let line, let level = line.level {
                VolumeLine(level: level, color: line.color)
                    .padding(.horizontal, 20)
                    .frame(width: s.width, height: IslandModel.lineHeight - 4)
                    .transition(.opacity)
            } else if let line, let pace = line.pace {
                VStack(spacing: 1) {
                    LyricLine(text: line.text, size: 12.5, color: line.color, pace: pace, width: s.width)
                    if let translation = line.translation {
                        LyricLine(text: translation, size: 11.5, color: line.color.opacity(0.65), pace: pace, width: s.width)
                            .transition(.opacity)
                    }
                }
                .frame(width: s.width, height: IslandModel.lineHeight - 4 + (line.translated ? IslandModel.translationHeight : 0))
                .id("\(pace.start) \(line.text)")
                .transition(.lyricSwap)
            } else if let line {
                Text(line.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(line.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 16)
                    .frame(width: s.width, height: IslandModel.lineHeight - 4, alignment: .center)
                    .id(line.text)
                    .transition(.opacity)
            }
        }
        .frame(width: s.width, height: s.height, alignment: .top)
        // A line leaving upwards stays under the notch, not over the ears.
        .clipped()
    }
}

/// One line of a song or its translation: centred when it fits, running with the singing when it doesn't.
private struct LyricLine: View {
    let text: String
    let size: CGFloat
    let color: Color
    let pace: LinePace
    let width: CGFloat

    var body: some View {
        if RunningLine.width(of: text, size: size) > width - 2 * RunningLine.margin {
            RunningLine(text: text, color: color, pace: pace, size: size).frame(width: width, height: 16)
        } else {
            Text(text).font(.system(size: size)).foregroundStyle(color).lineLimit(1).frame(width: width, height: 16)
        }
    }
}

/// The volume under the notch while two fingers turn it.
private struct VolumeLine: View {
    let level: Int
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: VolumeRow.icon(for: level)).frame(width: 16)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(color).frame(width: max(4, geo.size.width * Double(level) / 100))
                }
            }
            .frame(height: 4)
            Text("\(level)").monospacedDigit().frame(width: 24, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white.opacity(0.85))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Громкость")
        .accessibilityValue("\(level) процентов")
    }
}

// MARK: - Content transition

/// One lyric line gives way to the next: the old one drifts up and fades, the new one rises from a
/// little blur, as a line does in a lyrics view. With Reduce Motion it is a plain cross-fade.
private struct LyricShift: ViewModifier {
    let rise: CGFloat
    let blur: CGFloat
    let opacity: Double
    func body(content: Content) -> some View {
        content.offset(y: rise).blur(radius: blur).opacity(opacity)
    }
}

extension AnyTransition {
    static var lyricSwap: AnyTransition {
        if IslandModel.reduceMotion { return .opacity.animation(.easeInOut(duration: 0.25)) }
        return .asymmetric(
            insertion: .modifier(active: LyricShift(rise: 9, blur: 3, opacity: 0), identity: LyricShift(rise: 0, blur: 0, opacity: 1))
                .animation(.spring(duration: 0.45, bounce: 0.15).delay(0.12)),
            removal: .modifier(active: LyricShift(rise: -9, blur: 2, opacity: 0), identity: LyricShift(rise: 0, blur: 0, opacity: 1))
                .animation(.easeIn(duration: 0.16))
        )
    }
}

/// Fade + un-blur + slight grow from the top. Driven by a single progress value so SwiftUI
/// interpolates all three effects together.
struct IslandContentEffect: ViewModifier {
    let progress: CGFloat
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * 5)
            .scaleEffect(scale + (1 - scale) * progress, anchor: .top)
    }
}

extension AnyTransition {
    /// `delay`: compact states wait a bit longer so they appear as the shape settles into the notch.
    static func islandContent(scale: CGFloat, delay: Double? = nil) -> AnyTransition {
        // Reduce motion: a plain cross-fade, no blur or zoom.
        if IslandModel.reduceMotion { return .opacity.animation(.easeInOut(duration: 0.2)) }
        let fx = AnyTransition.modifier(active: IslandContentEffect(progress: 0, scale: scale),
                                        identity: IslandContentEffect(progress: 1, scale: scale))
        return .asymmetric(
            // Appear slightly after the shape starts growing, so content "lands" in it.
            insertion: fx.animation(.spring(duration: 0.45, bounce: 0.1).delay(delay ?? (scale <= 0.8 ? 0.12 : 0.07))),
            // Fade fast at first (ease-out), so the content is mostly gone before the shrinking shape
            // starts to crop it; it also shrinks toward the notch.
            removal: fx.animation(.easeOut(duration: 0.15))
        )
    }
}

// MARK: - Compact states

/// Content laid out on the two "ears" left and right of the physical notch.
struct EarsLayout<Left: View, Right: View>: View {
    static var notchGap: CGFloat { 8 }
    let notchWidth: CGFloat
    let height: CGFloat
    /// nil = the same width on both sides, as wide as the frame allows.
    var ears: EarFit?
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        HStack(spacing: 0) {
            // Keep a gap to the physical notch so nothing looks glued to (or hidden behind) its edge.
            if let ears, ears.leftMoved {
                Spacer().frame(width: notchWidth)
                HStack(spacing: 8) {
                    left
                    right
                }
                .padding(.leading, Self.notchGap)
                .frame(width: ears.right)
            } else {
                left.frame(maxWidth: .infinity).padding(.trailing, Self.notchGap).frame(width: ears?.left)
                Spacer().frame(width: notchWidth)
                right.frame(maxWidth: .infinity).padding(.leading, Self.notchGap).frame(width: ears?.right)
            }
        }
        .frame(height: height)
    }
}

struct CompactMusicView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let playing = model.nowPlaying?.isPlaying ?? false
        EarsLayout(notchWidth: model.notchSize.width, height: model.notchSize.height, ears: model.ears(for: model.state)) {
            FlipCover(image: model.artwork, size: 24, corner: 7, back: model.coverTurnsBack).opacity(playing ? 1 : 0.5)
        } right: {
            if model.showsPet {
                // Its eyes bounce like equalizer bars while music plays and close on pause.
                PetView(mood: model.restingPetMood, size: 17, gaze: model.petGaze, accessories: model.petAccessories,
                        extras: PetExtras(agents: model.petAgents, workers: model.claude.workingAgents))
            } else {
                EqualizerView(isPlaying: playing, tint: Color(model.coverPalette.accent))
                    .frame(width: 22, height: 16)
            }
        }
    }
}

/// Collapsed island with nothing else going on: just the pet, right of the notch.
struct PetEarView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        // Only the right ear (the island is shifted right by half an ear, see `islandShift`); the cat
        // is centred in it — its whiskers already keep clear of the notch edge.
        HStack(spacing: 0) {
            Spacer().frame(width: model.notchSize.width)
            if model.showsPet {
                PetView(mood: model.petMood, size: 17, gaze: model.petGaze, accessories: model.petAccessories,
                        extras: PetExtras(agents: model.petAgents, workers: model.claude.workingAgents, entrance: PetEntrance.once(), easterEgg: true))
                    .frame(width: IslandModel.petEar)
            }
        }
        .frame(height: model.notchSize.height)
    }
}

struct ChargingPeekView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        AlertEars(model: model) {
            Image(systemName: "bolt.fill").font(.system(size: 14)).foregroundStyle(IslandColor.green)
        } right: {
            Text("\(model.battery.level)%").font(.system(size: 13, weight: .medium).monospacedDigit())
        }
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(spacing: 0) {
            EarsLayout(notchWidth: model.notchSize.width, height: model.notchSize.height) {
                HeaderTitle(model: model, claude: model.claude)
                    .padding(.leading, IslandModel.cardInset + 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } right: {
                HStack(spacing: 2) {
                    Spacer()
                    if model.selectedTab == .clipboard, model.settings.clipboardEnabled { ClipboardHeaderButtons(model: model) }
                    if model.selectedTab == .music, model.settings.musicDiary {
                        IconButton(systemName: "chart.bar.fill", size: 12) { model.toggleWeek() }
                            .foregroundStyle(model.homePanel == .week ? Color(model.coverPalette.accent) : .white.opacity(0.6))
                            .help("Музыка за неделю")
                            .accessibilityLabel("Музыка за неделю")
                    }
                    MicHeaderButton()
                    IconButton(systemName: "gearshape", size: 12) { model.openSettings() }
                        .foregroundStyle(.white.opacity(0.6))
                        .help("Настройки")
                        .accessibilityLabel("Настройки")
                }
                .padding(.trailing, IslandModel.cardInset - 2)
            }

            // Every tab has the same height, so switching tabs never resizes the island.
            ZStack(alignment: .top) {
                switch model.selectedTab {
                case .music: HomeTab(model: model, claude: model.claude).transition(.islandContent(scale: 0.97))
                case .shelf: ShelfTab(model: model).transition(.islandContent(scale: 0.97))
                case .clipboard: ClipboardTab(model: model, history: model.clipboard, store: model.clipboard.store)
                    .transition(.islandContent(scale: 0.97))
                case .agents: AgentsTab(model: model, claude: model.claude, tracker: model.developer.tracker)
                    .transition(.islandContent(scale: 0.97))
                case .tools: ToolsTab(model: model).transition(.islandContent(scale: 0.97))
                }
            }
            .frame(height: IslandModel.cardHeight)
            .padding(.horizontal, IslandModel.cardInset)
            .padding(.vertical, IslandModel.contentTop)

            TabBar(model: model)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    // Quiet Home already shows the limits as big tiles.
                    if model.selectedTab != .music || model.homeShowsMusic || model.claude.isAnyWorking || model.claude.isAnyWaiting {
                        LimitArcs(model: model)
                    }
                }
                .padding(.horizontal, IslandModel.cardInset)
                .padding(.bottom, IslandModel.contentBottom)

            if model.selectedTab == .music, let panel = model.homePanel {
                Group {
                    switch panel {
                    case .playlist: PlaylistPanel(model: model)
                    case .week: MusicWeekPanel(accent: Color(model.coverPalette.accent))
                    }
                }
                    .frame(height: IslandModel.playlistHeight)
                    .padding(.horizontal, IslandModel.cardInset)
                    .padding(.bottom, IslandModel.contentBottom)
                    .transition(.islandContent(scale: 0.96))
            }
        }
    }
}

/// The microphone while the island is open; same as `MicEar` beside the notch.
private struct MicHeaderButton: View {
    @ObservedObject private var mic = Microphone.shared

    var body: some View {
        if mic.off || !mic.listeners.isEmpty {
            let label = mic.off ? "Включить микрофон" : "Выключить микрофон"
            IconButton(systemName: mic.off ? "mic.slash.fill" : "mic.fill", size: 12) { mic.toggle() }
                .foregroundStyle(mic.off ? Color(nsColor: .systemRed) : .white.opacity(0.6))
                .help(label)
                .accessibilityLabel(label)
        }
    }
}

/// What the open tab is about, left of the notch.
private struct HeaderTitle: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var claude: ClaudeMonitor

    var body: some View {
        HStack(spacing: 10) {
            if model.selectedTab == .music, let np = model.nowPlaying, np.isPlaying {
                EqualizerView(isPlaying: true, tint: Color(model.coverPalette.accent)).frame(width: 18, height: 14)
            }
            Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
        }
    }

    private var title: String {
        guard model.selectedTab == .music else { return model.selectedTab.title }
        if model.homeShowsMusic { return model.nowPlaying?.isPlaying == true ? "Сейчас играет" : "Пауза" }
        let busy = AgentRow.all(.shared, claude).filter { $0.status == .working || $0.status == .waiting }.count
        if busy > 0, claude.isAnyWorking || claude.isAnyWaiting { return busy == 1 ? "Агент работает" : "Агенты работают · \(busy)" }
        return "Лимиты и сессии"
    }
}

/// Named tabs with a pill that stretches toward the new one and then pulls its tail in:
/// the leading edge runs on a stiff spring, the trailing one on a soft spring.
struct TabBar: View {
    @ObservedObject var model: IslandModel
    @State private var left: CGFloat = 0
    @State private var right: CGFloat = 0
    private static let width: CGFloat = 100
    private static let stiff = Animation.interpolatingSpring(stiffness: 620, damping: 40)
    private static let soft = Animation.interpolatingSpring(stiffness: 170, damping: 19)

    var body: some View {
        let tabs = model.visibleTabs
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let selected = model.selectedTab == tab
                Button { model.selectTab(tab) } label: {
                    Text(tab.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.black : .white.opacity(0.65))
                        .frame(width: Self.width, height: 28)
                        .overlay(alignment: .topTrailing) {
                            // A file waits on the shelf.
                            if tab == .shelf, !model.shelf.isEmpty, !selected {
                                Circle().fill(.white.opacity(0.6)).frame(width: 4, height: 4).padding(.top, 8).padding(.trailing, 24)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(SoftButtonStyle(corner: 14, scale: 1.03))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .background(alignment: .leading) {
            Capsule().fill(.white.opacity(0.92))
                .frame(width: max(20, right - left), height: 28)
                .offset(x: left)
        }
        .padding(3)
        .background(.white.opacity(0.07), in: Capsule())
        .onAppear { place(animated: false) }
        .onChange(of: model.selectedTab) { _, _ in place(animated: true) }
        .onChange(of: tabs) { _, _ in place(animated: false) }
    }

    private func place(animated: Bool) {
        let i = CGFloat(model.visibleTabs.firstIndex(of: model.selectedTab) ?? 0)
        let l = i * Self.width, r = l + Self.width
        guard animated, !IslandModel.reduceMotion else { left = l; right = r; return }
        let forward = l > left
        withAnimation(forward ? Self.soft : Self.stiff) { left = l }
        withAnimation(forward ? Self.stiff : Self.soft) { right = r }
    }
}

struct ProgressRow: View {
    let np: NowPlaying
    var tint: Color = .white
    var onSeek: (Double) -> Void = { _ in }

    /// 0…1 while the bar is being dragged; the bar follows the finger, the player jumps on release.
    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        // ~12 updates/s is smooth for a bar that moves a couple of points per second, at a third of the cost.
        TimelineView(.animation(minimumInterval: 1 / 12, paused: !np.isPlaying || dragFraction != nil)) { ctx in
            let live = np.position(at: ctx.date)
            let pos = dragFraction.map { $0 * np.duration } ?? live
            let fraction = np.duration > 0 ? min(1, max(0, pos / np.duration)) : 0
            let active = hovering || dragFraction != nil
            HStack(spacing: 10) {
                Text(format(pos))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(tint)
                            .frame(width: max(4, geo.size.width * fraction))
                    }
                    .frame(height: active ? 6 : 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                guard np.duration > 0, geo.size.width > 0 else { return }
                                dragFraction = min(1, max(0, v.location.x / geo.size.width))
                            }
                            .onEnded { v in
                                guard np.duration > 0, geo.size.width > 0 else { dragFraction = nil; return }
                                let f = min(1, max(0, v.location.x / geo.size.width))
                                onSeek(f * np.duration)
                                dragFraction = nil
                            }
                    )
                    .onHover { hovering = $0 }
                }
                .frame(height: 12)
                .animation(.easeOut(duration: 0.12), value: active)
                Text("-" + format(max(0, np.duration - pos)))
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(active ? 0.75 : 0.5))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Позиция в треке")
            .accessibilityValue("\(format(pos)) из \(format(np.duration))")
            .accessibilityAdjustableAction { direction in
                let step = 10.0
                onSeek(live + (direction == .increment ? step : -step))
            }
        }
    }

    private func format(_ t: Double) -> String {
        let s = Int(t.isFinite ? t : 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The player's own volume (Spotify / Music, not the Mac's), drawn like the progress bar it replaces.
struct VolumeRow: View {
    let volume: Int
    var onChange: (Int) -> Void

    @State private var dragValue: Int?
    @State private var hovering = false

    static func icon(for volume: Int) -> String {
        switch volume {
        case 0: return "speaker.slash.fill"
        case ..<34: return "speaker.wave.1.fill"
        case ..<67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        let shown = dragValue ?? volume
        let active = hovering || dragValue != nil
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .onTapGesture { onChange(0) }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white.opacity(active ? 1 : 0.85))
                        .frame(width: max(4, geo.size.width * Double(shown) / 100))
                }
                .frame(height: active ? 6 : 4)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard geo.size.width > 0 else { return }
                            let value = Int((min(1, max(0, v.location.x / geo.size.width)) * 100).rounded())
                            dragValue = value
                            onChange(value)          // live: the music gets louder under the finger
                        }
                        .onEnded { _ in dragValue = nil }
                )
                .onHover { hovering = $0 }
            }
            .frame(height: 12)
            .animation(.easeOut(duration: 0.12), value: active)
            Image(systemName: "speaker.wave.3.fill")
                .onTapGesture { onChange(100) }
            Text("\(shown)")
                .frame(width: 22, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(active ? 0.75 : 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Громкость")
        .accessibilityValue("\(shown) процентов")
        .accessibilityAdjustableAction { direction in
            onChange(volume + (direction == .increment ? 10 : -10))
        }
    }
}

// MARK: - AirDrop drop zone

struct DropZoneView: View {
    @ObservedObject var model: IslandModel

    private static let airDropIcon: NSImage? = {
        let path = "/System/Library/CoreServices/Finder.app/Contents/Applications/AirDrop.app"
        return FileManager.default.fileExists(atPath: path) ? NSWorkspace.shared.icon(forFile: path) : nil
    }()

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: model.notchSize.height)
            HStack(spacing: 12) {
                DropTile(title: "Полка", hint: "Покорми пета файлом") { targeted in
                    // Mouth open while you carry the file; wide open when it's right above.
                    PetView(mood: targeted ? .gaping : .hungry, size: 26)
                } onDrop: { model.addToShelf($0) }

                DropTile(title: "AirDrop", hint: "Отправить по AirDrop") { _ in
                    if let icon = Self.airDropIcon {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right").resizable().scaledToFit().padding(6)
                    }
                } onDrop: { model.airDrop($0) }
            }
            .padding(.horizontal, IslandModel.inset)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }
}

/// One dashed drop target that lights up while files hover over it.
private struct DropTile<Icon: View>: View {
    let title: String
    let hint: String
    @ViewBuilder var icon: (_ targeted: Bool) -> Icon
    let onDrop: ([NSItemProvider]) -> Void
    @State private var targeted = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.white.opacity(targeted ? 0.06 : 0))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(targeted ? 0.7 : 0.18), style: StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
            HStack(spacing: 12) {
                icon(targeted)
                    .frame(width: 42, height: 42)
                    .scaleEffect(targeted ? 1.12 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15))
                    Text(targeted ? "Отпусти" : hint)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .padding(.horizontal, 12)
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted.animation(.spring(duration: 0.3, bounce: 0.35))) { providers in
            onDrop(providers)
            return true
        }
        .onChange(of: targeted) { _, on in
            if on { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        }
    }
}

// MARK: - Shelf

struct ShelfTab: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 20, weight: .light))
                Text("Перетащи файл\nк вырезу").font(.system(size: 12)).multilineTextAlignment(.center)
                if !model.shelf.isEmpty {
                    HStack(spacing: 2) {
                        IconButton(systemName: "paperplane", size: 11) { model.airDrop(urls: model.shelf) }.help("Отправить всё по AirDrop")
                        IconButton(systemName: "trash", size: 11) { model.clearShelf() }.help("Очистить полку")
                    }
                }
            }
            .foregroundStyle(.white.opacity(0.55))
            .frame(width: model.shelf.isEmpty ? nil : 150)
            .frame(maxWidth: model.shelf.isEmpty ? .infinity : nil, maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])))
            if settings.beatmaker { IdeaCard().frame(width: 138) }
            if model.shelf.count > (settings.beatmaker ? 3 : 4) {
                ScrollViewReader { proxy in
                    HScroll { HStack(spacing: 10) { items.frame(width: 138) } }
                        .onChange(of: model.shelf) { old, new in
                            // Something new has come: show it, even if the row was scrolled away.
                            guard let first = new.first, first != old.first, new.count >= old.count else { return }
                            withAnimation(IslandModel.spring) { proxy.scrollTo(first, anchor: .leading) }
                        }
                }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else {
                items
            }
        }
    }

    private var items: some View {
        ForEach(model.shelf, id: \.self) { url in
            ShelfItem(model: model, url: url).transition(.scale(0.8).combined(with: .opacity))
        }
    }
}

/// A file: its preview and name; what can be done with it appears under the pointer.
struct ShelfItem: View {
    @ObservedObject var model: IslandModel
    let url: URL
    @State private var hover: Bool
    @State private var busy = false
    @State private var problem: String?
    /// The tools gave way to the formats.
    @State private var choosing: Bool
    /// Set for sounds: they get a waveform, tempo and key instead of an icon.
    @State private var sound: AudioFacts?
    /// Set for MIDI files: their notes.
    @State private var melody: MelodyFacts?
    @ObservedObject private var settings = AppSettings.shared
    /// The tools cover the waveform only when asked for.
    @State private var tools = false
    @ObservedObject private var player = ShelfPlayer.shared

    init(model: IslandModel, url: URL, hover: Bool = false, choosing: Bool = false) {
        self.model = model
        self.url = url
        _hover = State(initialValue: hover)
        _choosing = State(initialValue: choosing)
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06))
                if let sound {
                    playable(length: sound.length) { SoundPreview(url: url, facts: sound, hover: hover) }
                } else if let melody {
                    playable(length: melody.midi.beats * 60 / melody.midi.tempo) { NotesPreview(url: url, midi: melody.midi, hover: hover) }
                } else {
                    FileThumbnailView(url: url, side: 84)
                }
                if (hover && ((sound == nil && melody == nil) || tools)) || busy || problem != nil { actions.transition(.opacity) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(spacing: 1) {
                Text(url.lastPathComponent).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                if settings.beatmaker, let line = sound?.line ?? melody?.line { Text(line).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            }
            .padding(.horizontal, 4)
        }
        .task(id: settings.beatmaker) {
            if ShelfAudio.isMIDI(url) {
                melody = settings.beatmaker ? ShelfAudio.midi(url).map(MelodyFacts.init) : nil
                return
            }
            guard ShelfAudio.isAudio(url) else { return }
            let facts = await ShelfAudio.facts(url, study: settings.beatmaker)
            if !Task.isCancelled, let facts { withAnimation(.easeOut(duration: 0.2)) { sound = facts } }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
        .contentShape(Rectangle())
        .scaleEffect(hover && !IslandModel.reduceMotion ? 1.01 : 1)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h; if !h { problem = nil; choosing = false; tools = false } } }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .onDrag {
            player.stop()
            model.beginDragOut()
            // As a link to the file: handed over as contents, it lands in Finder as "PDF-документ.pdf".
            return NSItemProvider(object: url as NSURL)
        }
        .contextMenu {
            Button("Открыть") { NSWorkspace.shared.open(url) }
            Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            if !formats.isEmpty {
                Menu("Конвертировать в") { ForEach(formats, id: \.self) { f in Button(f.title) { convert(f) } } }
            }
            if settings.beatmaker, sound != nil { Button("Сделать MIDI из мелодии") { makeNotes() } }
            if settings.beatmaker, sound != nil { Button("Подогнать под \(beatTarget)") { fitToBeat() } }
            if let melody, let key = melody.key, melody.strays > 0, url.path.hasPrefix(IdeaRecorder.folder.path) { Button("Подтянуть ноты в \(key.name)") { tune(melody, key) } }
            ForEach(ShelfTool.available(for: url), id: \.self) { tool in Button(tool.title) { run(tool) } }
            Button("Отправить по AirDrop") { model.airDrop(urls: [url]) }
            Divider()
            Button("Убрать с полки") { model.removeFromShelf(url) }
        }
        .help(sound?.keyIsGuess == true && sound?.key != nil ? "\(url.path)\nТональность на слух, может быть соседняя" : url.path)
    }

    private func playable<P: View>(length: Double, @ViewBuilder preview: () -> P) -> some View {
        let playing = player.url == url
        return VStack(spacing: 0) {
            preview().padding(.horizontal, 8).padding(.top, 8)
            HStack(spacing: 0) {
                IconButton(systemName: playing ? "stop.fill" : "play.fill", size: 11) { player.toggle(url) }
                    .accessibilityLabel(playing ? "Остановить" : "Послушать")
                Spacer(minLength: 0)
                Text(AudioFacts.clock(length)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 0)
                IconButton(systemName: "ellipsis", size: 11) { withAnimation(.easeOut(duration: 0.15)) { tools = true } }
                    .accessibilityLabel("Что сделать с файлом")
            }
            .foregroundStyle(.white.opacity(0.8))
            .opacity(hover || playing ? 1 : 0.55)
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
        }
    }

    @ViewBuilder private var actions: some View {
        ZStack {
            Color(hex: "#0E0F12")
            if busy {
                SpinnerView(color: .white).frame(width: 20, height: 20)
            } else if let problem {
                Text(problem).font(.system(size: 11.5)).foregroundStyle(IslandColor.yellow).multilineTextAlignment(.center).padding(6)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                    if choosing {
                        ForEach(formats, id: \.self) { f in button(f.title) { convert(f) } }
                        button("Назад") { withAnimation(.easeOut(duration: 0.15)) { choosing = false } }
                    } else {
                        if !formats.isEmpty {
                            button("Формат") { withAnimation(.easeOut(duration: 0.15)) { choosing = true } }
                                .accessibilityLabel("Конвертировать в другой формат")
                        }
                        if settings.beatmaker, sound != nil {
                            button("Ноты") { makeNotes() }.help("MIDI из мелодии, по одной ноте")
                            button("Под бит") { fitToBeat() }
                                .help("Копия в \(beatTarget): темп и тональность бита берутся из «Напеть»")
                        }
                        if let melody, let key = melody.key, melody.strays > 0, url.path.hasPrefix(IdeaRecorder.folder.path) {
                            button("В \(key.name)") { tune(melody, key) }.help("Подтянуть ноты в тональность")
                        }
                        ForEach(ShelfTool.available(for: url), id: \.self) { tool in button(tool.title) { run(tool) } }
                        button("AirDrop") { model.airDrop(urls: [url]) }
                        button("Убрать") { model.removeFromShelf(url) }
                    }
                }
                .padding(6)
            }
        }
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 3)
                .frame(maxWidth: .infinity, minHeight: 27)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(SoftButtonStyle(corner: 8))
    }

    private var formats: [ConvertFormat] { ConvertFormat.available(extension: url.pathExtension) }

    /// "150 BPM, Am": the beat being made, as set on the hum card.
    private var beatTarget: String {
        ["\(settings.ideaTempo) BPM", settings.ideaKey?.name].compactMap { $0 }.joined(separator: ", ")
    }

    private func fitToBeat() {
        let tempo = Double(settings.ideaTempo), key = settings.ideaKey
        work { try await SampleStretch.fit(url, toTempo: tempo, toKey: key) }
    }

    private func makeNotes() {
        let tempo = sound?.tempo ?? Double(settings.ideaTempo)
        work { try await ShelfAudio.notes(of: url, tempo: tempo) }
    }

    /// In the same file: the sung version can be made again from the sound.
    private func tune(_ facts: MelodyFacts, _ key: AudioAnalysis.Key) {
        var midi = facts.midi
        midi.notes = Melody.inKey(midi.notes, key)
        player.stop()
        guard (try? midi.data.write(to: url)) != nil else { return problem = "Не получилось" }
        withAnimation(.easeOut(duration: 0.15)) { melody = MelodyFacts(midi); tools = false }
    }

    private func run(_ tool: ShelfTool) { work { try await tool.run(url) } }

    private func convert(_ format: ConvertFormat) {
        Usage.track(.shelfConverted)
        work { try await ShelfConverter.convert(url, to: format) }
    }

    /// Spins until the new file is ready and puts it on the shelf.
    private func work(_ job: @escaping () async throws -> URL) {
        guard !busy else { return }
        busy = true
        choosing = false
        Task { @MainActor in
            defer { busy = false }
            do { model.addToShelf(urls: [try await job()]) } catch {
                debugLog("shelf: \(url.pathExtension) failed: \(error)")
                problem = (error as? ShelfTool.Failure)?.errorDescription ?? (error as? SampleStretch.Failure)?.errorDescription ?? "Не получилось"
            }
        }
    }
}

// MARK: - Tools

struct ToolsTab: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var home = SmartHomeController.shared

    var body: some View {
        HStack(spacing: 10) {
            card("Пипетка", trailing: model.colorHistory.first) {
                if model.colorHistory.isEmpty {
                    note("Возьми цвет с экрана, он скопируется и останется здесь")
                } else {
                    HStack(spacing: 6) {
                        ForEach(model.colorHistory.prefix(5), id: \.self) { ColorSwatch(model: model, hex: $0).frame(maxWidth: 52) }
                        Spacer(minLength: 0)
                    }
                }
            } button: {
                CardButton(title: "Взять цвет") { model.pickColor() }
            }

            card("Дом", trailing: nil) {
                if lamps.isEmpty {
                    note(home.loggedIn ? (home.error ?? (home.loading ? "Загружаю лампы…" : "Ламп не нашлось")) : "Подключи Умный дом Яндекса, чтобы включать лампы отсюда")
                } else {
                    VStack(spacing: 2) { ForEach(lamps) { lamp in LampSwitch(home: home, lamp: lamp) } }
                }
            } button: {
                CardButton(title: home.loggedIn ? "План квартиры" : "Подключить") { model.openHome() }
            }

            card("Чистка", trailing: nil) {
                note("Протри экран и клавиатуру, нажатия не сработают. Выход: удерживай Esc")
            } button: {
                CardButton(title: "Начать", primary: true) { model.startCleaning() }
            }
            .contextMenu {
                ForEach(CleaningMode.durations, id: \.self) { d in
                    Button(d < 60 ? "Чистка на \(Int(d)) с" : "Чистка на \(Int(d / 60)) мин") { model.startCleaning(duration: d) }
                }
                Divider()
                if CleaningMode.shared.blocksMediaKeys {
                    Text("Клавиши яркости и громкости тоже блокируются")
                } else {
                    Button("Блокировать и клавиши яркости/громкости…") { CleaningMode.requestMediaKeyBlocking() }
                }
            }
        }
        .onAppear { home.refresh(quiet: !home.snapshot.lamps.isEmpty) }
    }

    private var lamps: [HomeLamp] { Array(home.snapshot.lamps.prefix(2)) }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65)).lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card<C: View, B: View>(_ title: String, trailing: String?, @ViewBuilder content: () -> C, @ViewBuilder button: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                if let trailing { Text(trailing).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.7)) }
            }
            Spacer(minLength: 0)
            content()
            Spacer(minLength: 0)
            button()
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }
}

private struct LampSwitch: View {
    @ObservedObject var home: SmartHomeController
    let lamp: HomeLamp

    var body: some View {
        let on = lamp.isOn ?? false
        Button { home.toggle(lamp.id) } label: {
            HStack {
                Text(lamp.name).font(.system(size: 13)).lineLimit(1).foregroundStyle(.white.opacity(on ? 1 : 0.65))
                Spacer()
                IslandSwitch(isOn: on)
            }
            .padding(.horizontal, 4)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 8, scale: 1.015))
        .animation(.easeOut(duration: 0.18), value: on)
        .accessibilityLabel(lamp.name)
        .accessibilityValue(on ? "включена" : "выключена")
    }
}

private struct ColorSwatch: View {
    @ObservedObject var model: IslandModel
    let hex: String
    @State private var copied = false

    var body: some View {
        Button { copy(hex) } label: {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(hex: hex))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .overlay {
                    if copied {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(hex: hex).isLight ? .black : .white)
                    }
                }
                .frame(height: 38)
        }
        .buttonStyle(SoftButtonStyle(corner: 11, scale: 1.05))
        .contextMenu {
            Button("Копировать HEX  \(hex)") { copy(hex) }
            Button("Копировать rgb(…)") { copy(Color.cssRGB(hex)) }
            Button("Копировать Color(red:…)") { copy(Color.swiftUI(hex)) }
            Divider()
            Button("Удалить") { model.removeColor(hex) }
            Button("Очистить историю") { model.clearColors() }
        }
        .help("Скопировать \(hex)")
        .accessibilityLabel("Скопировать \(hex)")
    }

    private func copy(_ text: String) {
        model.copyColor(text)
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            withAnimation(.easeOut(duration: 0.2)) { copied = false }
        }
    }
}

struct ColorPeekView: View {
    @ObservedObject var model: IslandModel
    let hex: String

    var body: some View {
        AlertEars(model: model) {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: hex)).frame(width: 18, height: 18)
        } right: {
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(IslandColor.green)
        }
    }
}

extension Color {
    /// "#RRGGBB" → Color (sRGB).
    init(hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }

    private static func components(_ hex: String) -> (Int, Int, Int) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
    }

    static func cssRGB(_ hex: String) -> String {
        let (r, g, b) = components(hex)
        return "rgb(\(r), \(g), \(b))"
    }

    static func swiftUI(_ hex: String) -> String {
        let (r, g, b) = components(hex)
        let f = { (x: Int) in String(format: "%.3f", Double(x) / 255) }
        return "Color(red: \(f(r)), green: \(f(g)), blue: \(f(b)))"
    }

    /// Perceived brightness, to pick a readable checkmark color on top of the swatch.
    var isLight: Bool {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6
    }
}

// MARK: - Device peek

struct DevicePeekView: View {
    @ObservedObject var model: IslandModel
    let event: DeviceEvent

    var body: some View {
        AlertEars(model: model) {
            Image(systemName: event.symbol).font(.system(size: 15)).opacity(event.connected ? 1 : 0.45)
        } right: {
            if !event.connected {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.45))
            } else if let battery = event.battery {
                Text("\(battery)%").font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundStyle(battery <= 20 ? IslandColor.red : .white)
            } else {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(IslandColor.green)
            }
        }
    }
}

// MARK: - Spotify playlist

struct PlaylistPanel: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(model.playlist?.title ?? "Плейлист")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let n = model.playlist?.tracks.count, n > 0 {
                    Text("\(n)").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                if model.playlistLoading {
                    ProgressView().controlSize(.mini)
                } else if model.spotifyLoggedIn || !isSpotify {
                    IconButton(systemName: "arrow.clockwise", size: 10) { model.loadPlaylist() }
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)

            content
        }
        .padding(.top, 8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))
    }

    /// Spotify needs a Client ID and login; Apple Music works straight through AppleScript.
    private var isSpotify: Bool { model.nowPlaying?.source != .music }

    @ViewBuilder private var content: some View {
        if isSpotify && !model.spotifyHasClientID {
            Placeholder(text: "Укажи Spotify Client ID: правый клик по острову → «Spotify Client ID…»") {
                PillButton(title: "Указать") { SpotifySettings.askClientID(model: model) }
            }
        } else if isSpotify && !model.spotifyLoggedIn {
            Placeholder(text: "Войди в Spotify, чтобы видеть треки плейлиста") {
                PillButton(title: "Войти в Spotify") { model.spotifyLogin() }
            }
        } else if let error = model.playlistError {
            Placeholder(text: error) {
                PillButton(title: "Повторить") { model.loadPlaylist() }
            }
        } else if let list = model.playlist {
            TrackList(model: model, tracks: list.tracks)
        } else {
            Spacer()
        }
    }
}

private struct Placeholder<Action: View>: View {
    let text: String
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 10) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            action
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TrackList: View {
    @ObservedObject var model: IslandModel
    let tracks: [PlaylistTrack]

    private var currentID: String? {
        guard let np = model.nowPlaying,
              let i = IslandModel.index(of: np.trackURI, name: np.title, in: tracks) else { return nil }
        return tracks[i].id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 2) {
                    ForEach(tracks) { track in
                        TrackRow(model: model, track: track,
                                 isCurrent: track.id == currentID,
                                 isPending: track.id == model.skipTargetID && track.id != currentID,
                                 isPlaying: model.nowPlaying?.isPlaying ?? false) { model.play(track) }
                            .id(track.id)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 6)
            }
            .onAppear { if let id = currentID { proxy.scrollTo(id, anchor: .center) } }
            .onChange(of: currentID) { _, id in
                guard let id else { return }
                withAnimation(.spring(duration: 0.4, bounce: 0.1)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }
}

/// Cover of a row of Apple Music's playlist, asked for only when the row stays on screen.
private struct MusicCover: View {
    let model: IslandModel
    let track: PlaylistTrack
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ArtworkPlaceholder(corner: 6)
            }
        }
        .task(id: track.id) {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            image = await model.musicCover(for: track)
        }
    }
}

struct TrackRow: View {
    let model: IslandModel
    let track: PlaylistTrack
    let isCurrent: Bool
    let isPending: Bool
    let isPlaying: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if track.uri.hasPrefix("music:") {
                        MusicCover(model: model, track: track)
                    } else {
                        AsyncImage(url: track.imageURL) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            ArtworkPlaceholder(corner: 6)
                        }
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.name)
                        .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if isCurrent {
                    EqualizerView(isPlaying: isPlaying, tint: .white).frame(width: 14, height: 11)
                } else if isPending {
                    ProgressView().controlSize(.mini)
                } else {
                    Text(Self.format(track.duration))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.white.opacity(isCurrent ? 0.12 : (isPending ? 0.09 : (hover ? 0.07 : 0)))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    private static func format(_ t: Double) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

@MainActor
enum SpotifySettings {
    static func askClientID(model: IslandModel) {
        model.setHovering(false)   // the open island would float over the dialog
        let alert = NSAlert()
        alert.messageText = "Spotify Client ID"
        alert.informativeText = "Создай приложение на developer.spotify.com/dashboard с Redirect URI \(SpotifyWeb.redirectURI) и вставь сюда его Client ID."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = model.spotify.clientID ?? ""
        field.placeholderString = "Client ID"
        alert.accessoryView = field
        alert.addButton(withTitle: "Сохранить")
        alert.addButton(withTitle: "Отмена")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            model.setSpotifyClientID(field.stringValue)
        }
    }
}

// MARK: - Small components

/// Horizontal scroll row. In snapshot mode it renders as a plain row, because ImageRenderer
/// can't draw scroll view contents.
struct HScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if Snapshots.active {
            HStack(spacing: 0) { content }
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
        } else {
            ScrollView(.horizontal, showsIndicators: false) { content }
        }
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ArtworkPlaceholder(corner: corner)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// A cover that turns over when the next one arrives; until then the old one stays.
struct FlipCover: View {
    let image: NSImage?
    let size: CGFloat
    let corner: CGFloat
    var back = false
    @State private var shown: NSImage?
    @State private var angle = 0.0

    init(image: NSImage?, size: CGFloat, corner: CGFloat, back: Bool = false) {
        self.image = image
        self.size = size
        self.corner = corner
        self.back = back
        _shown = State(initialValue: image)
    }

    var body: some View {
        ArtworkView(image: shown, size: size, corner: corner)
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .task(id: image.map(ObjectIdentifier.init)) {
                guard image !== shown else { return }
                // No cover yet: it is probably loading, so the placeholder waits.
                if image == nil { try? await Task.sleep(for: .seconds(2)) }
                guard !Task.isCancelled else { return }
                await turn(to: image)
            }
    }

    private func turn(to new: NSImage?) async {
        guard !IslandModel.reduceMotion, !Snapshots.active else { shown = new; return }
        let edge = back ? 90.0 : -90
        withAnimation(.easeIn(duration: 0.16)) { angle = edge }
        try? await Task.sleep(for: .seconds(0.16))
        shown = new
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { angle = -edge }
        // Even if another track came meanwhile the cover must not stay edge-on.
        withAnimation(.spring(duration: 0.4, bounce: 0.3)) { angle = 0 }
    }
}

/// Bouncing bars animated by Core Animation: the system render server drives them,
/// so the app does no per-frame work at all while music plays.
struct EqualizerView: NSViewRepresentable {
    let isPlaying: Bool
    let tint: Color

    func makeNSView(context: Context) -> EqualizerNSView { EqualizerNSView() }

    func updateNSView(_ view: EqualizerNSView, context: Context) {
        view.update(color: NSColor(tint).cgColor, playing: isPlaying)
    }
}

final class EqualizerNSView: NSView {
    private var bars: [CALayer] = []
    private var playing: Bool?
    // Each bar gets its own rhythm so the motion looks organic rather than in lockstep.
    private static let rhythms: [(values: [CGFloat], duration: Double)] = [
        ([0.35, 0.9, 0.5, 1.0, 0.4, 0.75, 0.35], 1.3),
        ([0.8, 0.4, 1.0, 0.55, 0.9, 0.3, 0.8], 1.1),
        ([0.5, 1.0, 0.35, 0.8, 0.45, 0.95, 0.5], 1.45),
        ([0.9, 0.45, 0.7, 0.3, 1.0, 0.6, 0.9], 1.2),
    ]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for _ in Self.rhythms.indices {
            let bar = CALayer()
            layer?.addSublayer(bar)
            bars.append(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let n = CGFloat(bars.count)
        let gap = bounds.width * 0.12
        let w = (bounds.width - gap * (n - 1)) / n
        for (i, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: w, height: bounds.height)
            bar.position = CGPoint(x: CGFloat(i) * (w + gap) + w / 2, y: bounds.midY)
            bar.cornerRadius = w / 2
        }
        CATransaction.commit()
    }

    func update(color: CGColor, playing: Bool) {
        bars.forEach { $0.backgroundColor = color }
        guard playing != self.playing else { return }
        self.playing = playing
        // Reduce motion: still bars of different heights instead of bouncing ones.
        if playing && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (i, bar) in bars.enumerated() {
                bar.removeAllAnimations()
                bar.transform = CATransform3DMakeScale(1, [0.6, 1, 0.75, 0.9][i % 4], 1)
            }
            return
        }
        for (i, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            if playing {
                let r = Self.rhythms[i]
                let anim = CAKeyframeAnimation(keyPath: "transform.scale.y")
                anim.values = r.values
                anim.duration = r.duration
                anim.calculationMode = .cubic
                anim.repeatCount = .infinity
                bar.add(anim, forKey: "bounce")
            } else {
                bar.transform = CATransform3DMakeScale(1, 0.2, 1)
            }
        }
        if playing { bars.forEach { $0.transform = CATransform3DIdentity } }
    }
}

struct IconButton: View {
    let systemName: String
    let size: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .frame(width: size + 14, height: size + 10)
                .background(Circle().fill(.white.opacity(hover ? 0.08 : 0)))
                .scaleEffect(hover ? 1.05 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(duration: 0.25, bounce: 0.4)) { hover = h } }
    }
}

/// Media control in the style of macOS Control Center's Now Playing: filled glyphs, a soft rounded
/// highlight on hover, dimming on press; toggles get a filled circle when on.
/// "⇄ YouTube": shows the other player that has something loaded (Spotify and a video at once).
struct SourceSwitchButton: View {
    let target: MediaSource
    let action: () -> Void
    @State private var hover = false

    private var title: String {
        switch target {
        case .spotify: return "Spotify"
        case .music: return "Музыка"
        case .youtube: return "Видео"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 8, weight: .bold))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(.white.opacity(hover ? 0.95 : 0.6))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(.white.opacity(hover ? 0.18 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Показать \(title)")
        .accessibilityLabel("Переключить на \(title)")
    }
}

struct MacMediaButton: View {
    let systemName: String
    let size: CGFloat
    var isOn = false
    var secondary = false
    var tint = Color.white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: secondary ? .semibold : .regular))
                .frame(width: size + 16, height: size + 12)
        }
        .buttonStyle(MacMediaButtonStyle(isOn: isOn, secondary: secondary, tint: tint))
    }
}

/// Switched on: the icon takes the accent and gets a small dot under it, no fill.
struct MacMediaButtonStyle: ButtonStyle {
    var isOn = false
    var secondary = false
    var tint = Color.white

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, isOn: isOn, secondary: secondary, tint: tint)
    }

    private struct Face: View {
        let configuration: Configuration
        let isOn: Bool
        let secondary: Bool
        let tint: Color
        @State private var hover = false

        var body: some View {
            configuration.label
                .foregroundStyle(isOn ? tint : Color.white.opacity(secondary ? 0.6 : 0.95))
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(.white.opacity(configuration.isPressed ? 0.18 : hover ? 0.08 : 0))
                }
                .overlay(alignment: .bottom) {
                    Circle().fill(tint).frame(width: 3, height: 3)
                        .scaleEffect(isOn ? 1 : 0.01)
                        .opacity(isOn ? 1 : 0)
                }
                .opacity(configuration.isPressed ? 0.65 : 1)
                .scaleEffect(hover && !IslandModel.reduceMotion ? 1.05 : 1)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
                .animation(.easeOut(duration: 0.18), value: isOn)
                .animation(.easeOut(duration: 0.12), value: hover)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}

struct PillButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(.white.opacity(hover ? 0.08 : 0)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Sends the Mac's sound to the Yandex speaker and back (shown once a speaker is paired).
struct SpeakerButton: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var link = SpeakerLink.shared
    var size: CGFloat = 13
    var macStyle = false
    var tint = Color.white

    var body: some View {
        if link.isAvailable {
            let active = link.isActive
            Group {
                if link.isBusy {
                    ProgressView().controlSize(.mini).frame(width: size + 6, height: size + 6)
                } else if macStyle {
                    MacMediaButton(systemName: "hifispeaker.fill", size: size, isOn: active, secondary: true, tint: tint) { model.toggleSpeaker() }
                } else {
                    IconButton(systemName: active ? "hifispeaker.fill" : "hifispeaker", size: size) { model.toggleSpeaker() }
                        .foregroundStyle(active ? Color.white : Color.white.opacity(0.55))
                }
            }
            .help(help(active: active))
            .accessibilityLabel(active ? "Вернуть звук на Mac" : "Звук на Станцию")
        }
    }

    private func help(active: Bool) -> String {
        switch link.phase {
        case .working(let text): return text
        case .failed(let text) where !active: return text
        default: return active ? "Звук играет на Станции — нажми, чтобы вернуть на Mac" : "Включить Bluetooth на Станции и играть звук через неё"
        }
    }
}
