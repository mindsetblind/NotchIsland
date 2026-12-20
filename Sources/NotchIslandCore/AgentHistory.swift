import Foundation

/// One recent session of an AI agent, as the island lists it.
public struct RecentSession: Equatable, Identifiable, Sendable {
    public enum Status: Equatable, Sendable { case working, waiting, done, failed, interrupted }

    /// What the app's own link needs to open it.
    public let id: String
    /// The agent's own session id (matches the hook events).
    public let agentID: String
    public var title: String
    public var status: Status
    public var updatedAt: Date

    public init(id: String, agentID: String, title: String, status: Status, updatedAt: Date) {
        self.id = id; self.agentID = agentID; self.title = title; self.status = status; self.updatedAt = updatedAt
    }
}

/// How much of an AI subscription is used up: the limit closest to its end, and all of them.
public struct AgentLimit: Equatable, Sendable {
    public let usedPercent: Int
    public let resetsAt: Date?
    /// Every window the app reported (5 hours, a week…), shortest first.
    public var windows: [LimitWindow] = []
    /// Who used the weekly limit: "Claude Code", "Чаты"… with their share, largest first.
    public var weekShares: [(name: String, percent: Int)] = []
    /// "Plus", "Pro"…
    public var plan: String?

    public init(usedPercent: Int, resetsAt: Date?) { self.usedPercent = usedPercent; self.resetsAt = resetsAt }

    /// The fullest window leads; the rest is kept for the details.
    public init?(windows: [LimitWindow]) {
        guard let top = windows.max(by: { $0.usedPercent < $1.usedPercent }) else { return nil }
        self.init(usedPercent: top.usedPercent, resetsAt: top.resetsAt)
        self.windows = windows.sorted { $0.minutes < $1.minutes }
    }

    public static func == (a: AgentLimit, b: AgentLimit) -> Bool {
        a.usedPercent == b.usedPercent && a.resetsAt == b.resetsAt && a.windows == b.windows && a.plan == b.plan
            && a.weekShares.map(\.name) == b.weekShares.map(\.name) && a.weekShares.map(\.percent) == b.weekShares.map(\.percent)
    }

    /// A percent from someone else's file: 0…100, nil when it makes no sense.
    static func percent(_ value: Double) -> Int? {
        guard value.isFinite, abs(value) <= 1000 else { return nil }
        return min(100, max(0, Int(value.rounded())))
    }

    public var isAlmostOut: Bool { usedPercent >= 90 }
    public var isOut: Bool { usedPercent >= 100 }

    /// "сброс через 2 ч", "сброс в четверг".
    public func resetText(now: Date, calendar: Calendar = .current) -> String? {
        // No limit lasts longer than a month: a date further away is a mistake.
        guard let resetsAt, resetsAt > now, resetsAt.timeIntervalSince(now) < 32 * 86400 else { return nil }
        let minutes = Int((resetsAt.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "сброс через \(minutes) мин" }
        if minutes < 24 * 60 { return "сброс через \(Int((Double(minutes) / 60).rounded())) ч" }
        let days = ["в воскресенье", "в понедельник", "во вторник", "в среду", "в четверг", "в пятницу", "в субботу"]
        return "сброс " + days[calendar.component(.weekday, from: resetsAt) - 1]
    }
}

/// One limit window: "5 часов — занято 20 %, сброс через 2 ч".
public struct LimitWindow: Equatable, Sendable {
    /// How long the window is; 0 = unknown.
    public let minutes: Int
    public let usedPercent: Int
    public let resetsAt: Date?
    /// For a window of one model only: "Opus".
    public var only: String?

    public init(minutes: Int, usedPercent: Int, resetsAt: Date?, only: String? = nil) {
        self.minutes = minutes; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.only = only
    }

    public var title: String {
        let length: String
        switch minutes {
        case 0: length = "Лимит"
        case 10080: length = "Неделя"
        case 300: length = "5 часов"
        case ..<1440: length = "\(minutes / 60) ч"
        default: length = "\(minutes / 1440) дн."
        }
        return [length, only].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Reads the files the Claude and Codex apps keep about their sessions. Only titles, times and
/// states are taken — never the conversation.
public enum AgentHistoryParser {
    /// `claude-code-sessions/**/local_….json` of the Claude desktop app.
    public static func claudeSession(_ data: Data) -> RecentSession? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = d["sessionId"] as? String, let cli = d["cliSessionId"] as? String,
              d["isArchived"] as? Bool != true,
              let at = (d["lastActivityAt"] as? NSNumber)?.doubleValue else { return nil }
        let title = (d["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Без названия"
        let updated = Date(timeIntervalSince1970: at / 1000)
        let status: RecentSession.Status
        if d["turnOpenAt"] is NSNumber { status = .working }
        else if d["error"] is String { status = .failed }
        else if d["interruptedByQuitAt"] is NSNumber { status = .interrupted }
        else { status = .done }
        return RecentSession(id: id, agentID: cli, title: title, status: status, updatedAt: updated)
    }

    /// `~/.codex/session_index.jsonl`: later lines win (a thread can be renamed).
    public static func codexIndex(_ text: String) -> [String: String] {
        var names: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let d = object(line), let id = d["id"] as? String, let name = d["thread_name"] as? String else { continue }
            names[id] = name
        }
        return names
    }

    /// Codex starts helper threads of its own (reviews); they aren't the user's sessions.
    /// Only the head of the file is needed, and it may be cut mid-line.
    public static func isCodexHelper(firstLine head: String) -> Bool {
        head.range(of: #""source"\s*:\s*\{\s*"subagent""#, options: .regularExpression) != nil
    }

    /// State and limits from the end of a Codex rollout file.
    public static func codexTail(_ text: String) -> (status: RecentSession.Status?, limit: AgentLimit?) {
        var status: RecentSession.Status?
        var limit: AgentLimit?
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            guard status == nil || limit == nil else { break }
            guard line.contains("event_msg"), let d = object(line), d["type"] as? String == "event_msg",
                  let p = d["payload"] as? [String: Any] else { continue }
            switch p["type"] as? String {
            case "task_started": status = status ?? .working
            case "task_complete": status = status ?? .done
            case "turn_aborted": status = status ?? .interrupted
            case "error": status = status ?? .failed
            case "token_count": limit = limit ?? (p["rate_limits"] as? [String: Any]).flatMap(codexLimit)
            default: break
            }
        }
        return (status, limit)
    }

    /// The usage Claude Code in the terminal last fetched, kept in `~/.claude.json`: the fuller of the 5-hour
    /// and weekly windows, and when it was fetched. Nothing else in that file is looked at.
    public static func claudeLimit(_ config: Data, now: Date) -> (limit: AgentLimit, fetchedAt: Date)? {
        guard let root = try? JSONSerialization.jsonObject(with: config) as? [String: Any],
              let cache = root["cachedUsageUtilization"] as? [String: Any],
              let at = (cache["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let windows = (cache["utilization"] as? [String: Any])?["limits"] as? [[String: Any]] else { return nil }
        let iso = ISO8601DateFormatter()
        let found = windows.compactMap { w -> LimitWindow? in
            let kind = w["kind"] as? String ?? ""
            // A weekly limit of one model only: "weekly_opus".
            let model = kind.hasPrefix("weekly_") && kind != "weekly_all" && kind != "weekly_scoped" ? kind.dropFirst(7).capitalized : nil
            guard kind == "session" || kind == "weekly_all" || model != nil,
                  let used = (w["percent"] as? NSNumber)?.doubleValue, let percent = AgentLimit.percent(used) else { return nil }
            let text = (w["resets_at"] as? String)?.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
            let resets = text.flatMap(iso.date(from:))
            let minutes = kind == "session" ? 300 : 10080
            // A window that has been reset since starts from zero.
            if let resets, resets <= now { return LimitWindow(minutes: minutes, usedPercent: 0, resetsAt: nil, only: model) }
            return LimitWindow(minutes: minutes, usedPercent: percent, resetsAt: resets, only: model)
        }
        guard var limit = AgentLimit(windows: found) else { return nil }
        let names = ["Chats": "Чаты", "Other": "Другое"]
        let rows = ((cache["utilization"] as? [String: Any])?["seven_day_breakdown"] as? [String: Any])?["rows"] as? [[String: Any]] ?? []
        limit.weekShares = rows.compactMap { r -> (String, Int)? in
            guard let name = r["display_name"] as? String, let p = (r["percent"] as? NSNumber).flatMap({ AgentLimit.percent($0.doubleValue) }), p > 0
            else { return nil }
            return (names[name] ?? name, p)
        }.sorted { $0.1 > $1.1 }
        return (limit, Date(timeIntervalSince1970: at / 1000))
    }

    /// One line of `codex app-server`: the answer to `account/rateLimits/read` sent with this id.
    public static func codexLimit(answer line: Data, id: Int) -> AgentLimit? {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any], d["id"] as? Int == id,
              let limits = (d["result"] as? [String: Any])?["rateLimits"] as? [String: Any] else { return nil }
        return codexLimit(limits)
    }

    static func codexLimit(_ d: [String: Any]) -> AgentLimit? {
        let windows = ["primary", "secondary"].compactMap { d[$0] as? [String: Any] }.compactMap { w -> LimitWindow? in
            guard let used = ((w["used_percent"] ?? w["usedPercent"]) as? NSNumber).flatMap({ AgentLimit.percent($0.doubleValue) }) else { return nil }
            let minutes = ((w["window_minutes"] ?? w["windowDurationMins"]) as? NSNumber)?.doubleValue ?? 0
            return LimitWindow(minutes: minutes.isFinite && minutes > 0 && minutes < 1e6 ? Int(minutes) : 0, usedPercent: used,
                               resetsAt: ((w["resets_at"] ?? w["resetsAt"]) as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
        }
        var limit = AgentLimit(windows: windows)
        limit?.plan = ((d["plan_type"] ?? d["planType"]) as? String).flatMap { $0.isEmpty ? nil : $0.capitalized }
        return limit
    }

    /// "12 мин", "3 ч", "вчера", "5 дн."
    public static func ago(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "сейчас" }
        if s < 3600 { return "\(Int(s / 60)) мин" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(Int(s / 3600)) ч" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 1 ? "вчера" : "\(days) дн."
    }

    private static func object(_ line: Substring) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }
}

/// What a clipboard entry looks like on its card.
public enum ClipLook: Equatable, Sendable {
    case text, code
    case link(host: String, rest: String)
    case color(String)          // "#RRGGBB"

    public static func of(_ item: ClipItem) -> ClipLook {
        let t = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: #"^#[0-9A-Fa-f]{6}$"#, options: .regularExpression) != nil { return .color(t.uppercased()) }
        if item.kind == .link, let url = URL(string: t), let host = url.host {
            let path = url.path.split(separator: "/").joined(separator: "/")
            return .link(host: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, rest: path)
        }
        let signs = ["{", "};", "();", "=>", "->", "func ", "let ", "const ", "import ", "def ", "class ", "</", "&&", "#!/", "return "]
        return signs.filter(t.contains).count >= 2 ? .code : .text
    }
}
