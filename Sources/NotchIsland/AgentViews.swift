import AppKit
import NotchIslandCore
import SwiftUI

// MARK: - Permission card (island opens by itself when Claude Code asks)

struct PermissionCardView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var claude: ClaudeMonitor
    let ask: PermissionAsk

    var body: some View {
        VStack(spacing: 0) {
            EarsLayout(notchWidth: model.notchSize.width, height: model.notchSize.height) {
                HStack(spacing: 8) {
                    PetFace(mood: .attention, size: 15)
                    Text(ask.project).font(.system(size: 12)).lineLimit(1)
                }
                .padding(.leading, IslandModel.inset - 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            } right: {
                Text(claude.permissions.count > 1 ? "ещё \(claude.permissions.count - 1)" : ask.agent.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, IslandModel.inset)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(ask.title).font(.system(size: 14))
                Text(ask.detail.isEmpty ? ask.toolName : ask.detail)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.08)))
                    .help(ask.detail)

                HStack(spacing: 8) {
                    Button("В терминале") { claude.answer(ask, .terminal) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help("Не отвечать здесь — \(ask.agent.name) спросит у себя, как обычно")
                    Spacer()
                    AnswerButton(title: "Запретить", style: .secondary) { claude.answer(ask, .deny) }
                    if !ask.suggestions.isEmpty {
                        AnswerButton(title: "Всегда", style: .secondary) { claude.answer(ask, .always) }
                            .help("Разрешить и больше не спрашивать для таких действий")
                    }
                    AnswerButton(title: "Разрешить", style: .primary) { claude.answer(ask, .allow) }
                }
            }
            .padding(.horizontal, IslandModel.inset)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
    }
}

private struct AnswerButton: View {
    enum Style { case primary, secondary }
    let title: String
    let style: Style
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(style == .primary ? Color.black : Color.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(style == .primary ? Color.white.opacity(hover ? 0.85 : 1) : Color.white.opacity(hover ? 0.08 : 0)))
                .overlay(Capsule().strokeBorder(.white.opacity(style == .primary ? 0 : 0.25), lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

// MARK: - Collapsed: the pet thinks beside the clock, or looks at you when an agent waits for an answer

struct AgentCompactView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var claude: ClaudeMonitor

    var body: some View {
        if model.nowPlaying?.isPlaying == true {
            CompactMusicView(model: model)
        } else {
            EarsLayout(notchWidth: model.notchSize.width, height: model.notchSize.height, ears: model.ears(for: .agent)) {
                EmptyView()
            } right: {
                HStack(spacing: 6) {
                    if model.showsPet {
                        PetView(mood: claude.isAnyWaiting ? .attention : .working, size: 17, gaze: model.petGaze,
                                accessories: model.petAccessories, extras: PetExtras(agents: model.petAgents, workers: model.claude.workingAgents))
                    } else {
                        Circle().fill(claude.isAnyWaiting ? IslandColor.yellow : IslandColor.cyan).frame(width: 8, height: 8)
                    }
                    if !claude.isAnyWaiting, let start = claude.leadingSession?.startedAt {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(formatElapsed(ctx.date.timeIntervalSince(start)))
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Peek ("готово" / "ждёт ответа")

struct AgentPeekView: View {
    @ObservedObject var model: IslandModel
    let peek: AgentPeek

    var body: some View {
        AlertEars(model: model) {
            AgentIcon(agent: peek.agent, size: 20)
        } right: {
            if peek.mood == .happy {
                AnimatedCheckmark(size: 20, animated: !Snapshots.active)
            } else {
                PetView(mood: .attention, size: 17)
            }
        }
    }
}

/// Hollow success check in the style of macOS Apple Pay: a thin ring draws itself clockwise from
/// the top, then the check is drawn inside, then the whole mark settles with a small bounce.
struct AnimatedCheckmark: View {
    var size: CGFloat = 20
    var animated = true
    @State private var ring: CGFloat = 0
    @State private var check: CGFloat = 0
    @State private var settle: CGFloat = 1

    var body: some View {
        let tint = IslandColor.green
        let line = max(1.5, size * 0.085)
        ZStack {
            Circle()
                .trim(from: 0, to: ring)
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            CheckShape()
                .trim(from: 0, to: check)
                .stroke(tint, style: StrokeStyle(lineWidth: line * 1.15, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.44, height: size * 0.33)
                .offset(y: size * 0.02)
        }
        .padding(line / 2)
        .frame(width: size, height: size)
        .scaleEffect(settle)
        .onAppear {
            guard animated else { ring = 1; check = 1; return }
            withAnimation(.easeInOut(duration: 0.45)) { ring = 1 }
            withAnimation(.easeOut(duration: 0.25).delay(0.38)) { check = 1 }
            // A tiny "thump" when the check lands.
            withAnimation(.easeOut(duration: 0.1).delay(0.6)) { settle = 1.12 }
            withAnimation(.spring(duration: 0.35, bounce: 0.5).delay(0.7)) { settle = 1 }
        }
    }
}

/// ✓ drawn as one stroke: short leg down, long leg up.
struct CheckShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY + r.height * 0.05))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

// MARK: - Agents tab

struct AgentsTab: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var claude: ClaudeMonitor
    @ObservedObject var tracker: DevTaskTracker
    @ObservedObject private var history = AgentHistoryStore.shared
    @State private var installed = AgentHooks.anyInstalled

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    filter("Все", nil)
                    filter("Claude", .claude)
                    filter("Codex", .codex)
                    Spacer()
                    // Without the hooks the list still works, but "работает" and permission requests come late or never.
                    if !installed {
                        Button { model.setHovering(false); UserDefaults.standard.set("agents", forKey: "settingsPane"); SettingsWindow.shared.show(model: model) } label: {
                            Text("Подключить уведомления").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 10).frame(height: 28)
                        }
                        .buttonStyle(SoftButtonStyle())
                    }
                }
                let rows = AgentRow.all(history, claude, agent: model.agentFilter)
                if rows.isEmpty && tracker.tasks.isEmpty {
                    Text("Запусти Claude Code или Codex, сессии появятся здесь")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list {
                        if model.agentFilter == nil {
                            // Builds and tests first: they're what you're waiting for.
                            ForEach(tracker.tasks) { t in DevTaskRow(tracker: tracker, task: t) }
                        }
                        ForEach(rows) { AgentRowView(row: $0) }
                    }
                }
            }
            .padding([.horizontal, .top], 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .islandCard()
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

            VStack(spacing: 12) {
                InteractivePet(mood: claude.mood, size: 50, workers: claude.workingAgents)
                .frame(height: 70)
                Text(petText).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                    .multilineTextAlignment(.center).padding(.horizontal, 12)
            }
            .frame(width: 222)
            .frame(maxHeight: .infinity)
            .islandCard(IslandColor.petCard)
        }
        .onAppear { installed = AgentHooks.anyInstalled }
    }

    private var petText: String {
        if claude.isAnyWaiting, let s = claude.leadingSession { return "\(model.agentTitle(s.id) ?? s.project) ждёт тебя" }
        if claude.isAnyWorking { return "pet думает" }
        return claude.mood == .happy ? "Готово" : "Запросов нет"
    }

    @ViewBuilder private func list<C: View>(@ViewBuilder _ rows: () -> C) -> some View {
        if Snapshots.active {
            VStack(spacing: 0) { rows(); Spacer(minLength: 0) }
        } else {
            ScrollView(.vertical, showsIndicators: false) { VStack(spacing: 0) { rows() }.padding(.bottom, 8) }
        }
    }

    private func filter(_ title: String, _ agent: CodingAgent?) -> some View {
        let on = model.agentFilter == agent
        return Button { withAnimation(.easeOut(duration: 0.15)) { model.agentFilter = agent } } label: {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(on ? 1 : 0.65))
                .padding(.horizontal, 12).frame(height: 28)
                .background(.white.opacity(on ? 0.16 : 0), in: Capsule())
        }
        .buttonStyle(SoftButtonStyle(corner: 14))
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// The big pet on Home and the Agents tab: it watches the cursor, enjoys being petted (click) and dances
/// when petted a few times in a row.
struct InteractivePet: View {
    let mood: PetMood
    var size: CGFloat = 56
    var workers: [CodingAgent] = []
    @State private var gaze: CGFloat?
    @State private var reaction: PetMood?
    @State private var strokes: [Date] = []
    @State private var hand = Hand()

    /// Not a value in `@State`: the pointer moves far more often than the view has to change.
    private final class Hand { var strokes = StrokeDetector(); var last = Date.distantPast }
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            PetFace(mood: reaction ?? mood, size: size, gaze: gaze, workers: workers)
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        let raw = (p.x - geo.size.width / 2) / (geo.size.width / 2)
                        let side = (max(-1, min(1, raw)) * 4).rounded() / 4
                        if side != gaze { gaze = side }
                        if hand.strokes.move(x: p.x, at: Date()) { stroke() }
                    case .ended:
                        gaze = nil
                        hand.strokes.leave()
                    }
                }
                .onTapGesture { pet() }
                .help("Погладь пета")
                .accessibilityLabel("Пет")
                .accessibilityHint("Нажми, чтобы погладить")
        }
    }

    /// Stroked with the pointer: squints and blushes until the hand stops.
    private func stroke() {
        guard reaction != .petted || Date().timeIntervalSince(hand.last) > 0.3 else { return }
        if reaction != .petted { Usage.track(.catPetted); reaction = .petted }
        hand.last = Date()
        rest(after: 1.2)
    }

    /// One click: a happy wave; four strokes within a few seconds: a little dance.
    private func pet() {
        Usage.track(.catPetted)
        let now = Date()
        strokes = strokes.filter { now.timeIntervalSince($0) < 3 } + [now]
        reaction = strokes.count >= 4 ? .dancing : .happy
        rest(after: reaction == .dancing ? 3 : 1.8)
    }

    private func rest(after seconds: Double) {
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            reaction = nil
            strokes = []
        }
    }
}
