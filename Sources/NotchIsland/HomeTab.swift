import AppKit
import NotchIslandCore
import SwiftUI

/// Home: the music when it plays, the agents while they work, otherwise limits and recent sessions.
/// The pet is always on the right.
struct HomeTab: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var claude: ClaudeMonitor
    @ObservedObject private var history = AgentHistoryStore.shared
    /// Agents connected in Settings; read when Home appears, not on every redraw.
    @State private var connected = Set(CodingAgent.allCases.filter(AgentHooks.isInstalled))

    var body: some View {
        HStack(spacing: 10) {
            if let card = model.agentCard {
                switch card {
                case .limits(let agent):
                    LimitsCard(agent: agent, limit: history.limits[agent], read: history.limitsRead[agent],
                               back: { show(nil) }, sessions: { show(.sessions(agent)) })
                case .sessions(let agent):
                    RecentCard(model: model, agent: agent, rows: Array(AgentRow.all(history, claude, agent: agent).prefix(3))) {
                        show(.limits(agent))
                    }
                }
            } else if model.homeShowsMusic || model.mediaProblem != nil {
                if let np = model.nowPlaying { MusicCard(model: model, np: np) } else { MediaProblemCard(model: model) }
            } else if claude.isAnyWorking || claude.isAnyWaiting {
                let rows = AgentRow.all(history, claude).filter { $0.status == .working || $0.status == .waiting }.prefix(3)
                VStack(spacing: 2) { ForEach(Array(rows)) { AgentRowView(row: $0) } }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .islandCard()
            } else {
                ForEach(shownAgents) { agent in
                    LimitTile(agent: agent, limit: history.limits[agent], latest: history.sessions[agent]?.first) {
                        show(.limits(agent))
                    }
                }
            }
            PetTile(model: model, claude: claude)
                .frame(width: 222)
        }
        .onAppear { connected = Set(CodingAgent.allCases.filter(AgentHooks.isInstalled)) }
        // Closing the island or leaving Home goes back to the usual Home.
        .onDisappear { model.agentCard = nil }
    }

    private func show(_ card: IslandModel.AgentCard?) {
        withAnimation(IslandModel.spring) { model.agentCard = card }
    }

    /// Only the AIs the person uses: connected ones; with none connected, those that left any trace.
    private var shownAgents: [CodingAgent] {
        let all = CodingAgent.allCases
        let used = all.filter(connected.contains)
        if !used.isEmpty { return used }
        let seen = all.filter { history.limits[$0] != nil || history.sessions[$0]?.isEmpty == false }
        return seen.isEmpty ? all : seen
    }
}

// MARK: - Limits

extension CodingAgent {
    /// What is left, like a fuel gauge: a full arc is a fresh limit. The same for both AIs, so the small
    /// icons read alike (Codex itself counts this way, Claude the other).
    func shown(_ used: Int) -> Int { 100 - used }
    var shownWord: String { "осталось" }
}

/// One AI: how much of its tightest limit is used. A click lists its recent sessions.
private struct LimitTile: View {
    let agent: CodingAgent
    let limit: AgentLimit?
    let latest: RecentSession?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    AgentIcon(agent: agent, size: 22)
                    Text(agent == .claude ? "Claude" : agent.name).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
                if let limit {
                    (Text("\(agent.shown(limit.usedPercent))").font(.system(size: 34, weight: .semibold))
                        + Text("%").font(.system(size: 18, weight: .semibold)).foregroundColor(.white.opacity(0.6)))
                        .monospacedDigit()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.14))
                            Capsule().fill(limit.isAlmostOut ? IslandColor.red : .white)
                                .frame(width: max(4, geo.size.width * Double(agent.shown(limit.usedPercent)) / 100))
                        }
                    }
                    .frame(height: 4)
                    .padding(.top, 10)
                    Text([limit.isOut ? "закончился" : agent.shownWord, limit.resetText(now: Date())].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                        .padding(.top, 8)
                } else if let latest {
                    // No limit is known for this one: show what was done last instead of an invented number.
                    Text(latest.title).font(.system(size: 15, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 7) {
                        Circle().fill(latest.status.color).frame(width: 7, height: 7)
                        Text("\(latest.status.title) · \(AgentHistoryParser.ago(latest.updatedAt, now: Date()))")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                    }
                    .padding(.top, 8)
                } else {
                    Text("Сессий пока нет").font(.system(size: 13)).foregroundStyle(.white.opacity(0.62))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .islandCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 22, scale: 1.015))
        .accessibilityLabel("\(agent.name): недавние сессии")
    }
}

/// One AI's limits up close: every window, who used the week, when it was read. Sessions are one click away.
private struct LimitsCard: View {
    let agent: CodingAgent
    let limit: AgentLimit?
    let read: Date?
    let back: () -> Void
    let sessions: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityLabel("Назад")
                AgentIcon(agent: agent, size: 20)
                Text(agent == .claude ? "Claude" : agent.name).font(.system(size: 13, weight: .semibold))
                if let plan = limit?.plan {
                    Text(plan).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 7).frame(height: 18).background(.white.opacity(0.1), in: Capsule())
                }
                Spacer()
                Button(action: sessions) {
                    HStack(spacing: 4) {
                        Text("Недавние сессии")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 10).frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SoftButtonStyle())
            }
            .padding(.bottom, 6)
            if let limit, !limit.windows.isEmpty {
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 22) { ForEach(Array(limit.windows.prefix(3).enumerated()), id: \.offset) { column($0.element) } }
                    .padding(.horizontal, 6)
                Spacer(minLength: 8)
                footer(limit)
            } else {
                Spacer(minLength: 0)
                Text(limit == nil ? "Лимит пока неизвестен" : "\(agent.shownWord.capitalized) \(agent.shown(limit!.usedPercent))%")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.62)).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    private func column(_ w: LimitWindow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(w.title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
            (Text("\(agent.shown(w.usedPercent))").font(.system(size: 28, weight: .semibold))
                + Text("%").font(.system(size: 15, weight: .semibold)).foregroundColor(.white.opacity(0.6)))
                .monospacedDigit().padding(.top, 2)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(w.usedPercent >= 90 ? IslandColor.red : .white)
                        .frame(width: max(4, geo.size.width * Double(agent.shown(w.usedPercent)) / 100))
                }
            }
            .frame(height: 4)
            .padding(.top, 6)
            Text([agent.shownWord, AgentLimit(usedPercent: w.usedPercent, resetsAt: w.resetsAt).resetText(now: Date())]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).padding(.top, 7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func footer(_ limit: AgentLimit) -> some View {
        let shares = limit.weekShares.prefix(3).map { "\($0.name) \($0.percent)%" }
        let when = read.map { "обновлено " + (Date().timeIntervalSince($0) < 60 ? "только что" : AgentHistoryParser.ago($0, now: Date()) + " назад") }
        return Text(([shares.isEmpty ? nil : "Неделя: " + shares.joined(separator: " · "), when].compactMap { $0 }).joined(separator: "   "))
            .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).padding(.horizontal, 6)
    }
}

private struct RecentCard: View {
    @ObservedObject var model: IslandModel
    let agent: CodingAgent
    let rows: [AgentRow]
    let back: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(SoftButtonStyle())
                .accessibilityLabel("Назад к лимитам")
                AgentIcon(agent: agent, size: 20)
                Text(agent == .claude ? "Claude" : agent.name).font(.system(size: 13, weight: .semibold))
                Spacer()
                small("Все") { model.agentFilter = agent; model.selectTab(.agents) }
                small("+ Новая") { AgentHistoryStore.openNew(agent) }
            }
            if rows.isEmpty {
                Text("Сессий пока нет").font(.system(size: 13)).foregroundStyle(.white.opacity(0.62)).frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 0) { ForEach(rows) { AgentRowView(row: $0, showsIcon: false) } }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    private func small(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 10).frame(height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle())
    }
}

/// The limits at the bottom left while Home is busy with something else: an arc around each icon.
struct LimitArcs: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var history = AgentHistoryStore.shared

    var body: some View {
        HStack(spacing: 4) {
            ForEach(CodingAgent.allCases) { agent in
                if let limit = history.limits[agent] {
                    Button {
                        withAnimation(IslandModel.spring) {
                            model.agentCard = .limits(agent)
                            model.selectTab(.music)
                        }
                    } label: {
                        ZStack {
                            arc(1).stroke(.white.opacity(0.18), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            arc(Double(agent.shown(limit.usedPercent)) / 100)
                                .stroke(limit.isAlmostOut ? IslandColor.red : .white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            AgentIcon(agent: agent, size: 15)
                        }
                        .padding(3)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SoftButtonStyle(corner: 17, scale: 1.06))
                    .help("\(agent.name): \(agent.shownWord) \(agent.shown(limit.usedPercent))% лимита")
                    .accessibilityLabel("\(agent.name): \(agent.shownWord) \(agent.shown(limit.usedPercent))% лимита")
                }
            }
        }
    }

    /// 240° open at the bottom.
    private func arc(_ share: Double) -> some Shape {
        Circle().trim(from: 0, to: max(0.001, share) * 2 / 3).rotation(.degrees(150))
    }
}

// MARK: - Pet

struct PetTile: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var claude: ClaudeMonitor

    var body: some View {
        VStack(spacing: 12) {
            InteractivePet(mood: mood, size: 50, workers: claude.workingAgents)
            .frame(height: 70)
            if quiet {
                HStack(spacing: 6) {
                    if let np = model.nowPlaying {
                        pill("Продолжить") { model.perform(.playPause) }.help("\(np.title) · \(np.artist)")
                    } else {
                        pill("Spotify") { open("com.spotify.client") }
                        pill("Музыка") { open("com.apple.Music") }
                    }
                }
            } else {
                Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2).multilineTextAlignment(.center).padding(.horizontal, 12)
                    .contentTransition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard(IslandColor.petCard)
    }

    private var quiet: Bool { !model.homeShowsMusic && !claude.isAnyWorking && !claude.isAnyWaiting }

    private var mood: PetMood {
        quiet ? .idle : model.homeShowsMusic ? model.restingPetMood : model.petMood
    }

    private var text: String {
        if claude.isAnyWaiting, let s = claude.leadingSession { return "\(model.agentTitle(s.id) ?? s.project) ждёт тебя" }
        if model.homeShowsMusic {
            guard model.nowPlaying?.isPlaying == true else { return "pet отдыхает" }
            return model.liked == true ? "<3" : "pet слушает с тобой"
        }
        return "pet думает"
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12)).padding(.horizontal, 14).frame(height: 32).background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(SoftButtonStyle(corner: 16))
    }

    private func open(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}

// MARK: - Music

/// The cover fills the card; everything on it takes its accent from the cover.
struct MusicCard: View {
    @ObservedObject var model: IslandModel
    let np: NowPlaying
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var home = SmartHomeController.shared
    /// The volume slider takes the progress bar's place until you leave it alone for a few seconds.
    @State private var showVolume = false
    @State private var volumeTouch = 0

    var body: some View {
        let accent = Color(model.coverPalette.accent)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(np.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text([np.artist, np.source == .youtube ? "Видео" : np.source == .music ? "Музыка" : "Spotify"]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    if settings.showLyrics, let line = lyricLine {
                        let translation = model.lyrics.translation
                        VStack(alignment: .leading, spacing: 1) {
                            Text(line).font(.system(size: 13)).foregroundStyle(Color(model.coverPalette.soft))
                                .lineLimit(translation == nil ? 2 : 1).minimumScaleFactor(translation == nil ? 1 : 0.8)
                            if let translation {
                                Text(translation).font(.system(size: 12)).foregroundStyle(Color(model.coverPalette.soft).opacity(0.7))
                                    .lineLimit(2).transition(.opacity)
                            }
                        }
                        .padding(.top, 6).id(line).transition(.opacity)
                    }
                }
                Spacer(minLength: 8)
                if let other = model.mediaSources.first(where: { $0 != np.source }) {
                    SourceSwitchButton(target: other) { model.switchMediaSource() }
                }
            }
            Spacer(minLength: 0)
            if showVolume, let volume = np.volume {
                VolumeRow(volume: volume, onChange: { model.setVolume($0); volumeTouch += 1 })
                    .transition(.opacity)
                    .task(id: volumeTouch) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { showVolume = false } }
                    }
            } else {
                ProgressRow(np: np, tint: accent) { model.seek(to: $0) }.transition(.opacity)
            }
            controls(accent).padding(.top, 8)
        }
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            GeometryReader { geo in
                ZStack {
                    IslandColor.card
                    if let image = model.artwork {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .id(ObjectIdentifier(image))
                            .transition(.opacity)
                    }
                    // Keeps white text readable on any cover.
                    LinearGradient(colors: [.black.opacity(0.78), .black.opacity(0.45), .black.opacity(0.2)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Says so when there are no words, so an empty place doesn't look broken.
    private var lyricLine: String? {
        switch model.lyrics.status {
        case .off: return nil
        case .loading: return "♪ Ищу текст…"
        case .found: return model.lyrics.line.map { "♪ " + $0 } ?? "♪"
        case .missing: return "Для этой песни текста нет"
        }
    }

    private func controls(_ accent: Color) -> some View {
        HStack(spacing: 4) {
            MacMediaButton(systemName: "backward.fill", size: 15) { model.perform(.previous) }
                .accessibilityLabel("Предыдущий трек")
            MacMediaButton(systemName: np.isPlaying ? "pause.fill" : "play.fill", size: 21) { model.perform(.playPause) }
                .accessibilityLabel(np.isPlaying ? "Пауза" : "Воспроизвести")
            MacMediaButton(systemName: "forward.fill", size: 15) { model.perform(.next) }
                .accessibilityLabel("Следующий трек")
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            HStack(spacing: 2) {
                if np.source != .youtube {
                    toggle("shuffle", on: np.isShuffling, np.isShuffling ? "Перемешивание включено" : "Перемешивание выключено") { model.toggleShuffle() }
                    toggle("list.bullet", on: model.showPlaylist, "Плейлист") { model.togglePlaylist() }
                }
                if let volume = np.volume {
                    toggle(VolumeRow.icon(for: volume), on: showVolume, "Громкость плеера") {
                        withAnimation(.easeOut(duration: 0.2)) { showVolume.toggle() }
                        volumeTouch += 1
                    }
                }
                SpeakerButton(model: model, size: 12, macStyle: true, tint: accent)
            }
        }
        .overlay(alignment: .trailing) {
            HStack(spacing: 2) {
                if np.source != .youtube {
                    LikeButton(model: model, size: 14)
                    toggle("quote.bubble", on: settings.showLyrics, settings.showLyrics ? "Убрать текст песни" : "Показывать текст песни") {
                        settings.showLyrics.toggle()
                    }
                    if settings.showLyrics, model.lyrics.translator.offer != .none { translateButton }
                }
                if home.loggedIn {
                    toggle("lightbulb.max", on: settings.coverLight,
                           settings.coverLight ? "Свет в цвет обложки: включён" : "Свет в комнате в цвет обложки (горящие лампы «Дома»)") {
                        settings.coverLight.toggle()
                    }
                }
                toggle("pip.enter", on: false, "Вынести плеер на рабочий стол") {
                    model.setHovering(false)
                    FloatingPlayer.shared.open(model: model)
                }
            }
        }
    }

    /// Only for songs that aren't in Russian. A language that isn't on this Mac yet is downloaded on a click.
    private var translateButton: some View {
        let ready = model.lyrics.translator.offer == .ready
        let on = ready && settings.translateLyrics
        return toggle("translate", on: on, on ? "Убрать перевод" : ready ? "Переводить текст песни" : "Скачать язык и переводить") {
            if ready { settings.translateLyrics.toggle() } else {
                settings.translateLyrics = true
                model.setHovering(false)
                model.lyrics.translator.download()
            }
        }
        .transition(.opacity)
    }

    private func toggle(_ symbol: String, on: Bool, _ title: String, _ action: @escaping () -> Void) -> some View {
        MacMediaButton(systemName: symbol, size: 12, isOn: on, secondary: true, tint: Color(model.coverPalette.accent), action: action)
            .help(title)
            .accessibilityLabel(title)
    }
}

struct LikeButton: View {
    @ObservedObject var model: IslandModel
    var size: CGFloat = 14

    var body: some View {
        let on = model.liked == true
        Button { model.toggleLike() } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(on ? Color(model.coverPalette.accent) : .white.opacity(0.75))
                .frame(width: size + 16, height: size + 12)
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 7, scale: 1.06))
        .help(on ? "Убрать из любимых" : "Нравится")
        .accessibilityLabel("Нравится")
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

private struct MediaProblemCard: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.mediaProblem {
            case .denied(let source)?:
                Text("Нет доступа к \(source == .spotify ? "Spotify" : "«Музыке»")").font(.system(size: 15, weight: .semibold))
                Text("Разреши NotchIsland управлять приложением: Конфиденциальность → Автоматизация.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                PillButton(title: "Открыть настройки") { model.openAutomationSettings() }
            case .unavailable(let source)?:
                Text("\(source == .spotify ? "Spotify" : "«Музыка»") не отвечает").font(.system(size: 15, weight: .semibold))
                Text("Остров попробует снова через минуту.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            case nil: EmptyView()
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .islandCard()
    }
}
