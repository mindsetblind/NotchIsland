import AppKit
import SwiftUI

// MARK: - Model

struct ClaudeSession: Identifiable, Equatable {
    enum Status: Equatable { case idle, working, waiting, done }

    let id: String                 // the agent's session_id
    var cwd: String
    var agent: CodingAgent = .claude
    var status: Status = .idle
    var activity: String = ""
    var updatedAt = Date()
    /// When the current answer began.
    var startedAt: Date?
    var appPID: pid_t?             // terminal / app hosting the session, for "jump to"

    var project: String { (cwd as NSString).lastPathComponent }
}

struct PermissionAsk: Identifiable, Equatable {
    let id = UUID()
    let sessionID: String
    let project: String
    let toolName: String
    let title: String              // "Запустить команду", "Изменить файл"…
    let detail: String             // the command / file path
    let suggestions: [Any]         // permission_suggestions, echoed back for "Always"
    let connection: Int32          // socket to answer on
    var agent: CodingAgent = .claude

    static func == (a: PermissionAsk, b: PermissionAsk) -> Bool { a.id == b.id }
}

struct AgentPeek: Equatable {
    let project: String
    let text: String
    let mood: PetMood
    var agent: CodingAgent = .claude
}

/// Live state of Claude Code sessions, fed by `notchisland-hook` through a Unix socket.
@MainActor
final class ClaudeMonitor: ObservableObject {
    @Published private(set) var sessions: [ClaudeSession] = []
    @Published private(set) var permissions: [PermissionAsk] = []
    /// "готово" / "ждёт ответа": the island shows it as an alert.
    var onPeek: ((AgentPeek) -> Void)?

    private var sweeper: Timer?

    var isAnyWorking: Bool { sessions.contains { $0.status == .working } }
    /// Who is busy right now, in a stable order: the eyes pet turns into their marks.
    var workingAgents: [CodingAgent] {
        CodingAgent.allCases.filter { agent in sessions.contains { $0.agent == agent && $0.status == .working } }
    }
    var isAnyWaiting: Bool { !permissions.isEmpty || sessions.contains { $0.status == .waiting } }

    /// The one the collapsed island shows: whoever waits for you first, then the latest worker.
    var leadingSession: ClaudeSession? {
        sessions.first { $0.status == .waiting }
            ?? sessions.filter { $0.status == .working }.max { $0.updatedAt < $1.updatedAt }
    }

    /// The face to show for the agents overall.
    var mood: PetMood {
        if isAnyWaiting { return .attention }
        if isAnyWorking { return .working }
        if sessions.contains(where: { $0.status == .done }) { return .happy }
        return .idle
    }

    /// Snapshot mode only: sample sessions and a pending permission.
    func dismissPermissionsForSnapshots() { permissions = [] }
    func clearForSnapshots() { sessions = []; permissions = [] }

    func fillForSnapshots(waiting: Bool = true, agent: CodingAgent = .claude, both: Bool = false) {
        sessions = [
            ClaudeSession(id: "a", cwd: "/Users/me/myMacUtilities/NotchIsland", status: .working,
                          activity: "Правит Views.swift  +12 −3", updatedAt: Date().addingTimeInterval(-20)),
            ClaudeSession(id: "b", cwd: "/Users/me/Projects/Weather app", status: .waiting,
                          activity: "Ждёт твоего ответа", updatedAt: Date().addingTimeInterval(-95)),
            ClaudeSession(id: "c", cwd: "/Users/me/Projects/Notes", status: .done,
                          activity: "Готово", updatedAt: Date().addingTimeInterval(-600)),
        ]
        sessions[0].startedAt = Date().addingTimeInterval(-754)
        sessions[0].agent = agent
        if !waiting { sessions.remove(at: 1) }
        if both {
            sessions.append(ClaudeSession(id: "d", cwd: "/Users/me/Projects/Notes", status: .working, activity: "", updatedAt: Date()))
            sessions[sessions.count - 1].agent = .codex
        }
        permissions = [PermissionAsk(sessionID: "a", project: "NotchIsland", toolName: "Bash", title: "Запустить команду",
                                     detail: "swift build -c release && ./build.sh --install",
                                     suggestions: [["type": "addRules"]], connection: -1)]
    }

    /// The socket server is shared with Developer Mode and owned by the model; it forwards Claude
    /// Code hook events to `handleHookEvent`.
    func start() {
        // Forget sessions nobody has heard from in a while (closed terminals don't always say goodbye).
        sweeper = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
        sweeper?.tolerance = 10
    }

    private func sweep() {
            let cutoff = Date().addingTimeInterval(-30 * 60)
            withAnimation(IslandModel.spring) {
                self.sessions.removeAll { $0.updatedAt < cutoff && $0.status != .waiting }
                for i in self.sessions.indices where self.sessions[i].status == .done
                    && self.sessions[i].updatedAt < Date().addingTimeInterval(-5 * 60) {
                    self.sessions[i].status = .idle
                }
            }
    }

    // MARK: Events

    func handleHookEvent(_ e: [String: Any], connection fd: Int32) {
        guard let name = e["hook_event_name"] as? String, let sid = e["session_id"] as? String else {
            close(fd); return
        }
        let cwd = e["cwd"] as? String ?? ""
        let pid = Self.hostApp(from: e["ancestor_pids"] as? [Int])
        let agent = CodingAgent(eventValue: e["agent"] as? String)
        var s = sessions.first { $0.id == sid } ?? ClaudeSession(id: sid, cwd: cwd)
        s.agent = agent
        s.cwd = cwd.isEmpty ? s.cwd : cwd
        s.appPID = pid ?? s.appPID
        s.updatedAt = Date()

        if name != "PermissionRequest" { close(fd) }
        debugLog("\(agent.rawValue): \(name) session=\(sid.prefix(8)) tool=\(e["tool_name"] as? String ?? "-")")

        switch name {
        case "SessionStart":
            s.status = .idle
            s.activity = "Сессия началась"
        case "UserPromptSubmit":
            s.status = .working
            s.startedAt = Date()
            s.activity = "Думает…"
        case "PreToolUse":
            if s.status != .working, s.status != .waiting { s.startedAt = Date() }
            s.status = .working
            s.activity = Self.describe(tool: e["tool_name"] as? String, input: e["tool_input"] as? [String: Any])
        case "PostToolUse":
            if let diff = Self.diffStat(tool: e["tool_name"] as? String, input: e["tool_input"] as? [String: Any]) {
                s.activity = Self.describe(tool: e["tool_name"] as? String, input: e["tool_input"] as? [String: Any]) + "  " + diff
            }
        case "PermissionRequest":
            guard AppSettings.shared.claudePermissionsInIsland else { close(fd); break }   // terminal asks as usual
            s.status = .waiting
            let tool = e["tool_name"] as? String ?? "Инструмент"
            let (title, detail) = Self.permissionText(tool: tool, input: e["tool_input"] as? [String: Any])
            let ask = PermissionAsk(sessionID: sid, project: s.project, toolName: tool, title: title, detail: detail,
                                    suggestions: e["permission_suggestions"] as? [Any] ?? [], connection: fd, agent: agent)
            withAnimation(IslandModel.open) { permissions.append(ask) }
            watchHangup(ask)
            if AppSettings.shared.claudeSounds { NotificationSound.named(AppSettings.shared.agentAskSound).play() }
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        case "Notification":
            let type = e["notification_type"] as? String ?? ""
            if ["idle_prompt", "agent_needs_input", "elicitation_dialog", "elicitation_url_dialog"].contains(type) {
                s.status = .waiting
                s.activity = "Ждёт твоего ответа"
                showPeek(AgentPeek(project: s.project, text: "ждёт ответа", mood: .attention, agent: agent))
            }
        case "Stop":
            s.status = .done
            s.activity = "Готово"
            showPeek(AgentPeek(project: s.project, text: "готово", mood: .happy, agent: agent))
            if AppSettings.shared.claudeSounds { NotificationSound.named(AppSettings.shared.agentDoneSound).play() }
        case "SessionEnd":
            withAnimation(IslandModel.spring) { sessions.removeAll { $0.id == sid } }
            return
        default:
            break
        }
        upsert(s)
    }

    private func upsert(_ s: ClaudeSession) {
        withAnimation(IslandModel.spring) {
            if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s } else { sessions.append(s) }
        }
    }

    private func showPeek(_ p: AgentPeek) { onPeek?(p) }

    /// Claude Code may give up on the request (Esc in the terminal, timeout): the hook process dies,
    /// its socket hits EOF, and the card must go away by itself.
    private var hangupWatchers: [UUID: DispatchSourceRead] = [:]

    private func watchHangup(_ ask: PermissionAsk) {
        let source = DispatchSource.makeReadSource(fileDescriptor: ask.connection, queue: .main)
        source.setEventHandler { [weak self] in
            var byte: UInt8 = 0
            if recv(ask.connection, &byte, 1, MSG_PEEK) <= 0 { self?.dropPermission(ask) }
        }
        // The descriptor is closed only once nothing watches it: its number may be reused at once.
        source.setCancelHandler { close(ask.connection) }
        hangupWatchers[ask.id] = source
        source.resume()
    }

    private func dropPermission(_ ask: PermissionAsk) {
        guard permissions.contains(ask) else { return }
        hangupWatchers.removeValue(forKey: ask.id)?.cancel()   // closes the connection
        debugLog("\(ask.agent.rawValue): permission request withdrawn")
        withAnimation(IslandModel.close) {
            permissions.removeAll { $0.id == ask.id }
            if let i = sessions.firstIndex(where: { $0.id == ask.sessionID }) {
                sessions[i].status = .working
                sessions[i].activity = "Запрос отменён"
            }
        }
    }

    // MARK: Answers

    enum Answer { case allow, always, deny, terminal }

    func answer(_ ask: PermissionAsk, _ answer: Answer) {
        Usage.track(.agentPermissionAnswered)
        guard permissions.contains(ask) else { return }
        var decision: [String: Any]?
        switch answer {
        case .allow:
            decision = ["behavior": "allow"]
        case .always:
            // Echo Claude Code's own suggestion ("always allow this kind of call") as the permission update.
            decision = ["behavior": "allow"]
            if !ask.suggestions.isEmpty, ask.agent == .claude { decision?["updatedPermissions"] = ask.suggestions }
        case .deny:
            decision = ["behavior": "deny", "message": "Отклонено в NotchIsland"]
        case .terminal:
            decision = nil   // close without an answer → Claude Code asks in the terminal as usual
        }
        if let decision,
           var data = try? JSONSerialization.data(withJSONObject: [
               "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]
           ]) {
            data.append(0x0A)
            _ = data.withUnsafeBytes { write(ask.connection, $0.baseAddress, data.count) }
        }
        hangupWatchers.removeValue(forKey: ask.id)?.cancel()   // closes the connection

        withAnimation(IslandModel.close) {
            permissions.removeAll { $0.id == ask.id }
            if let i = sessions.firstIndex(where: { $0.id == ask.sessionID }) {
                sessions[i].status = answer == .deny ? .idle : .working
                sessions[i].activity = answer == .deny ? "Действие отклонено" : (answer == .terminal ? "Ответ в терминале" : "Продолжает работу")
                sessions[i].updatedAt = Date()
            }
        }
    }

    func jump(to session: ClaudeSession) {
        guard let pid = session.appPID, let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.activate()
    }

    // MARK: Text helpers

    /// First ancestor that is a regular GUI app (Terminal, iTerm, VS Code, Claude…).
    private static func hostApp(from pids: [Int]?) -> pid_t? {
        for pid in pids ?? [] {
            if let app = NSRunningApplication(processIdentifier: pid_t(pid)), app.activationPolicy == .regular {
                return app.processIdentifier
            }
        }
        return nil
    }

    private static func file(_ input: [String: Any]?) -> String {
        let path = input?["file_path"] as? String ?? input?["path"] as? String ?? input?["notebook_path"] as? String ?? ""
        return (path as NSString).lastPathComponent
    }

    static func describe(tool: String?, input: [String: Any]?) -> String {
        switch tool ?? "" {
        case "Read": return "Читает \(file(input))"
        case "Edit", "MultiEdit": return "Правит \(file(input))"
        case "Write": return "Пишет \(file(input))"
        case "NotebookEdit": return "Правит \(file(input))"
        case "apply_patch", "ApplyPatch":
            let files = patchFiles(input)
            return files.isEmpty ? "Правит файлы" : "Правит \(files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))"
        case "Bash", "exec_command", "shell", "local_shell":
            let cmd = (input?["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? commandText(input)
            return "Запускает: \(cmd)"
        case "Grep", "Glob": return "Ищет \(input?["pattern"] as? String ?? "")"
        case "WebFetch", "WebSearch": return "Ищет в интернете"
        case "Task", "Agent": return "Запустил помощника"
        case "TodoWrite": return "Обновляет план"
        case let other where other.hasPrefix("mcp__"): return "Вызывает \(other.split(separator: "_").last.map(String.init) ?? other)"
        case let other: return other.isEmpty ? "Работает" : other
        }
    }

    static func permissionText(tool: String, input: [String: Any]?) -> (String, String) {
        switch tool {
        case "Bash", "exec_command", "shell", "local_shell":
            return ("Запустить команду", commandText(input))
        case "apply_patch", "ApplyPatch": return ("Изменить файлы", patchFiles(input).joined(separator: ", "))
        case "Edit", "MultiEdit", "NotebookEdit": return ("Изменить файл", input?["file_path"] as? String ?? file(input))
        case "Write": return ("Создать файл", input?["file_path"] as? String ?? file(input))
        case "Read": return ("Прочитать файл", input?["file_path"] as? String ?? file(input))
        case "WebFetch": return ("Открыть страницу", input?["url"] as? String ?? "")
        case "WebSearch": return ("Искать в интернете", input?["query"] as? String ?? "")
        default:
            let compact = input.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
            return ("Использовать \(tool)", String(compact.prefix(200)))
        }
    }

    /// Codex sends a shell command as a string or as an argv array.
    private static func commandText(_ input: [String: Any]?) -> String {
        if let s = input?["command"] as? String ?? input?["cmd"] as? String { return s }
        if let argv = input?["command"] as? [String] { return argv.joined(separator: " ") }
        return ""
    }

    /// Codex's apply_patch text ("*** Begin Patch … *** Update File: path …").
    private static func patchText(_ input: [String: Any]?) -> String {
        input?["patch"] as? String ?? input?["input"] as? String ?? input?["command"] as? String ?? ""
    }

    static func patchFiles(_ input: [String: Any]?) -> [String] {
        let heads = ["*** Update File: ", "*** Add File: ", "*** Delete File: "]
        return patchText(input).components(separatedBy: "\n").compactMap { line in
            heads.first(where: line.hasPrefix).map { String(line.dropFirst($0.count)).trimmingCharacters(in: .whitespaces) }
        }
    }

    /// "+12 −3" for edits, from the old/new strings Claude Code sends.
    static func diffStat(tool: String?, input: [String: Any]?) -> String? {
        func lines(_ s: String?) -> Int { s.map { $0.isEmpty ? 0 : $0.components(separatedBy: "\n").count } ?? 0 }
        switch tool ?? "" {
        case "Edit":
            return "+\(lines(input?["new_string"] as? String)) −\(lines(input?["old_string"] as? String))"
        case "MultiEdit":
            let edits = input?["edits"] as? [[String: Any]] ?? []
            let added = edits.reduce(0) { $0 + lines($1["new_string"] as? String) }
            let removed = edits.reduce(0) { $0 + lines($1["old_string"] as? String) }
            return "+\(added) −\(removed)"
        case "Write":
            return "+\(lines(input?["content"] as? String))"
        case "apply_patch", "ApplyPatch":
            let body = patchText(input).components(separatedBy: "\n")
            let added = body.filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
            let removed = body.filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count
            return added + removed == 0 ? nil : "+\(added) −\(removed)"
        default:
            return nil
        }
    }
}

// MARK: - Socket server

/// Local event socket shared by Claude Code hooks (`notchisland-hook`) and Developer Mode
/// (`notchisland-cli`, scripts). One JSON line per connection.
///
/// Safety:
/// - a Unix socket in the user's Application Support folder, mode 0600 — no network listener;
/// - every connection's peer must be the same user (`getpeereid`), others are closed unread;
/// - messages are capped in size, reads time out, and only a few connections are served at once;
/// - payloads are data only: nothing received is ever executed.
final class HookSocketServer: @unchecked Sendable {
    static var socketPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/NotchIsland/claude.sock").path
    }

    /// Claude Code sends whole tool inputs (a written file can be large); Developer Mode events are
    /// limited much further by their parser.
    static let maxMessageBytes = 4_000_000
    static let maxConcurrentConnections = 16

    /// Called on a background queue with the raw line, the decoded object and the open connection.
    /// The receiver owns the connection and must close it.
    private let onEvent: (Data, [String: Any], Int32) -> Void
    private let queue = DispatchQueue(label: "notchisland.hooks", attributes: .concurrent)
    private let slots = DispatchSemaphore(value: HookSocketServer.maxConcurrentConnections)
    private var listenFD: Int32 = -1

    init(onEvent: @escaping (Data, [String: Any], Int32) -> Void) { self.onEvent = onEvent }

    func start() {
        let path = Self.socketPath
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        unlink(path)
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { return debugLog("socket: socket() failed errno=\(errno)") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return debugLog("socket: path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in bytes.withUnsafeBytes { raw.copyMemory(from: $0) } }
        // Created with owner-only permissions from the start (no window where others could connect).
        let oldMask = umask(0o077)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(oldMask)
        guard bound == 0, listen(listenFD, 16) == 0 else { return debugLog("socket: bind/listen failed errno=\(errno)") }
        chmod(path, 0o600)

        queue.async { [weak self] in self?.acceptLoop() }
    }

    private func acceptLoop() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { if errno == EINTR || errno == ECONNABORTED { continue } else { return } }
            guard Self.peerIsCurrentUser(fd) else {
                debugLog("socket: rejected a connection from another user")
                close(fd)
                continue
            }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // A client that connects and never finishes its line can't hold a worker forever.
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            guard slots.wait(timeout: .now() + 2) == .success else {
                debugLog("socket: too many connections, dropping one")
                close(fd)
                continue
            }
            queue.async { [weak self] in
                guard let self else { close(fd); return }
                self.readEvent(fd)
                self.slots.signal()
            }
        }
    }

    static func peerIsCurrentUser(_ fd: Int32) -> Bool {
        var uid: uid_t = 0, gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 && uid == getuid()
    }

    private func readEvent(_ fd: Int32) {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while data.count <= Self.maxMessageBytes {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            if let nl = buffer[0..<n].firstIndex(of: 0x0A) {
                data.append(contentsOf: buffer[0..<nl])
                break
            }
            data.append(contentsOf: buffer[0..<n])
        }
        guard data.count <= Self.maxMessageBytes,
              let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            Self.reply(fd, ["ok": false, "error": "expected one JSON object per line, at most \(Self.maxMessageBytes) bytes"])
            close(fd)
            return
        }
        onEvent(data, event, fd)
    }

    /// Best-effort one-line answer (senders that don't read it are fine).
    static func reply(_ fd: Int32, _ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
    }
}
