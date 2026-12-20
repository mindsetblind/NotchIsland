import AppKit
import NotchIslandCore
import SwiftUI

/// Recent Claude and Codex sessions and how much of their limits is used, read from the files both apps
/// keep on this Mac: only titles, times and states. Claude's usage comes from Claude Code in the terminal,
/// which asks for it itself (`claude -p /usage`), Codex's from its own app server. Neither calls a model, so
/// asking costs nothing of the limit.
@MainActor
final class AgentHistoryStore: ObservableObject {
    static let shared = AgentHistoryStore()

    @Published private(set) var sessions: [CodingAgent: [RecentSession]] = [:]
    /// No entry = unknown (for Claude: not logged in with `claude auth login`).
    @Published private(set) var limits: [CodingAgent: AgentLimit] = [:]
    /// When each limit was read.
    @Published private(set) var limitsRead: [CodingAgent: Date] = [:]
    /// The limit has just crossed 90 %.
    var onAlmostOut: ((CodingAgent, AgentLimit) -> Void)?

    private var loading = false
    private var again: (pending: Bool, ask: Bool) = (false, false)
    private var timer: Timer?
    private var warned: [CodingAgent: Date] = [:]
    /// Asking didn't help (no Claude Code, not logged in, offline): leave it alone for a while.
    private var usageFailed = FailureMemo<String>(retryAfter: 15 * 60)

    /// Rarely by itself (for the 90 % warning), and whenever the island opens.
    func start() {
        refresh()
        let t = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // In the dark there's nobody to warn.
                if !ScreenRest.isResting { self?.refresh(ask: .afterWork) }
            }
        }
        t.tolerance = 60
        timer = t
    }

    /// The installed Claude Code CLI.
    private static var claudeExecutable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }

    static var hasClaude: Bool { claudeExecutable != nil }
    var isAskingClaude: Bool { asking }

    /// "Проверить": ask again now, whatever failed a minute ago.
    func retry() {
        usageFailed.succeeded("claude")
        usageFailed.succeeded("codex")
        refresh()
    }

    /// Asking starts Claude Code and Codex for a second or two each, so by itself the island does it only
    /// after they have worked: an idle agent spends no limit.
    enum Ask { case always, afterWork, never }

    func refresh(ask: Ask = .always) {
        guard !loading else { again = (true, again.ask || ask == .always); return }
        loading = true
        Task {
            var found = await Task.detached(priority: .utility) { Self.read() }.value
            if let live = codexLive, Date().timeIntervalSince(live.fetchedAt) < 3600 {
                found.limits[.codex] = live.limit
                found.read[.codex] = live.fetchedAt
            }
            loading = false
            // Fresh limits arrived meanwhile.
            defer {
                if again.pending {
                    let ask = again.ask
                    again = (false, false)
                    refresh(ask: ask ? .always : .never)
                }
            }
            let worked = { (agent: CodingAgent) in
                found.sessions[agent]?.contains { $0.status == .working || Date().timeIntervalSince($0.updatedAt) < 15 * 60 } ?? false
            }
            if ask == .always || ask == .afterWork && worked(.claude) { updateClaudeUsage(fetchedAt: found.claudeFetchedAt) }
            if ask == .always || ask == .afterWork && worked(.codex) { updateCodexUsage() }
            if found.sessions != sessions { withAnimation(IslandModel.spring) { sessions = found.sessions } }
            if found.limits != limits { withAnimation(IslandModel.spring) { limits = found.limits } }
            if found.read != limitsRead { limitsRead = found.read }
            for (agent, limit) in found.limits where limit.isAlmostOut {
                // Once per window: the reset time names it.
                let window = limit.resetsAt ?? .distantPast
                guard window > Date(), warned[agent].map({ abs($0.timeIntervalSince(window)) > 600 }) ?? true else { continue }
                warned[agent] = window
                onAlmostOut?(agent, limit)
            }
        }
    }

    @Published private var asking = false
    private var codexLive: (limit: AgentLimit, fetchedAt: Date)?
    private var askingCodex = false

    /// Session files only know what was used on this Mac at the time, so Codex itself is asked too.
    private func updateCodexUsage() {
        guard !askingCodex, !Snapshots.active, codexLive.map({ Date().timeIntervalSince($0.fetchedAt) > 180 }) ?? true,
              usageFailed.shouldTry("codex", now: Date()), let codex = Self.codexExecutable else { return }
        askingCodex = true
        Task {
            let limit = await Task.detached(priority: .utility) { Self.askCodexUsage(codex) }.value
            askingCodex = false
            guard let limit else {
                debugLog("codex usage: no answer")
                return usageFailed.failed("codex", now: Date())
            }
            debugLog("codex usage: \(limit.usedPercent)%")
            codexLive = (limit, Date())
            refresh(ask: .never)
        }
    }

    private static var codexExecutable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", "/Applications/Codex.app/Contents/Resources/codex",
                "\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }

    private nonisolated static func askCodexUsage(_ executable: URL) -> AgentLimit? {
        let p = Process()
        p.executableURL = executable
        p.arguments = ["app-server"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe(), output = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: watchdog)
        defer {
            watchdog.cancel()
            if p.isRunning { p.terminate() }
        }
        let messages = [#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"limits-reader","version":"1.0"}}}"#,
                        #"{"method":"initialized"}"#, #"{"id":2,"method":"account/rateLimits/read"}"#]
        guard (try? input.fileHandleForWriting.write(contentsOf: Data((messages.joined(separator: "\n") + "\n").utf8))) != nil else { return nil }
        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }   // it quit
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                if let limit = AgentHistoryParser.codexLimit(answer: line, id: 2) { return limit }
                // Answered, but with an error (not logged in, offline).
                if line.starts(with: Data(#"{"id":2,"#.utf8)) { return nil }
            }
        }
    }

    /// Shows what's known at once and asks for newer numbers when they're over 3 minutes old.
    private func updateClaudeUsage(fetchedAt: Date?) {
        guard !asking, !Snapshots.active, fetchedAt.map({ Date().timeIntervalSince($0) > 180 }) ?? true,
              usageFailed.shouldTry("claude", now: Date()), let claude = Self.claudeExecutable else { return }
        asking = true
        Task {
            await Task.detached(priority: .utility) { Self.askClaudeUsage(claude) }.value
            let fresh = await Task.detached(priority: .utility) { Self.claudeUsage() }.value
            asking = false
            guard let fresh, Date().timeIntervalSince(fresh.fetchedAt) < 180 else {
                debugLog("claude usage: no fresh numbers")
                return usageFailed.failed("claude", now: Date())
            }
            debugLog("claude usage: \(fresh.limit.usedPercent)%")
            refresh(ask: .never)
        }
    }

    private nonisolated static func askClaudeUsage(_ executable: URL) {
        let p = Process()
        p.executableURL = executable
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        // Safe mode skips hooks, plugins and MCP servers: faster, and it doesn't show up as a session in the island.
        p.arguments = ["-p", "/usage", "--safe-mode", "--no-session-persistence"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: watchdog)
        p.waitUntilExit()
        watchdog.cancel()
    }

    private nonisolated static func claudeUsage() -> (limit: AgentLimit, fetchedAt: Date)? {
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        return (try? Data(contentsOf: file)).flatMap { AgentHistoryParser.claudeLimit($0, now: Date()) }
    }

    func fillForSnapshots() {
        let now = Date()
        func s(_ id: String, _ title: String, _ st: RecentSession.Status, _ ago: TimeInterval) -> RecentSession {
            RecentSession(id: id, agentID: id, title: title, status: st, updatedAt: now.addingTimeInterval(-ago))
        }
        sessions = [.claude: [s("1", "Редизайн острова", .done, 600), s("2", "Превью окон в Dock", .done, 90_000), s("3", "Звуки уведомлений", .interrupted, 200_000)],
                    .codex: [s("4", "Первая сессия", .done, 3000), s("5", "Вторая сессия", .failed, 180_000)]]
        var claude = AgentLimit(windows: [LimitWindow(minutes: 300, usedPercent: 67, resetsAt: now.addingTimeInterval(3 * 3600)),
                                          LimitWindow(minutes: 10080, usedPercent: 32, resetsAt: now.addingTimeInterval(5 * 86400))])!
        claude.weekShares = [("Claude Code", 77), ("Чаты", 17), ("Cowork", 6)]
        var codex = AgentLimit(windows: [LimitWindow(minutes: 300, usedPercent: 25, resetsAt: now.addingTimeInterval(2 * 3600)),
                                         LimitWindow(minutes: 10080, usedPercent: 86, resetsAt: now.addingTimeInterval(4 * 86400))])!
        codex.plan = "Plus"
        limits = [.claude: claude, .codex: codex]
        limitsRead = [.claude: now.addingTimeInterval(-120), .codex: now.addingTimeInterval(-40)]
    }

    static func open(_ session: RecentSession, of agent: CodingAgent) {
        // The same link Claude itself gives to Spotlight for its sessions.
        openLink(agent == .claude ? "claude://code/continue?session=\(session.id)" : "codex://threads/\(session.id)")
    }

    static func openNew(_ agent: CodingAgent) {
        openLink(agent == .claude ? "claude://code/new" : "codex://threads/new")
    }

    private static func openLink(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    // MARK: Reading (off the main thread)

    private struct Found: Sendable {
        var sessions: [CodingAgent: [RecentSession]] = [:]
        var limits: [CodingAgent: AgentLimit] = [:]
        var claudeFetchedAt: Date?
        var read: [CodingAgent: Date] = [:]
    }

    private nonisolated static let keep = 12

    private nonisolated static func read() -> Found {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var out = Found()

        let claudeDir = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        let claudeFiles = newest(in: claudeDir, count: 30) { $0.hasPrefix("local_") && $0.hasSuffix(".json") }
        out.sessions[.claude] = Array(claudeFiles
            .compactMap { try? Data(contentsOf: $0.url) }
            .compactMap(AgentHistoryParser.claudeSession)
            .map { stale($0, after: 3600) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(keep))

        if let usage = claudeUsage() {
            out.claudeFetchedAt = usage.fetchedAt
            // Hours-old numbers would mislead.
            if Date().timeIntervalSince(usage.fetchedAt) < 3600 {
                out.limits[.claude] = usage.limit
                out.read[.claude] = usage.fetchedAt
            }
        }

        let codex = home.appendingPathComponent(".codex")
        let names = (try? String(contentsOf: codex.appendingPathComponent("session_index.jsonl"), encoding: .utf8))
            .map(AgentHistoryParser.codexIndex) ?? [:]
        var threads: [RecentSession] = []
        for file in newest(in: codex.appendingPathComponent("sessions"), count: 30, where: { $0.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }) {
            if threads.count >= keep { break }
            let name = file.url.deletingPathExtension().lastPathComponent
            guard name.count > 36, let tail = read(file.url, bytes: 256 * 1024, fromEnd: true) else { continue }
            let (status, limit) = AgentHistoryParser.codexTail(tail)
            // Hours-old numbers would mislead: it may have been used elsewhere since.
            if out.limits[.codex] == nil, let limit, Date().timeIntervalSince(file.date) < 3600 {
                // A window that has already been reset says nothing about now.
                out.limits[.codex] = (limit.resetsAt ?? .distantFuture) > Date() ? limit : AgentLimit(usedPercent: 0, resetsAt: nil)
                out.read[.codex] = file.date
            }
            guard threads.count < keep, let head = read(file.url, bytes: 16 * 1024, fromEnd: false),
                  !AgentHistoryParser.isCodexHelper(firstLine: head) else { continue }
            let id = String(name.suffix(36))
            threads.append(stale(RecentSession(id: id, agentID: id, title: names[id] ?? "Сессия Codex", status: status ?? .done,
                                               updatedAt: file.date), after: 15 * 60))
        }
        out.sessions[.codex] = threads
        return out
    }

    /// An app that quit mid-answer leaves the session "open" for good.
    private nonisolated static func stale(_ s: RecentSession, after limit: TimeInterval) -> RecentSession {
        guard s.status == .working, Date().timeIntervalSince(s.updatedAt) > limit else { return s }
        var s = s
        s.status = .interrupted
        return s
    }

    private nonisolated static func newest(in dir: URL, count: Int, where wanted: (String) -> Bool) -> [(url: URL, date: Date)] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var files: [(url: URL, date: Date)] = []
        for case let url as URL in e where wanted(url.lastPathComponent) {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            files.append((url, date))
        }
        return Array(files.sorted { $0.date > $1.date }.prefix(count))
    }

    private nonisolated static func read(_ url: URL, bytes: UInt64, fromEnd: Bool) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        if fromEnd, let size = try? h.seekToEnd() { try? h.seek(toOffset: size > bytes ? size - bytes : 0) }
        guard let data = try? h.read(upToCount: Int(bytes)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Rows for the interface

/// A session as it is listed: from the apps' files, corrected by what the hooks say right now.
struct AgentRow: Identifiable {
    let id: String
    let agent: CodingAgent
    let title: String
    let status: RecentSession.Status
    let updatedAt: Date
    var startedAt: Date?
    let open: @MainActor () -> Void

    @MainActor
    static func all(_ history: AgentHistoryStore, _ monitor: ClaudeMonitor, agent: CodingAgent? = nil) -> [AgentRow] {
        var rows: [AgentRow] = []
        var known = Set<String>()
        for a in CodingAgent.allCases where agent == nil || a == agent {
            for s in history.sessions[a] ?? [] {
                known.insert(s.agentID)
                let live = monitor.sessions.first { $0.id == s.agentID }
                rows.append(AgentRow(id: s.agentID, agent: a, title: s.title, status: live.flatMap { status($0) } ?? s.status,
                                     updatedAt: max(s.updatedAt, live?.updatedAt ?? .distantPast), startedAt: live?.startedAt,
                                     open: { AgentHistoryStore.open(s, of: a) }))
            }
        }
        // Started in a terminal: the apps don't know about these.
        for s in monitor.sessions where !known.contains(s.id) && (agent == nil || s.agent == agent) {
            rows.append(AgentRow(id: s.id, agent: s.agent, title: s.project, status: status(s) ?? .done, updatedAt: s.updatedAt,
                                 startedAt: s.startedAt, open: { monitor.jump(to: s) }))
        }
        func rank(_ r: AgentRow) -> Int { r.status == .waiting ? 0 : r.status == .working ? 1 : 2 }
        return rows.sorted { (rank($0), $1.updatedAt) < (rank($1), $0.updatedAt) }
    }

    private static func status(_ s: ClaudeSession) -> RecentSession.Status? {
        switch s.status {
        case .working: return .working
        case .waiting: return .waiting
        case .done: return .done
        case .idle: return nil
        }
    }
}

extension RecentSession.Status {
    var title: String {
        switch self {
        case .working: return "в процессе"
        case .waiting: return "ждёт ответа"
        case .done: return "завершено"
        case .failed: return "ошибка"
        case .interrupted: return "прервано"
        }
    }

    var color: Color {
        switch self {
        case .working: return IslandColor.cyan
        case .waiting: return IslandColor.yellow
        case .done: return IslandColor.green
        case .failed: return IslandColor.red
        case .interrupted: return IslandColor.grey
        }
    }
}

struct AgentRowView: View {
    let row: AgentRow
    var showsIcon = true

    var body: some View {
        Button(action: row.open) {
            HStack(spacing: 10) {
                Circle().fill(row.status.color).frame(width: 8, height: 8)
                if showsIcon { AgentIcon(agent: row.agent, size: 18) }
                Text(row.title).font(.system(size: 13)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if row.status == .working, let start = row.startedAt {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("\(row.status.title) · \(formatElapsed(ctx.date.timeIntervalSince(start)))")
                        }
                    } else {
                        Text("\(row.status.title) · \(AgentHistoryParser.ago(row.updatedAt, now: Date()))")
                    }
                }
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 10, scale: 1.01))
        .help("Открыть сессию")
    }
}

/// Claude Code's own pixel creature in its native colour, and a prompt sign for Codex.
struct AgentIcon: View {
    let agent: CodingAgent
    var size: CGFloat = 20

    var body: some View {
        Group {
            switch agent {
            case .claude: ClaudeCodeShape().fill(Color(hex: "#D97757"))
            case .codex: CodexShape().stroke(.white, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(agent.name)
    }
}

private struct ClaudeCodeShape: Shape {
    func path(in r: CGRect) -> Path {
        // The user's SVG on its 24-unit grid: body, arms and legs, with the eyes cut out.
        let k = min(r.width, r.height) / 24
        var p = Path()
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            p.addRect(CGRect(x: r.minX + x * k, y: r.minY + y * k, width: w * k, height: h * k))
        }
        box(3, 4.5, 18, 3)
        box(3, 7.5, 3, 3); box(7.5, 7.5, 9, 3); box(18, 7.5, 3, 3)   // the gaps are the eyes
        box(0, 10.5, 24, 3)
        box(3, 13.5, 18, 3)
        for x: CGFloat in [4.5, 7.5, 15, 18] { box(x, 16.5, 1.5, 3) }
        return p
    }
}

private struct CodexShape: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 24
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * k, y: r.minY + y * k) }
        var p = Path()
        p.move(to: at(5, 7)); p.addLine(to: at(10, 12)); p.addLine(to: at(5, 17))
        p.move(to: at(12.5, 17.5)); p.addLine(to: at(19, 17.5))
        return p
    }
}
