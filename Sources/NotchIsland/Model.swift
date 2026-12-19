import AppKit
import Combine
import NotchIslandCore
import UniformTypeIdentifiers
import SwiftUI

enum IslandState: Equatable {
    case idle        // looks exactly like the hardware notch
    case music       // small live activity: artwork + equalizer
    case charging    // short peek after plugging in power
    case device      // short peek when a Bluetooth device / drive connects or disconnects
    case color       // short peek after picking a color: swatch + copied HEX
    case expanded    // hover
    case drop        // files are being dragged near the notch → AirDrop target
    case permission  // Claude Code asks for permission: card with Allow / Deny
    case agent       // an agent is working / waiting: pet face around the notch
    case agentPeek   // "готово" / "ждёт ответа"
    case notice      // any other activity, generic look (developer tasks, low battery, disk space…)
}

enum IslandTab: String, CaseIterable, Identifiable {
    case music, apps, shelf, clipboard, agents, tools
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .apps: return "square.grid.2x2.fill"
        case .shelf: return "tray.fill"
        case .clipboard: return "doc.on.clipboard"
        case .agents: return "terminal.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        }
    }
    var title: String {
        switch self {
        case .music: return "Главная"
        case .apps: return "Приложения"
        case .shelf: return "Полка"
        case .clipboard: return "Буфер"
        case .agents: return "Агенты"
        case .tools: return "Инструменты"
        }
    }
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published private(set) var hovering = false
    /// Pointer is over the notch but hasn't expanded it yet: the island "swells" a little.
    @Published private(set) var hoverHint = false
    /// Decides what the collapsed island shows (live activities + timed alerts).
    let activities = IslandActivities.live()
    private var activityObservers: [AnyCancellable] = []
    /// Recently picked colors as "#RRGGBB", newest first (persisted).
    @Published private(set) var colorHistory: [String] = UserDefaults.standard.stringArray(forKey: "colorHistory") ?? []
    private var colorSampler: NSColorSampler?
    /// Files parked on the shelf (persisted between launches).
    @Published private(set) var shelf: [URL] = []
    @Published private(set) var selectedTab: IslandTab =
        IslandTab(rawValue: UserDefaults.standard.string(forKey: "selectedTab") ?? "") ?? .music
    /// Opened with the keyboard shortcut: stays open until the shortcut, a click outside, or a hover-out.
    private(set) var pinnedOpen = false
    /// Quick-launch apps shown under the player (persisted).
    @Published private(set) var apps: [URL] = []
    @Published private(set) var runningBundleIDs: Set<String> = []
    @Published private(set) var frontmostBundleID: String?
    private var appIcons: [URL: NSImage] = [:]
    private var appBundleIDs: [URL: String] = [:]
    /// A file is being dragged *out* of the shelf: keep the island open until the mouse is released.
    private(set) var dragOutActive = false
    var onDragOutEnded: (() -> Void)?
    /// Called every 0.1 s while a shelf file is dragged out (the drag session swallows mouse events).
    var onDragOutTick: (() -> Void)?
    private let devices = DeviceMonitor()
    @Published private(set) var fileDragActive = false
    @Published private(set) var dropNear = false
    @Published private(set) var nowPlaying: NowPlaying? {
        didSet {
            let playing = nowPlaying?.isPlaying == true
            if playing { lastPlayedAt = Date() }
            lyrics.update(nowPlaying, enabled: settings.showLyrics)
            if oldValue?.trackKey != nowPlaying?.trackKey { refreshLiked() }
            guard (oldValue?.isPlaying == true) != playing || (nowPlaying == nil) != (oldValue == nil) else { return }
            musicRest?.cancel()
            guard !playing, nowPlaying != nil, oldValue?.isPlaying == true else {
                return activities.setLive(ActivityID(.music), .music, active: playing)
            }
            // Paused: the cover stays by the notch, dimmed, for a little while.
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.nowPlaying?.isPlaying != true else { return }
                    withAnimation(Self.spring) { self.activities.endLive(ActivityID(.music)) }
                }
            }
            musicRest = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
        }
    }
    private var musicRest: DispatchWorkItem?
    private(set) var lastPlayedAt: Date?
    @Published private(set) var artwork: NSImage? {
        // While the next cover loads the old colours stay, so one flows into the other.
        didSet { if let artwork, artwork !== oldValue { coverPalette = CoverPalette(image: artwork) } }
    }
    @Published private(set) var coverPalette = CoverPalette.silver
    let lyrics = LyricsService()
    private var lyricsObserver: Any?
    /// Is the current track in the user's favourites? nil = unknown (or a video).
    @Published private(set) var liked: Bool?
    /// Screen locked / Low Power Mode: nothing around the notch moves.
    @Published private(set) var screenLocked = false
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// Whose sessions the Agents tab lists (nil = everybody's).
    @Published var agentFilter: CodingAgent?
    private var historyObserver: Any?
    @Published private(set) var battery = Battery.read()

    // Spotify playlist panel
    @Published private(set) var showPlaylist = false
    @Published private(set) var playlist: PlaybackContext?
    @Published private(set) var playlistLoading = false
    @Published private(set) var playlistError: String?
    @Published private(set) var spotifyLoggedIn: Bool
    @Published private(set) var spotifyHasClientID: Bool
    let spotify = SpotifyWeb()

    let media = MediaService()
    let claude = ClaudeMonitor()
    let clipboard = ClipboardHistory()
    let developer = DeveloperMonitor()
    private var eventServer: HookSocketServer?
    /// Screen rectangle of the collapsed island (set by the app delegate), to place popovers under it.
    var islandScreenRect: (() -> CGRect?)?
    private var claudeObserver: Any?
    private var speakerObserver: Any?
    private var settingsObserver: Any?
    let settings = AppSettings.shared
    private var timers: [Timer] = []
    private var artworkKey: String?
    /// Last ~30 covers (≈ a few MB at most): going back to a track shows its cover instantly.
    private var artworkCache = LRUCache<String, NSImage>(capacity: 30)
    private var artworkFailures = FailureMemo<String>(retryAfter: 10 * 60)
    private var playlistTask: Task<Void, Never>?
    private var skipTask: Task<Void, Never>?
    private var mediaFetchInFlight = false
    private var lastCommandAt = Date.distantPast
    private var expectedPlaying: (value: Bool, until: Date)?
    /// After a seek the player may still report the old position for a moment; within this window
    /// a position far from where we jumped is treated as stale.
    private var expectedPosition: (value: Double, until: Date)?
    /// The volume we just set: the next poll may still report the old one.
    private var expectedVolume: (value: Int, until: Date)?
    /// Everything loaded in a player right now (Spotify, Music, a video), one per player.
    private var mediaCandidates: [NowPlaying] = []
    /// Players the island can switch between (the ⇄ button shows when there are two or more).
    @Published private(set) var mediaSources: [MediaSource] = []
    /// The player the island shows: the one you started last or switched to — not a fixed order,
    /// so pausing a video doesn't swap it for a Spotify track that has been paused for an hour.
    private var focusedSource: MediaSource?
    private var playingSources: Set<MediaSource> = []
    /// Players we just paused for you: they may still report "playing" for a moment, which must
    /// not count as you starting them again (or the two would keep pausing each other).
    private var autoPausedAt: [MediaSource: Date] = [:]
    private var lastListReloadKey: String?
    /// Track the queue-skipper is currently heading to (shown with a spinner in the list).
    @Published private(set) var skipTargetID: String?

    init() {
        // An older login without playback-control permission must be redone once.
        spotifyLoggedIn = spotify.isLoggedIn && !spotify.needsReauth
        spotifyHasClientID = spotify.clientID != nil
        speakerObserver = SpeakerLink.shared.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        petAssistantObserver = petAssistant.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        petAssistant.music = PetMusicPlayer(
            search: { [weak self] music in try await self?.petPlay(music) ?? "" },
            sources: { [weak self] in await self?.petMusicSources() ?? [] },
            tracks: { [weak self] source in try await self?.spotify.tracks(of: source) ?? [] },
            play: { [weak self] source, track in try await self?.petPlay(source, track: track) ?? "" },
            quickPlay: { [weak self] name, type in try await self?.petQuickPlay(name, type: type) },
            control: { [weak self] command in self?.petControl(command) ?? "" })
        // Claude Code sends an event for every tool call; the island itself only cares whether agents
        // work, wait or are done (and about permission cards). Re-render only when that changes —
        // the Agents tab observes the monitor directly for the details.
        claudeObserver = claude.$sessions.combineLatest(claude.$permissions)
            .map { sessions, permissions in
                ClaudeSignature(working: sessions.contains { $0.status == .working },
                                waiting: !permissions.isEmpty || sessions.contains { $0.status == .waiting },
                                done: sessions.contains { $0.status == .done },
                                permissions: permissions.map(\.id))
            }
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
        // Toggling what's shown around the notch must re-evaluate the island state right away.
        settingsObserver = settings.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lyrics.update(self.nowPlaying, enabled: self.settings.showLyrics)
                withAnimation(Self.spring) {
                    self.applyActivitySettings()
                    self.objectWillChange.send()
                }
            }
        }
        setUpActivities()
        lyricsObserver = lyrics.$line.removeDuplicates().dropFirst().sink { [weak self] _ in
            // The published value is set right after this: re-render on the next turn.
            DispatchQueue.main.async { withAnimation(Self.spring) { self?.objectWillChange.send() } }
        }
        lyrics.onLoaded = { [weak self] in
            guard let self else { return }
            self.lyrics.update(self.nowPlaying, enabled: self.settings.showLyrics)
        }
        historyObserver = AgentHistoryStore.shared.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    private struct ClaudeSignature: Equatable {
        var working: Bool, waiting: Bool, done: Bool
        var permissions: [UUID]
    }

    // MARK: - Activities

    private func setUpActivities() {
        applyActivitySettings()
        activityObservers = [
            activities.objectWillChange.sink { [weak self] in self?.objectWillChange.send() },
            claude.$sessions.combineLatest(claude.$permissions).sink { [weak self] sessions, permissions in
                let busy = !permissions.isEmpty || sessions.contains { $0.status == .working || $0.status == .waiting }
                self?.activities.setLive(ActivityID(.agent), .agent, active: busy)
            },
        ]
        claude.onPeek = { [weak self] peek in
            self?.post(.agent, peek.project, .agentPeek(peek), duration: 3.5)
            AgentHistoryStore.shared.refresh()
        }
        clipboard.onCopiedBack = { [weak self] item in
            guard let self, !self.isExpanded else { return }
            self.post(.clipboard, "", .notice(Notice(symbol: "doc.on.clipboard", tint: .green, title: "Скопировано",
                                                       detail: item.preview, tab: .clipboard)), duration: 1.8)
        }
    }

    /// What the user switched off in Settings, and their order of live activities.
    private func applyActivitySettings() {
        let s = settings
        activities.isAllowed = { kind in
            switch kind {
            case .music: return s.showCompactMusic
            // Charging and devices have their own switches, checked where the alert is posted;
            // "low battery" is checked there too, so turning it off doesn't silence charging.
            case .battery, .device: return true
            default: return s.isActivityEnabled(kind)
            }
        }
        activities.priorityOverrides = s.livePriorityOverrides
        activities.refresh()
    }

    /// Posts a timed alert with the island's usual animation.
    func post(_ kind: ActivityKind, _ key: String = "", _ payload: IslandActivity, duration: TimeInterval) {
        withAnimation(Self.spring) { activities.post(ActivityID(kind, key), payload, duration: duration) }
    }

    /// Starts/updates (payload) or ends (nil) a live activity.
    func setLive(_ kind: ActivityKind, _ key: String = "", _ payload: IslandActivity?) {
        withAnimation(Self.spring) {
            if let payload { activities.setLive(ActivityID(kind, key), payload) } else { activities.endLive(ActivityID(kind, key)) }
        }
    }

    var currentActivity: IslandActivity? { activities.current?.payload }

    /// System setting "Reduce motion": springs and bounces become short cross-fades.
    nonisolated static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private nonisolated static let gentle = Animation.easeInOut(duration: 0.2)

    /// General state changes (music started, charging peek).
    nonisolated static var spring: Animation { reduceMotion ? gentle : .spring(duration: 0.5, bounce: 0.22) }
    /// Expanding: a little livelier, like the iPhone island.
    nonisolated static var open: Animation { reduceMotion ? gentle : .spring(duration: 0.52, bounce: 0.3) }
    /// Collapsing: critically damped — decelerates smoothly into the notch, no overshoot.
    nonisolated static var close: Animation { reduceMotion ? gentle : .spring(duration: 0.45, bounce: 0) }
    /// Hover "lift", like an app icon under the cursor in the app switcher.
    nonisolated static var hint: Animation { reduceMotion ? gentle : .spring(duration: 0.35, bounce: 0.45) }

    var state: IslandState {
        // Interactive states first: they need the user's hands.
        if fileDragActive && dropNear { return .drop }
        if !claude.permissions.isEmpty { return .permission }
        if hovering { return .expanded }
        // Long menu bar: lasting activities (music, agents) step aside; short alerts still show.
        let base = currentActivity?.state ?? .idle
        if base != .idle, activities.shownAlert == nil, coversMenu(base) { return .idle }
        return base
    }

    var isExpanded: Bool { hovering }
    var isLarge: Bool { state == .expanded || state == .drop || state == .permission }

    var islandSize: CGSize {
        var s = size(for: state)
        if hoverHint && state != .expanded {
            s.width += 22
        }
        return s
    }

    // Expanded layout metrics, shared with the views so the height always fits the content exactly.
    static let inset: CGFloat = 22          // left/right padding of everything inside
    static let expandedWidth: CGFloat = 800
    static let cardInset: CGFloat = 18      // cards of the open island
    static let cardHeight: CGFloat = 176
    static let tabBarHeight: CGFloat = 34
    static let lineHeight: CGFloat = 28     // the text line under the collapsed island
    static let artworkSize: CGFloat = 92
    static let contentTop: CGFloat = 10     // below the header row (its text already sits mid-row)
    static let contentBottom: CGFloat = 14
    static let playlistHeight: CGFloat = 230

    /// Width of each "ear" when only the pet is shown (it sits in the right one).
    static let petEar: CGFloat = 40

    func size(for state: IslandState) -> CGSize {
        switch state {
        case .idle:     return showsPet ? CGSize(width: notchSize.width + Self.petEar, height: notchSize.height)
                                           : notchSize
        // Icons and numbers sit beside the notch; words, when there are any, on one line below it.
        // Lasting states stay as tall as the menu bar (unless lyrics are on), so they don't cover windows.
        case .music:    return compact(ear: agentBesideMusic == nil ? 52 : 64, state)
        case .agent:    return compact(ear: agentBesideMusic == nil ? 60 : 64, state)
        case .charging, .device, .color, .agentPeek, .notice: return compact(ear: 80, state)
        case .drop:     return CGSize(width: max(540, notchSize.width + 350), height: notchSize.height + 112)
        case .permission: return CGSize(width: max(480, notchSize.width + 290), height: notchSize.height + 118)
        case .expanded: return CGSize(width: Self.expandedWidth,
                                     height: notchSize.height + 2 * Self.contentTop + Self.cardHeight + Self.tabBarHeight + Self.contentBottom
                                        + (selectedTab == .music && showPlaylist ? Self.playlistHeight + Self.contentBottom : 0))
        }
    }

    private func compact(ear: CGFloat, _ state: IslandState) -> CGSize {
        CGSize(width: notchSize.width + 2 * ear, height: notchSize.height + (compactLine(state) == nil ? 0 : Self.lineHeight))
    }

    // MARK: - Collapsed island: the line below the notch, the glow

    struct CompactLine: Equatable {
        let text: String
        let color: Color
    }

    /// An agent works while music plays: its icon goes beside the cover.
    var agentBesideMusic: CodingAgent? {
        guard nowPlaying?.isPlaying == true else { return nil }
        return claude.leadingSession?.agent
    }

    func compactLine(_ state: IslandState) -> CompactLine? {
        let quiet = Color.white.opacity(0.85)
        switch (state, currentActivity) {
        case (.music, _), (.agent, _):
            // The track's name only under the pointer — with "open on hover" the whole island opens instead.
            if let np = nowPlaying, np.isPlaying || state == .music {
                if hoverHint, settings.openMode == .click {
                    return CompactLine(text: [np.title, np.artist].filter { !$0.isEmpty }.joined(separator: " · "), color: Color(coverPalette.soft))
                }
                return lyrics.line.map { CompactLine(text: "♪ " + $0, color: Color(coverPalette.soft)) }
            }
            guard hoverHint, let s = claude.leadingSession else { return nil }
            return CompactLine(text: agentTitle(s.id) ?? s.project, color: quiet)
        case (.agentPeek, .agentPeek(let peek)?):
            return CompactLine(text: "\(peek.project) \(peek.text)", color: peek.mood == .attention ? IslandColor.yellow : quiet)
        case (.device, .device(let e)?):
            let detail = e.connected ? (e.battery == nil ? e.detail : nil) : "отключено"
            return CompactLine(text: [e.name, detail].compactMap { $0 }.joined(separator: " · "), color: quiet)
        case (.color, .color(let hex)?):
            return CompactLine(text: "\(hex) скопирован", color: quiet)
        case (.notice, .notice(let n)?):
            // A build that runs for minutes must not cover windows all that time: its name shows on hover.
            guard activities.shownAlert != nil || hoverHint else { return nil }
            return CompactLine(text: n.line, color: quiet)
        default: return nil
        }
    }

    /// The session's name as its app shows it (hooks only know the folder).
    func agentTitle(_ sessionID: String) -> String? {
        AgentHistoryStore.shared.sessions.values.joined().first { $0.agentID == sessionID }?.title
    }

    /// Colour behind the collapsed island.
    var showsGlow: Bool {
        settings.coverGlow && nowPlaying != nil && (state == .music || (state == .agent && nowPlaying?.isPlaying == true))
    }
    var glowOpacity: Double {
        (settings.coverGlowBright ? 0.95 : 0.6) * (nowPlaying?.isPlaying == true ? 1 : 0.4)
    }
    var glowMoves: Bool {
        nowPlaying?.isPlaying == true && !screenLocked && !lowPower && !Self.reduceMotion
            && !(settings.coverGlowSavesBattery && battery.hasBattery && !battery.onAC)
    }

    private func watchPowerAndLock() {
        let dnc = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenLocked = locked }
            }
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }

    // MARK: - Home

    /// Music you listen to (or paused a moment ago) takes Home; a track paused long ago doesn't.
    var homeShowsMusic: Bool {
        guard let np = nowPlaying else { return false }
        return np.isPlaying || (lastPlayedAt.map { Date().timeIntervalSince($0) < 10 * 60 } ?? false)
    }

    // MARK: - Likes

    private func refreshLiked() {
        liked = nil
        guard let np = nowPlaying else { return }
        let key = np.trackKey
        switch np.source {
        case .youtube: return
        case .spotify:
            guard let uri = np.trackURI, uri.hasPrefix("spotify:track:"), spotifyLoggedIn else { return }
            Task { @MainActor in
                let value = try? await spotify.isLiked(uri)
                if nowPlaying?.trackKey == key { liked = value ?? nil }
            }
        case .music:
            Task { @MainActor in
                let value = await media.musicLiked()
                if nowPlaying?.trackKey == key { liked = value }
            }
        }
    }

    func toggleLike() {
        guard let np = nowPlaying, np.source != .youtube else { return }
        let on = !(liked ?? false)
        if np.source == .music {
            media.setMusicLiked(on)
        } else {
            guard spotifyHasClientID else { return SpotifySettings.askClientID(model: self) }
            // Saving to the library needs a permission older logins don't have.
            guard spotify.canLike else { setHovering(false); return spotifyLogin() }
            guard let uri = np.trackURI, uri.hasPrefix("spotify:track:") else { return }
            let key = np.trackKey
            Task { @MainActor in
                do { try await spotify.setLiked(uri, on) } catch {
                    debugLog("like failed: \(error.localizedDescription)")
                    if nowPlaying?.trackKey == key { liked = !on }
                }
            }
        }
        withAnimation(Self.spring) { liked = on }
        if on { react(.happy, for: 2.5) }
    }

    // MARK: - Pet (always visible right of the notch)

    /// Set from the mouse tracker: -1…1 = cursor left/right of the face; nil = too far to care.
    @Published private(set) var petGaze: CGFloat?
    /// A short reaction to something that just happened (see `react`).
    private var reaction: (mood: PetMood, from: Date, until: Date)?
    private var lastPetMood: PetMood?

    /// While the pet is out helping (⌥⇧Space), its spot right of the notch stays empty.
    var showsPet: Bool { settings.petAlwaysVisible && !petAssistant.isOpen && menuRoom.right >= Self.petEar }

    /// Room the active app's menus leave beside the notch (see MenuBarWatcher): what doesn't fit steps aside.
    @Published private(set) var menuRoom = MenuBarWatcher.Room()
    func setMenuRoom(_ room: MenuBarWatcher.Room) {
        guard room != menuRoom else { return }
        withAnimation(Self.spring) { menuRoom = room }
    }

    /// A lasting compact state whose ears would cover menu titles.
    private func coversMenu(_ s: IslandState) -> Bool {
        let ear = (size(for: s).width - notchSize.width) / 2
        return ear > min(menuRoom.left, menuRoom.right)
    }

    /// Horizontal offset of the island from the notch centre: at rest the pet only needs the right ear,
    /// so the island doesn't cover the menu bar left of the notch.
    var islandShift: CGFloat { state == .idle && showsPet ? Self.petEar / 2 : 0 }
    let petAssistant = PetAssistant.shared
    private var petAssistantObserver: Any?

    var petMood: PetMood {
        if let mood = petAssistant.earMood { return mood }
        // Shelf story: mouth open while a file is dragged, chewing when it lands, full cheeks while it sits there.
        if fileDragActive { return .hungry }
        if Date() < munchUntil { return .munching }
        if claude.isAnyWaiting { return .attention }
        if claude.isAnyWorking { return .working }
        // Only a short burst of joy: a finished Claude session stays "done" for minutes, and a face
        // frozen in ^ ^ for that long stops blinking, dancing and sleeping.
        if let r = reaction, Date() >= r.from, Date() < r.until { return r.mood }
        // Music beats a full mouth (the shelf may stay full for days); a full mouth beats a nap.
        if nowPlaying?.isPlaying == true { return .dancing }
        if !shelf.isEmpty { return .full }
        if isSleepy { return .sleeping }
        return .idle
    }

    /// Where music is shown: on pause the pet rests instead of staring.
    var restingPetMood: PetMood {
        let mood = petMood
        guard let np = nowPlaying, !np.isPlaying, mood == .idle || mood == .full else { return mood }
        return .sleeping
    }

    /// Claude Code sessions in progress: satellites around the icosahedron.
    var petAgents: Int { claude.sessions.filter { $0.status == .working || $0.status == .waiting }.count }

    /// What the cat wears right now: glasses while builds/agents work, a nightcap when asleep,
    /// otherwise a seasonal hat.
    var petAccessories: Set<CatAccessory> {
        guard settings.petAccessories else { return [] }
        var set = Set<CatAccessory>()
        if claude.isAnyWorking || developer.tracker.running.contains(where: { $0.category != .server }) { set.insert(.glasses) }
        if petMood == .sleeping {
            set.insert(.nightcap)
        } else {
            switch PetSeasonHat.on(Date()) {
            case .witch: set.insert(.witchHat)
            case .santa: set.insert(.santaHat)
            case .beanie: set.insert(.beanie)
            case nil: break
            }
        }
        return set
    }

    /// The cat chews for a moment after a file lands on the shelf.
    private var munchUntil = Date.distantPast
    private func munch() {
        munchUntil = Date().addingTimeInterval(1.5)
        objectWillChange.send()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) { [weak self] in self?.objectWillChange.send() }
    }

    /// Nobody has touched the Mac for 5 minutes, or it's the middle of the night.
    private var isSleepy: Bool {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle > 5 * 60 { return true }
        guard settings.petSleepsAtNight else { return false }
        // At night it dozes off sooner — but not while you're actually using the Mac.
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 1 && hour < 6 && idle > 60
    }

    func setPetGaze(_ gaze: CGFloat?) {
        // Any mouse movement wakes a sleeping pet right away (not on the next periodic check).
        if lastPetMood == .sleeping { checkPetMood() }
        guard gaze != petGaze else { return }
        petGaze = gaze
    }

    /// A short happy hop: file shelved, color copied, AirDrop sent…
    func cheer() { react(.happy, for: 2.5) }

    /// The cat reacts to an event for a few seconds. `after`: wait for an alert that covers the cat
    /// (device, battery, build…) to go away first, so the reaction is actually seen.
    func react(_ mood: PetMood, for seconds: TimeInterval, after delay: TimeInterval = 0) {
        let from = Date().addingTimeInterval(delay)
        reaction = (mood, from, from.addingTimeInterval(seconds))
        objectWillChange.send()
        for t in [delay, delay + seconds] where t > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.05) { [weak self] in self?.objectWillChange.send() }
        }
    }

    /// Moods that change with time (sleep) don't trigger a re-render by themselves — check now and then.
    private func checkPetMood() {
        let mood = petMood
        guard mood != lastPetMood else { return }
        lastPetMood = mood
        objectWillChange.send()
    }

    var topRadius: CGFloat { isLarge ? 14 : 6 }
    var bottomRadius: CGFloat {
        if isLarge { return 34 }
        return compactLine(state) == nil ? 12 : 18
    }

    func start() {
        claude.start()
        developer.attach(to: self)
        startEventServer()
        loadShelf()
        loadApps()
        PetProactive.shared.start(model: self)
        devices.onEvent = { [weak self] event in self?.showDevicePeek(event) }
        devices.start()
        refreshMedia()
        startMediaObservers()
        // Power source changes are pushed by IOKit — no polling.
        power.onChange = { [weak self] in self?.refreshBattery() }
        power.start()
        startSystemActivities()
        watchPowerAndLock()
        AgentHistoryStore.shared.onAlmostOut = { [weak self] agent, limit in
            guard let self, self.settings.agentLimitAlert else { return }
            let reset = limit.resetText(now: Date()).map { ", " + $0 } ?? ""
            self.post(.agent, "limit", .notice(Notice(symbol: "gauge.with.needle", title: "Лимит \(agent.name) почти кончился" + reset,
                                                      detail: "\(limit.usedPercent)%", tab: .agents, agent: agent)), duration: 5)
        }
        AgentHistoryStore.shared.start()
        let mood = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPetMood() }
        }
        mood.tolerance = 1
        timers.append(mood)
    }

    // MARK: - Local events (Claude Code hooks + Developer Mode)

    private func startEventServer() {
        eventServer = HookSocketServer { [weak self] data, event, fd in
            let isDev = DevEventParser.isDevEvent(event)
            let isPolygon = PolygonEventParser.isPolygonEvent(event)
            // JSON objects aren't Sendable; they are only read on the main actor from here on.
            nonisolated(unsafe) let event = event
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { Darwin.close(fd); return }
                    if isDev {
                        self.developer.receive(data, connection: fd)
                    } else if isPolygon {
                        self.receivePolygon(event, connection: fd)
                    } else {
                        self.claude.handleHookEvent(event, connection: fd)
                    }
                }
            }
        }
        eventServer?.start()
    }

    // MARK: - Media observation

    private let power = PowerSourceMonitor()
    private var lowBattery = LowBatteryWatcher()
    private let disk = DiskSpaceMonitor()
    private let downloads = DownloadsWatcher()
    let calendar = CalendarMonitor()
    private var systemObservers: [AnyCancellable] = []
    private var lastMediaPoll = Date.distantPast
    private var mediaNotifyWork: DispatchWorkItem?

    /// Both players announce every play/pause/track change with a distributed notification, so the
    /// island learns about changes right away. Polling remains only as a safety net and to correct
    /// the extrapolated position: every second while the player is on screen, rarely otherwise.
    private func startMediaObservers() {
        let dnc = DistributedNotificationCenter.default()
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mediaDidNotify() }
            }
        }
        // Videos in a browser (YouTube): the bridge pushes every change, no polling needed.
        media.browser.onChange = { [weak self] in self?.mediaDidNotify() }
        media.browser.start()
        let poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollMediaIfDue() }
        }
        poll.tolerance = 0.3
        timers.append(poll)
    }

    /// Coalesces bursts (Spotify sends several notifications per track change).
    private func mediaDidNotify() {
        mediaNotifyWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshMedia() } }
        mediaNotifyWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private var mediaPollInterval: TimeInterval {
        let playing = nowPlaying?.isPlaying == true
        if isExpanded && selectedTab == .music { return playing ? 1 : 3 }
        if FloatingPlayer.shared.isOpen { return 3 }
        if playing { return 10 }
        // Player running but paused, or nothing at all: a launch/quit/play arrives as a notification.
        return 30
    }

    private func pollMediaIfDue() {
        guard Date().timeIntervalSince(lastMediaPoll) >= mediaPollInterval else { return }
        refreshMedia()
    }

    /// Tabs worth showing: switched-off features don't take a place in the bar.
    var visibleTabs: [IslandTab] {
        IslandTab.allCases.filter { $0 != .clipboard || settings.clipboardEnabled }
    }

    /// Like the built-in island: opening shows what's live right now (music, agents);
    /// with nothing going on, the tab you were on last time.
    private func liveTab() -> IslandTab? {
        if claude.isAnyWaiting { return .agents }
        switch currentActivity?.state {
        case .music: return .music
        case .agent: return .music   // Home lists the working sessions
        default:
            if case .notice(let n) = currentActivity { return n.tab }   // e.g. a running build → Agents
            return nil
        }
    }

    func setHovering(_ value: Bool) {
        guard value != hovering else { return }
        if value {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            AgentHistoryStore.shared.refresh()
            if let tab = liveTab() { selectedTab = tab; if tab != .music { showPlaylist = false } }
            if !visibleTabs.contains(selectedTab) { selectedTab = .music }
        }
        withAnimation(value ? Self.open : Self.close) {
            hovering = value
            hoverHint = false
            if !value { showPlaylist = false; pinnedOpen = false }
        }
    }

    /// Next (+1) or previous (-1) tab — a two-finger swipe on the open island.
    func selectAdjacentTab(_ step: Int) {
        let tabs = visibleTabs
        guard let i = tabs.firstIndex(of: selectedTab) else { return }
        let j = i + step
        guard tabs.indices.contains(j) else { return }
        selectTab(tabs[j])
    }

    func selectTab(_ tab: IslandTab) {
        guard tab != selectedTab else { return }
        switch tab {
        case .music: Usage.track(.tabMusic)
        case .apps: Usage.track(.tabApps)
        case .shelf: Usage.track(.tabShelf)
        case .clipboard: Usage.track(.tabClipboard)
        case .agents: Usage.track(.tabAgents)
        case .tools: Usage.track(.tabTools)
        }
        withAnimation(Self.spring) {
            selectedTab = tab
            if tab != .music { showPlaylist = false }
        }
        UserDefaults.standard.set(tab.rawValue, forKey: "selectedTab")
    }

    /// Click on the collapsed island. While an alert is shown, open the tab it belongs to
    /// (like tapping a live activity on iPhone); otherwise keep the tab the user left.
    func openFromClick() {
        // The pet's own offer: open the pet with the request instead of the island.
        if let alert = activities.shownAlert, case .notice(let n) = alert.payload, let request = n.petRequest {
            Usage.track(.petOfferAccepted)
            withAnimation(Self.spring) { activities.dismiss(alert.id) }
            setHoverHint(false)
            PetPanelController.shared.open()
            petAssistant.ask(request)
            return
        }
        // A file that just flew in: open it.
        if let alert = activities.shownAlert, case .notice(let n) = alert.payload, let file = n.file {
            withAnimation(Self.spring) { activities.dismiss(alert.id) }
            setHoverHint(false)
            NSWorkspace.shared.open(file)
            return
        }
        Usage.track(.islandOpenedClick)
        if let alert = activities.shownAlert, let tab = Self.tab(for: alert.payload) { selectTab(tab) }
        setHovering(true)
    }

    private static func tab(for activity: IslandActivity) -> IslandTab? {
        switch activity {
        case .agentPeek: return .agents
        case .color: return .tools
        case .notice(let n): return n.tab
        default: return nil
        }
    }

    /// After sleep: state polled from the outside world may be stale.
    func systemDidWake() {
        react(.waking, for: 2.6)
        refreshMedia()
        refreshBattery()
        checkPetMood()
        disk.check()
        calendar.reschedule()
    }

    /// Keyboard shortcut: open (and keep open) or close the island.
    func toggleFromHotKey() {
        Usage.track(.islandOpenedHotKey)
        if hovering {
            setHovering(false)
        } else {
            setHovering(true)
            pinnedOpen = true
        }
    }

    /// Once the pointer has been over the island, normal hover rules take over again.
    func unpin() { pinnedOpen = false }

    func setHoverHint(_ value: Bool) {
        guard value != hoverHint, !hovering else { return }
        withAnimation(Self.hint) { hoverHint = value }
    }

    // MARK: - Media

    /// Health of each player integration (Automation denied, hung player → back off).
    private var mediaHealth: [MediaSource: MediaHealth] = [:]
    /// Shown in the player when a player can't be asked (instead of a silent "nothing playing").
    @Published private(set) var mediaProblem: MediaProblem?

    enum MediaProblem: Equatable {
        case denied(MediaSource)
        case unavailable(MediaSource)
    }

    func refreshMedia() {
        guard !mediaFetchInFlight else { return }
        mediaFetchInFlight = true
        lastMediaPoll = Date()
        let startedAt = Date()
        let now = Date()
        let skip = Set(MediaSource.allCases.filter { !(mediaHealth[$0]?.canAttempt(at: now) ?? true) })
        media.fetchAsync(skipping: skip) { [weak self] poll in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.mediaFetchInFlight = false
                // A poll that started before the last command reports the old state — drop it, or the
                // play/pause icon would briefly flip back. Poll again instead.
                if startedAt < self.lastCommandAt {
                    self.refreshMedia()
                    return
                }
                self.recordHealth(poll.access)
                // The shown player was skipped this time (backing off): keep what we know about it.
                var candidates = poll.candidates
                if let current = self.nowPlaying, skip.contains(current.source),
                   !candidates.contains(where: { $0.source == current.source }) {
                    candidates.append(current)
                }
                self.apply(self.choose(from: candidates))
            }
        }
    }

    /// Snapshot mode needs the result right away.
    func refreshMediaNow() { apply(choose(from: media.fetch().candidates)) }

    /// Picks what the island shows. A player that has just started takes focus (and, with
    /// "one at a time", pauses the others); otherwise the focused player stays, playing or not.
    private func choose(from candidates: [NowPlaying]) -> NowPlaying? {
        var candidates = candidates
        let now = Date()
        autoPausedAt = autoPausedAt.filter { now.timeIntervalSince($0.value) < 2.5 }
        let playing = Set(candidates.filter(\.isPlaying).map(\.source)).subtracting(autoPausedAt.keys)
        let started = playing.subtracting(playingSources)
        playingSources = playing
        if let source = started.first(where: { $0 != focusedSource }) ?? started.first {
            focusedSource = source
            if settings.onePlayerAtATime {
                for other in playing where other != source {
                    media.pause(other)
                    autoPausedAt[other] = now
                    playingSources.remove(other)
                    if let i = candidates.firstIndex(where: { $0.source == other }) { candidates[i].isPlaying = false }
                }
            }
        }
        for source in autoPausedAt.keys {
            if let i = candidates.firstIndex(where: { $0.source == source }) { candidates[i].isPlaying = false }
        }
        mediaCandidates = candidates
        let sources = candidates.map(\.source)
        if sources != mediaSources { withAnimation(Self.spring) { mediaSources = sources } }
        let chosen = candidates.first { $0.source == focusedSource }
            ?? candidates.first(where: \.isPlaying) ?? candidates.first
        if let chosen { focusedSource = chosen.source }
        return chosen
    }

    /// ⇄ in the player: show the next player (e.g. the paused video instead of Spotify).
    func switchMediaSource() {
        guard mediaCandidates.count > 1 else { return }
        let i = mediaCandidates.firstIndex { $0.source == nowPlaying?.source } ?? -1
        let next = mediaCandidates[(i + 1) % mediaCandidates.count]
        focusedSource = next.source
        expectedPlaying = nil
        apply(next)
        refreshMedia()
    }

    private func recordHealth(_ access: [MediaSource: PlayerAccess]) {
        let now = Date()
        for (source, result) in access {
            var h = mediaHealth[source] ?? MediaHealth()
            if h.record(result, at: now) { debugLog("media: \(source.rawValue) is now \(h.state)") }
            mediaHealth[source] = h
        }
        let problem: MediaProblem? = MediaSource.allCases.lazy.compactMap { source -> MediaProblem? in
            switch self.mediaHealth[source]?.state {
            case .denied: return .denied(source)
            case .unavailable: return .unavailable(source)
            default: return nil
            }
        }.first
        if problem != mediaProblem { mediaProblem = problem }
    }

    /// Opens Privacy & Security → Automation, where access to Spotify/Music is granted.
    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
        // Check again as soon as the user comes back.
        for s in MediaSource.allCases { mediaHealth[s]?.retrySoon() }
    }

    private func apply(_ polled: NowPlaying?) {
        var np = polled
        // Spotify keeps reporting "playing" for ~300 ms after a pause command. Within a short window
        // after ⏯ we trust the state we just set; if the player still disagrees afterwards, it wins.
        if let expected = expectedPlaying, var p = np, p.trackKey == nowPlaying?.trackKey {
            if p.isPlaying == expected.value {
                expectedPlaying = nil                       // confirmed
            } else if Date() < expected.until {
                p.isPlaying = expected.value                // late report — keep our state
                p.position = nowPlaying?.position(at: Date()) ?? p.position
                p.fetchedAt = Date()
                np = p
            } else {
                expectedPlaying = nil                       // the command really didn't take
            }
        }
        if let expected = expectedPosition, var p = np, p.trackKey == nowPlaying?.trackKey {
            let target = expected.value + (p.isPlaying ? Date().timeIntervalSince(expected.until.addingTimeInterval(-1.5)) : 0)
            if abs(p.position(at: Date()) - target) < 2 {
                expectedPosition = nil                      // the player got there
            } else if Date() < expected.until {
                p.position = nowPlaying?.position(at: Date()) ?? p.position
                p.fetchedAt = Date()
                np = p
            } else {
                expectedPosition = nil
            }
        }
        if let expected = expectedVolume, var p = np, p.source == nowPlaying?.source {
            if abs((p.volume ?? -10) - expected.value) <= 1 || Date() >= expected.until {   // Spotify often lands one below
                expectedVolume = nil
            } else {
                p.volume = expected.value
                np = p
            }
        }
        if np != nowPlaying {
            withAnimation(Self.spring) {
                nowPlaying = np
                if np?.source == .youtube { showPlaylist = false }
            }
        }
        guard let np else {
            artworkKey = nil
            if artwork != nil { artwork = nil }
            return
        }
        // The track moved somewhere outside the list we show (user picked another playlist) → reload.
        // Reload only once per track change — a track we can't match must not cause a reload loop.
        if showPlaylist, !playlistLoading, skipTask == nil, let list = playlist,
           np.trackKey != lastListReloadKey,
           Self.index(of: np.trackURI, name: np.title, in: list.tracks) == nil {
            lastListReloadKey = np.trackKey
            loadPlaylist()
        }
        if np.trackKey != artworkKey {
            artworkKey = np.trackKey
            let key = np.trackKey
            // Recently seen covers come from memory: no request, no placeholder flash.
            if let cached = artworkCache.value(for: key) {
                withAnimation(.easeInOut(duration: 0.2)) { artwork = cached }
                return
            }
            // A cover that failed recently (e.g. the CDN is unreachable) isn't retried on every poll.
            guard artworkFailures.shouldTry(key, now: Date()) else {
                if artwork != nil { artwork = nil }
                coverPalette = .silver
                return
            }
            if artwork != nil { withAnimation(.easeInOut(duration: 0.2)) { artwork = nil } }   // placeholder while loading
            media.loadArtwork(for: np) { [weak self] image in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let image { self.artworkCache.set(image, for: key) } else { self.artworkFailures.failed(key, now: Date()) }
                    // Setting the same value would still publish a change and re-render the island.
                    guard self.artworkKey == key, image != nil || self.artwork != nil else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { self.artwork = image }
                    if image == nil { self.coverPalette = .silver }
                }
            }
        }
    }

    func perform(_ command: MediaCommand) {
        Usage.track(.musicControl)
        guard var np = nowPlaying else { return }
        lastCommandAt = Date()
        media.send(command, to: np.source)
        if command == .playPause {
            // Flip the icon right away; the next poll confirms it.
            np.position = np.position(at: Date())
            np.fetchedAt = Date()
            np.isPlaying.toggle()
            expectedPlaying = (np.isPlaying, Date().addingTimeInterval(1.0))
            withAnimation(.easeOut(duration: 0.15)) { nowPlaying = np }
        }
        // Ask again shortly so the UI reflects the new state without waiting a full second.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.refreshMedia() }
    }

    /// Jumps to `seconds` in the playing track (the progress bar was dragged or clicked).
    func seek(to seconds: Double) {
        guard var np = nowPlaying, np.duration > 0 else { return }
        Usage.track(.musicControl)
        let t = min(max(0, seconds), np.duration)
        lastCommandAt = Date()
        media.seek(np.source, to: t)
        np.position = t
        np.fetchedAt = Date()
        expectedPosition = (t, Date().addingTimeInterval(1.5))
        nowPlaying = np
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refreshMedia() }
    }

    /// Sets the player's own volume (0…100) — the volume slider in the music tab.
    func setVolume(_ volume: Int) {
        guard var np = nowPlaying, np.volume != nil else { return }
        let v = min(max(volume, 0), 100)
        guard v != np.volume else { return }
        lastCommandAt = Date()
        media.setVolume(v, for: np.source)
        np.volume = v
        expectedVolume = (v, Date().addingTimeInterval(1.5))
        nowPlaying = np
    }

    // MARK: - Spotify playlist

    /// Finds the playing track in a list: by ID, by the ID Spotify relinked it from, then by title.
    static func index(of uri: String?, name: String?, in tracks: [PlaylistTrack]) -> Int? {
        if let uri, let i = tracks.firstIndex(where: { $0.uri == uri || $0.linkedURI == uri }) { return i }
        guard let name = name?.lowercased(), !name.isEmpty else { return nil }
        return tracks.firstIndex { $0.name.lowercased() == name }
    }

    func togglePlaylist() {
        if !showPlaylist { Usage.track(.playlistOpened) }
        withAnimation(Self.open) { showPlaylist.toggle() }
        if showPlaylist { loadPlaylist(onlyIfStale: true) }
    }

    func loadPlaylist(onlyIfStale: Bool = false) {
        if onlyIfStale, let list = playlist, let np = nowPlaying,
           Self.index(of: np.trackURI, name: np.title, in: list.tracks) != nil { return }
        if nowPlaying?.source == .music {
            loadMusicPlaylist()
            return
        }
        if nowPlaying?.source == .youtube { return }   // a video has no playlist we can read
        guard spotifyHasClientID, spotifyLoggedIn else { return }
        playlistTask?.cancel()
        playlistLoading = true
        playlistError = nil
        playlistTask = Task { @MainActor in
            do {
                let ctx = try await spotify.currentContext()
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.2)) { playlist = ctx }
            } catch SpotifyError.notLoggedIn {
                spotifyLoggedIn = false
            } catch {
                if !Task.isCancelled { playlistError = error.localizedDescription }
            }
            playlistLoading = false
        }
    }

    /// Apple Music: AppleScript exposes the current playlist directly — no login, no API limits.
    private func loadMusicPlaylist() {
        playlistTask?.cancel()
        playlistLoading = true
        playlistError = nil
        let media = self.media
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ctx = media.musicContext()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                guard let self else { return }
                self.playlistLoading = false
                if let ctx {
                    withAnimation(.easeInOut(duration: 0.2)) { self.playlist = ctx }
                } else {
                    self.playlistError = "«Музыка» не отдала текущий плейлист — так бывает с радио и подборками, не добавленными в медиатеку"
                }
                }
            }
        }
    }

    /// Pet: "включи …". Finds it through the Web API and starts it in the Spotify app.
    func petPlay(_ music: PetMusic) async throws -> String {
        guard spotifyLoggedIn else {
            // Without a Spotify login there is no search API: at least open Spotify's own search.
            let q = music.query.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            if let url = URL(string: "spotify:search:\(q)") { NSWorkspace.shared.open(url) }
            return "Открыл поиск в Spotify. Чтобы я включал музыку сам, подключи Spotify в настройках NotchIsland."
        }
        guard let hit = try await spotify.search(music.query, type: music.type.rawValue) else {
            throw PetMusicError("В Spotify ничего не нашлось по «\(music.query)»")
        }
        guard await spotifyStart(hit.uri) else {
            throw PetMusicError("Нашёл «\(hit.title)», но Spotify не начал играть")
        }
        try? await Task.sleep(for: .milliseconds(400))
        refreshMedia()
        return hit.subtitle.isEmpty ? hit.title : "\(hit.title) — \(hit.subtitle)"
    }

    /// Starts something in Spotify without bringing it to the front: Web API first (silent, Premium),
    /// AppleScript as a fallback — after which Spotify is hidden and your app gets focus back.
    private func spotifyStart(_ uri: String, context: String? = nil) async -> Bool {
        guard await media.launchSpotifyHidden() else { return false }
        if spotifyLoggedIn {
            do {
                if uri.hasPrefix("spotify:track:") || uri.hasPrefix("spotify:episode:") {
                    try await spotify.play(trackURI: uri, contextURI: context)
                } else {
                    try await spotify.play(contextURI: uri)
                }
                return true
            } catch {
                debugLog("pet: web play failed (\(error.localizedDescription)) → AppleScript")
            }
        }
        let front = NSWorkspace.shared.frontmostApplication
        let ok = await media.playSpotifyScript(uri: uri, context: context)
        if front?.bundleIdentifier != MediaSource.spotify.bundleID {
            try? await Task.sleep(for: .milliseconds(300))
            NSRunningApplication.runningApplications(withBundleIdentifier: MediaSource.spotify.bundleID).first?.hide()
            front?.activate()
        }
        return ok
    }

    /// "включи <name>": a playlist/album of yours with that name, else the best Spotify match.
    func petQuickPlay(_ name: String, type: PetMusic.Kind?) async throws -> String? {
        guard spotifyLoggedIn else { return nil }   // no search without a login: let Claude handle it
        let wanted = SpotifyWeb.normalized(name)
        if type == nil || type == .playlist || type == .album {
            let library = await petMusicSources()
            let match = library.first { SpotifyWeb.normalized($0.name) == wanted }
                ?? (wanted.count >= 4 ? library.first { SpotifyWeb.normalized($0.name).hasPrefix(wanted) } : nil)
            if let match { return try await petPlay(match, track: nil) }
        }
        let found: SpotifyWeb.SearchHit?
        if let type { found = try await spotify.search(name, type: type.rawValue) } else { found = try await spotify.searchBest(name) }
        guard let found, !found.uri.isEmpty else { return nil }
        guard await spotifyStart(found.uri) else { throw PetMusicError("Нашёл «\(found.title)», но Spotify не начал играть") }
        try? await Task.sleep(for: .milliseconds(400))
        refreshMedia()
        return found.subtitle.isEmpty ? found.title : "\(found.title) — \(found.subtitle)"
    }

    func petControl(_ command: PetQuickIntent.Media) -> String {
        let playing = nowPlaying?.isPlaying == true
        switch command {
        case .pause:
            if playing { perform(.playPause) }
            return "Пауза"
        case .resume:
            if !playing { perform(.playPause) }
            return "Играет дальше"
        case .next:
            perform(.next)
            return "Следующий трек"
        case .previous:
            perform(.previous)
            return "Предыдущий трек"
        }
    }

    private var petSourcesCache: (at: Date, sources: [PetMusicSource])?

    /// "@" tags for the pet; the library rarely changes, so it's fetched at most every 5 minutes.
    func petMusicSources() async -> [PetMusicSource] {
        guard spotifyLoggedIn else { return [] }
        if let cache = petSourcesCache, Date().timeIntervalSince(cache.at) < 300 { return cache.sources }
        do {
            let sources = try await spotify.librarySources()
            petSourcesCache = (Date(), sources)
            debugLog("pet: library liked=\(sources.filter { $0.kind == .liked }.count) playlists=\(sources.filter { $0.kind == .playlist }.count) albums=\(sources.filter { $0.kind == .album }.count)")
            return sources
        } catch {
            debugLog("pet: library failed: \(error.localizedDescription)")
            return petSourcesCache?.sources ?? []
        }
    }

    func petPlay(_ source: PetMusicSource, track: PlaylistTrack?) async throws -> String {
        let ok = await spotifyStart(track?.uri ?? source.uri, context: track == nil ? nil : source.uri)
        guard ok else { throw PetMusicError("Spotify не начал играть «\(source.name)»") }
        try? await Task.sleep(for: .milliseconds(400))
        refreshMedia()
        guard let track else { return source.name }
        return "\(track.name) — \(track.artist) · из «\(source.name)»"
    }

    func play(_ track: PlaylistTrack) {
        Usage.track(.trackChosen)
        guard let list = playlist else { return }
        if track.uri.hasPrefix("music:") {
            media.playMusicTrack(uri: track.uri)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refreshMedia() }
            return
        }
        if list.uri == nil {
            skipInQueue(to: track, in: list)
            return
        }
        Task { @MainActor in
            do {
                try await spotify.play(trackURI: track.uri, contextURI: list.uri)
                try? await Task.sleep(for: .milliseconds(350))
                refreshMedia()
                try? await Task.sleep(for: .seconds(1))
                debugLog("after play: \(await spotify.playerSummary())")
            } catch SpotifyError.notLoggedIn {
                spotifyLoggedIn = false
            } catch {
                playlistError = error.localizedDescription
            }
        }
    }

    /// Queue view (context Spotify won't let us read or start remotely): reach the chosen track by
    /// pressing next/previous — exactly what Spotify would play anyway.
    /// The loop re-checks the real current track after every step, so a new click simply changes
    /// the target mid-way (you can change your mind, or click the playing track to stop).
    private func skipInQueue(to track: PlaylistTrack, in list: PlaybackContext) {
        guard list.tracks.contains(where: { $0.id == track.id }) else { return }
        skipTargetID = track.id
        guard skipTask == nil else { return }   // running loop picks up the new target

        skipTask = Task { @MainActor in
            var steps = 0
            while let targetID = skipTargetID, steps < 100 {
                guard let list = playlist,
                      let target = list.tracks.firstIndex(where: { $0.id == targetID }),
                      case let now = media.currentSpotifyTrack(),
                      let current = Self.index(of: now.uri, name: now.name, in: list.tracks),
                      current != target else { break }
                let forward = target > current
                // "Previous" first restarts the current track, so rewind it before stepping back.
                if !forward { media.seekToStart(.spotify) }
                media.send(forward ? .next : .previous, to: .spotify)
                steps += 1
                // Wait until Spotify has actually switched (up to ~0.6 s) before deciding the next step.
                for _ in 0..<12 {
                    try? await Task.sleep(for: .milliseconds(50))
                    if media.currentSpotifyTrack().uri != now.uri { break }
                }
            }
            if steps == 0 {
                let now = media.currentSpotifyTrack()
                debugLog("queue skip: current \(now.uri ?? "-") «\(now.name ?? "")» not found in list")
            }
            debugLog("queue skip done after \(steps) step(s)")
            skipTargetID = nil
            skipTask = nil
            refreshMedia()
            try? await Task.sleep(for: .milliseconds(500))
            loadPlaylist()   // the queue shifted; refetch it
        }
    }

    func spotifyLogin() {
        spotify.login { [weak self] error in
            guard let self else { return }
            self.spotifyLoggedIn = self.spotify.isLoggedIn && !self.spotify.needsReauth
            self.playlistError = error?.localizedDescription
            if error == nil { self.loadPlaylist(); self.refreshLiked() }
        }
    }

    func spotifyLogout() {
        spotify.logout()
        spotifyLoggedIn = false
        playlist = nil
    }

    func setSpotifyClientID(_ id: String?) {
        spotify.clientID = id
        spotifyHasClientID = spotify.clientID != nil
    }

    // MARK: - Drag & drop → AirDrop

    func setFileDrag(_ active: Bool) {
        guard active != fileDragActive else { return }
        withAnimation(active ? Self.open : Self.close) {
            fileDragActive = active
            if !active { dropNear = false }
        }
    }

    func setDropNear(_ near: Bool) {
        guard near != dropNear else { return }
        if near { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        withAnimation(near ? Self.open : Self.close) {
            dropNear = near
            if near { hovering = false; hoverHint = false }
        }
    }

    /// Collects the dropped file URLs and hands them to the system AirDrop sheet.
    func airDrop(_ providers: [NSItemProvider]) {
        Self.loadFileURLs(providers) { [weak self] urls in
            self?.setFileDrag(false)
            self?.airDrop(urls: urls)
        }
    }

    func airDrop(urls: [URL]) {
        Usage.track(.airDrop)
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
        cheer()
    }

    private static func loadFileURLs(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var urls: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    if let url, url.isFileURL { urls.append(url) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { completion(urls) }
    }

    // MARK: - Shelf

    private static let shelfKey = "shelfPaths"

    func addToShelf(_ providers: [NSItemProvider]) {
        Self.loadFileURLs(providers) { [weak self] urls in
            guard let self else { return }
            self.setFileDrag(false)
            self.addToShelf(urls: urls)
        }
    }

    func addToShelf(urls: [URL]) {
        let new = urls.filter { !shelf.contains($0) }
        withAnimation(Self.spring) { shelf.append(contentsOf: new) }
        if !new.isEmpty { Usage.track(.shelfAdded); selectTab(.shelf); munch() }
        saveShelf()
    }

    func removeFromShelf(_ url: URL) {
        withAnimation(Self.spring) { shelf.removeAll { $0 == url } }
        saveShelf()
    }

    func clearShelf() {
        withAnimation(Self.spring) { shelf.removeAll() }
        saveShelf()
    }

    /// Snapshot mode only: fill lists with sample data without touching what's saved.
    func fillMusicForSnapshots(_ np: NowPlaying?, cover: NSImage?, liked: Bool? = nil) {
        nowPlaying = np
        artwork = cover
        self.liked = liked
        if np == nil { lastPlayedAt = nil }
    }

    func fillForSnapshots(shelf: [URL], apps: [URL], colors: [String]) {
        self.shelf = shelf
        self.apps = apps
        self.colorHistory = colors
    }

    private func loadShelf() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.shelfKey) ?? []
        // Files that were moved or deleted since are dropped silently.
        shelf = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func saveShelf() {
        UserDefaults.standard.set(shelf.map(\.path), forKey: Self.shelfKey)
    }

    func beginDragOut() {
        guard !dragOutActive else { return }
        dragOutActive = true
        onDragOutTick?()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else {
                MainActor.assumeIsolated { self?.onDragOutTick?() }
                return
            }
            timer.invalidate()
            MainActor.assumeIsolated {
                self?.dragOutActive = false
                self?.onDragOutEnded?()
            }
        }
    }

    // MARK: - App launcher

    private static let appsKey = "launcherApps"

    func addApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Добавить"
        panel.message = "Выбери приложения для быстрого запуска из острова"
        // The open island floats above normal windows and would cover the picker: get out of the way.
        // Not runModal: a modal loop also freezes the island's timers, so it couldn't collapse.
        setHovering(false)
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, response == .OK else { return }
                let new = panel.urls.filter { !self.apps.contains($0) }
                withAnimation(Self.spring) { self.apps.append(contentsOf: new) }
                self.saveApps()
            }
        }
        panel.orderFrontRegardless()
    }

    func removeApp(_ url: URL) {
        withAnimation(Self.spring) { apps.removeAll { $0 == url } }
        saveApps()
    }

    func moveApp(_ url: URL, by offset: Int) {
        guard let i = apps.firstIndex(of: url) else { return }
        let j = min(max(i + offset, 0), apps.count - 1)
        guard i != j else { return }
        withAnimation(Self.spring) { apps.swapAt(i, j) }
        saveApps()
    }

    func launch(_ url: URL) {
        Usage.track(.appLaunched)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    func icon(for url: URL) -> NSImage {
        if let cached = appIcons[url] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        appIcons[url] = icon
        return icon
    }

    func bundleID(for url: URL) -> String? {
        if let cached = appBundleIDs[url] { return cached }
        let id = Bundle(url: url)?.bundleIdentifier
        appBundleIDs[url] = id
        return id
    }

    private func loadApps() {
        let paths = UserDefaults.standard.stringArray(forKey: Self.appsKey) ?? []
        apps = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    self?.refreshRunningApps()
                    // A player launched or quit: update the island now rather than on the next slow poll.
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if let id = app?.bundleIdentifier, [MediaSource.spotify.bundleID, MediaSource.music.bundleID].contains(id),
                       note.name != NSWorkspace.didActivateApplicationNotification {
                        self?.mediaDidNotify()
                    }
                }
            }
        }
        refreshRunningApps()
    }

    private func refreshRunningApps() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if running != runningBundleIDs { runningBundleIDs = running }
        if front != frontmostBundleID { frontmostBundleID = front }
    }

    private func saveApps() {
        UserDefaults.standard.set(apps.map(\.path), forKey: Self.appsKey)
    }

    // MARK: - Devices

    private func showDevicePeek(_ event: DeviceEvent) {
        let isDrive = event.symbol.hasPrefix("externaldrive")
        let shown = isDrive ? settings.showDrivePeek : settings.showBluetoothPeek
        // AirPods & co. arriving make the cat happy, leaving make it sad (drives: only a hello).
        if event.connected || !isDrive {
            react(event.connected ? .happy : .sad, for: event.connected ? 2.5 : 3, after: shown ? 3.5 : 0)
        }
        guard shown else { return }
        if event.connected { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        // Keyed by name: a quick disconnect → reconnect updates one alert instead of queueing two.
        post(.device, event.name, .device(event), duration: 3.5)
    }

    // MARK: - Settings

    func openSettings() {
        Usage.track(.settingsOpened)
        setHovering(false)
        SettingsWindow.shared.show(model: self)
    }

    // MARK: - Clipboard history

    func openClipboardSearch() {
        Usage.track(.clipboardSearchOpened)
        setHovering(false)
        ClipboardSearchWindow.shared.show(history: clipboard, below: islandScreenRect?())
    }

    func toggleClipboardSearch() {
        if ClipboardSearchWindow.shared.isOpen { ClipboardSearchWindow.shared.close() } else { openClipboardSearch() }
    }

    // MARK: - Smart home

    func toggleSpeaker() {
        let link = SpeakerLink.shared
        if link.onNotice == nil {
            link.onNotice = { [weak self] notice in
                // Keep "working…" up until the next step replaces it.
                self?.post(.device, "speaker", .notice(notice), duration: notice.spinning ? 30 : 4)
            }
        }
        link.toggle()
    }

    func openHome() {
        Usage.track(.homeOpened)
        setHovering(false)
        HomeWindow.shared.show(below: islandScreenRect?()) { [weak self] in
            guard let self else { return }
            SettingsWindow.shared.show(model: self)
        }
    }

    // MARK: - Cleaning mode

    func startCleaning(duration: TimeInterval? = nil) {
        Usage.track(.cleaningStarted)
        setHovering(false)
        CleaningMode.shared.start(duration: duration ?? settings.cleaningDuration)
    }

    // MARK: - Color picker

    func pickColor() {
        Usage.track(.colorPicked)
        setHovering(false)   // get out of the way of the loupe
        let sampler = NSColorSampler()
        colorSampler = sampler
        NSApp.activate(ignoringOtherApps: true)
        sampler.show { [weak self] color in
            MainActor.assumeIsolated { self?.colorPicked(color) }
        }
    }

    private func colorPicked(_ color: NSColor?) {
        colorSampler = nil
        guard let rgb = color?.usingColorSpace(.sRGB) else { return }   // nil → cancelled with Esc
        let hex = String(format: "#%02X%02X%02X",
                         Int((rgb.redComponent * 255).rounded()),
                         Int((rgb.greenComponent * 255).rounded()),
                         Int((rgb.blueComponent * 255).rounded()))
        copyColor(hex)
        cheer()
        withAnimation(Self.spring) {
            colorHistory.removeAll { $0 == hex }
            colorHistory.insert(hex, at: 0)
            colorHistory = Array(colorHistory.prefix(12))
        }
        UserDefaults.standard.set(colorHistory, forKey: "colorHistory")
        showColorPeek(hex)
    }

    func copyColor(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func removeColor(_ hex: String) {
        withAnimation(Self.spring) { colorHistory.removeAll { $0 == hex } }
        UserDefaults.standard.set(colorHistory, forKey: "colorHistory")
    }

    func clearColors() {
        withAnimation(Self.spring) { colorHistory.removeAll() }
        UserDefaults.standard.set(colorHistory, forKey: "colorHistory")
    }

    private func showColorPeek(_ hex: String) {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        post(.color, "", .color(hex), duration: 2.5)
    }

    // MARK: - Shuffle

    func toggleShuffle() {
        guard var np = nowPlaying else { return }
        lastCommandAt = Date()
        np.isShuffling.toggle()
        media.setShuffle(np.isShuffling, for: np.source)
        withAnimation(.easeOut(duration: 0.15)) { nowPlaying = np }   // instant feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self else { return }
            self.refreshMedia()
            // Shuffling reorders what plays next, so a shown queue is now stale.
            if self.showPlaylist, self.playlist?.uri == nil { self.loadPlaylist() }
        }
    }

    // MARK: - Battery

    private func refreshBattery() {
        let new = Battery.read()
        let pluggedIn = new.onAC && !battery.onAC
        if new != battery { battery = new }
        if pluggedIn && new.hasBattery && settings.showChargingPeek { showChargingPeek() }
        if pluggedIn && new.hasBattery { react(.happy, for: 2.5, after: settings.showChargingPeek ? 3 : 0) }
        if let level = lowBattery.update(new) {
            let alert = settings.isActivityEnabled(.battery)
            if level <= 10 { react(.scared, for: 3.5, after: alert ? 5 : 0) }   // almost empty: the cat panics
            if alert {
                post(.battery, "low", .notice(Notice(symbol: level <= 10 ? "battery.0percent" : "battery.25percent", tint: .red,
                                                     title: "Низкий заряд", detail: "\(level)%")), duration: 5)
            }
        }
    }

    // MARK: - System activities

    private func startSystemActivities() {
        disk.onLow = { [weak self] bytes in
            let free = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            self?.post(.disk, "", .notice(Notice(symbol: "internaldrive.fill", tint: .yellow, title: "Мало места на диске",
                                                 detail: "свободно \(free)")), duration: 5)
        }
        disk.start()
        downloads.onFinished = { [weak self] url in
            self?.post(.download, url.lastPathComponent, .notice(Notice(symbol: "arrow.down.circle.fill", tint: .blue,
                                                                        title: url.lastPathComponent, detail: "загружено")),
                       duration: 3.5)
        }
        PortalService.shared.onReceived = { [weak self] url, from in
            self?.post(.portal, url.lastPathComponent, .notice(Notice(symbol: "sparkles", tint: .blue,
                                                                     title: url.lastPathComponent, detail: from, file: url)),
                       duration: 5)
            self?.react(.happy, for: 2.5, after: 5)
        }
        PortalService.shared.start()
        calendar.onAlert = { [weak self] event, startingNow in
            let time = event.startDate.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short) } ?? ""
            self?.post(.calendar, event.calendarItemIdentifier, .notice(Notice(
                symbol: "calendar", tint: .blue, title: event.title ?? "Событие",
                detail: startingNow ? "начинается" : "в \(time)")), duration: startingNow ? 6 : 5)
        }
        systemObservers = [
            settings.$downloadsWatchEnabled.removeDuplicates().sink { [weak self] on in
                MainActor.assumeIsolated { on ? self?.downloads.start() : self?.downloads.stop() }
            },
            settings.$calendarEnabled.removeDuplicates().sink { [weak self] on in
                MainActor.assumeIsolated { self?.calendar.setEnabled(on) }
            },
            settings.$calendarLeadMinutes.removeDuplicates().sink { [weak self] minutes in
                MainActor.assumeIsolated {
                    self?.calendar.leadMinutes = minutes
                    self?.calendar.reschedule()
                }
            },
        ]
    }

    private func showChargingPeek() {
        post(.battery, "charging", .charging(battery), duration: 3)
    }
}
