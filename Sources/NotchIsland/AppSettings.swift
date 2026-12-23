import AppKit
import NotchIslandCore
import SwiftUI

/// User preferences (persisted in UserDefaults) shared by the island and the Settings window.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    static func title(_ choice: IslandScreenChoice) -> String {
        switch choice {
        case .external: "Внешний монитор, если подключён"
        case .primary:  "Основной экран (со строкой меню)"
        case .notch:    "Экран с вырезом"
        case .mouse:    "Экран с курсором"
        }
    }

    enum OpenMode: String, CaseIterable, Identifiable {
        case click, hover
        var id: String { rawValue }
        var title: String { self == .click ? "По клику" : "При наведении" }
    }

    @Published var openMode: OpenMode { didSet { save(openMode.rawValue, "openMode") } }
    /// Which display the island lives on; by default an external monitor once one is plugged in.
    @Published var islandScreen: IslandScreenChoice { didSet { save(islandScreen.rawValue, "islandScreen") } }
    @Published var hotKeyEnabled: Bool { didSet { save(hotKeyEnabled, "hotKeyEnabled") } }
    @Published var showCompactMusic: Bool { didSet { save(showCompactMusic, "showCompactMusic") } }
    /// Starting Spotify pauses a YouTube video and vice versa — only one plays at a time.
    @Published var onePlayerAtATime: Bool { didSet { save(onePlayerAtATime, "onePlayerAtATime") } }
    /// Light runs along the notch's edge when something happens.
    @Published var edgeRay: Bool { didSet { save(edgeRay, "edgeRay") } }
    @Published var showChargingPeek: Bool { didSet { save(showChargingPeek, "showChargingPeek") } }
    @Published var showBluetoothPeek: Bool { didSet { save(showBluetoothPeek, "showBluetoothPeek") } }
    @Published var showDrivePeek: Bool { didSet { save(showDrivePeek, "showDrivePeek") } }
    @Published var cleaningDuration: TimeInterval { didSet { save(cleaningDuration, "cleaningDuration") } }
    @Published var claudePermissionsInIsland: Bool { didSet { save(claudePermissionsInIsland, "claudePermissionsInIsland") } }
    @Published var claudeSounds: Bool { didSet { save(claudeSounds, "claudeSounds") } }
    /// NotificationSound ids for "the agent finished" and "the agent asks for permission".
    @Published var agentDoneSound: String { didSet { save(agentDoneSound, "agentDoneSound") } }
    @Published var agentAskSound: String { didSet { save(agentAskSound, "agentAskSound") } }
    /// Loudness of the agent sounds, 0…1, on top of the Mac's own volume.
    @Published var agentSoundVolume: Double { didSet { save(agentSoundVolume, "agentSoundVolume") } }
    @Published var petAlwaysVisible: Bool { didSet { save(petAlwaysVisible, "mascotAlwaysVisible") } }
    @Published var petSleepsAtNight: Bool { didSet { save(petSleepsAtNight, "mascotSleepsAtNight") } }
    /// Count locally which features get used (Settings → Статистика).
    @Published var usageStats: Bool { didSet { save(usageStats, "usageStats") } }
    /// The cat dresses for the occasion (glasses, nightcap, seasonal hats).
    @Published var petAccessories: Bool { didSet { save(petAccessories, "petAccessories") } }
    /// The pet also lives in a small card on the desktop (see DeskWidget.swift).
    @Published var deskWidget: Bool { didSet { save(deskWidget, "deskWidget") } }
    /// What the pet is: "icosa" (glowing icosahedron) or "cat".
    @Published var petStyle: String { didSet { save(petStyle, "petStyle") } }
    /// The cat's look (CatSkin id).
    @Published var catSkin: String {
        didSet {
            save(catSkin, "catSkin")
            NotificationCenter.default.post(name: CatSkin.changed, object: nil)
            DispatchQueue.main.async { Usage.track(.catSkinChanged) }
        }
    }
    /// Shrink the island to the notch while the active app's menus reach it.
    @Published var freeMenuBar: Bool { didSet { save(freeMenuBar, "freeMenuBar") } }
    /// Alert/activity kinds switched off by the user (empty = everything on; new kinds start enabled).
    @Published var disabledActivities: Set<ActivityKind> {
        didSet { save(disabledActivities.map(\.rawValue).sorted(), "disabledActivities") }
    }
    /// User's order of live activities (first = shown when several are going on).
    @Published var liveActivityOrder: [ActivityKind] {
        didSet { save(liveActivityOrder.map(\.rawValue), "liveActivityOrder") }
    }
    // Clipboard history (off until the user turns it on).
    @Published var clipboardEnabled: Bool { didSet { save(clipboardEnabled, "clipboardEnabled") } }
    @Published var clipboardPaused: Bool { didSet { save(clipboardPaused, "clipboardPaused") } }
    @Published var clipboardMaxItems: Int { didSet { save(clipboardMaxItems, "clipboardMaxItems") } }
    /// Days unpinned items are kept.
    @Published var clipboardMaxAgeDays: Int { didSet { save(clipboardMaxAgeDays, "clipboardMaxAgeDays") } }
    @Published var clipboardSkipSecrets: Bool { didSet { save(clipboardSkipSecrets, "clipboardSkipSecrets") } }
    @Published var clipboardPersist: Bool { didSet { save(clipboardPersist, "clipboardPersist") } }
    @Published var clipboardHotKey: Bool { didSet { save(clipboardHotKey, "clipboardHotKey") } }
    // Developer Mode (off until the user turns it on).
    @Published var developerModeEnabled: Bool { didSet { save(developerModeEnabled, "developerModeEnabled") } }
    @Published var developerSounds: Bool { didSet { save(developerSounds, "developerSounds") } }
    /// Warn once when a task runs longer than this (0 = never).
    @Published var developerLongTaskMinutes: Int { didSet { save(developerLongTaskMinutes, "developerLongTaskMinutes") } }
    // Optional system activities that need a permission (off until turned on).
    @Published var downloadsWatchEnabled: Bool { didSet { save(downloadsWatchEnabled, "downloadsWatchEnabled") } }
    @Published var calendarEnabled: Bool { didSet { save(calendarEnabled, "calendarEnabled") } }
    @Published var calendarLeadMinutes: Int { didSet { save(calendarLeadMinutes, "calendarLeadMinutes") } }
    // Portal: files from an iPhone (off until the user turns it on — macOS asks for local-network access).
    @Published var portalEnabled: Bool { didSet { save(portalEnabled, "portalEnabled") } }
    /// Effect at the screen edge (PortalEffect raw value).
    @Published var portalEffect: String { didSet { save(portalEffect, "portalEffect") } }
    /// Destination folder; empty = ~/Downloads (read by PortalService.folder from any thread).
    @Published var portalFolder: String { didSet { save(portalFolder, "portalFolder") } }
    /// The fallback way in without the iOS app: `POST /upload` from iOS Shortcuts.
    @Published var portalHTTPEnabled: Bool { didSet { save(portalHTTPEnabled, "portalHTTPEnabled") } }
    @Published var portalHTTPPort: Int { didSet { save(portalHTTPPort, "portalHTTPPort") } }
    // The collapsed island while music plays.
    @Published var coverGlow: Bool { didSet { save(coverGlow, "coverGlow") } }
    @Published var coverGlowBright: Bool { didSet { save(coverGlowBright, "coverGlowBright") } }
    /// On battery the colour stays but doesn't move.
    @Published var coverGlowSavesBattery: Bool { didSet { save(coverGlowSavesBattery, "coverGlowSavesBattery") } }
    /// Two fingers over the collapsed island: next / previous track, volume.
    @Published var islandGestures: Bool { didSet { save(islandGestures, "islandGestures") } }
    /// Remember what played, for "Музыка за неделю".
    @Published var musicDiary: Bool { didSet { save(musicDiary, "musicDiary") } }
    /// Tempo, key and melodies on the shelf: for those who make beats, off for everyone else.
    @Published var beatmaker: Bool { didSet { save(beatmaker, "beatmaker") } }
    /// Lamps that are on take the colours of the playing cover.
    @Published var coverLight: Bool { didSet { save(coverLight, "coverLight") } }
    @Published var ideaMetronome: Bool { didSet { save(ideaMetronome, "ideaMetronome") } }
    @Published var ideaTempo: Int { didSet { save(ideaTempo, "ideaTempo") } }
    /// The key a hummed tune is put into: tonic 0…11 (C…B), -1 = as sung.
    @Published var ideaKeyTonic: Int { didSet { save(ideaKeyTonic, "ideaKeyTonic") } }
    @Published var ideaKeyMinor: Bool { didSet { save(ideaKeyMinor, "ideaKeyMinor") } }
    var ideaKey: AudioAnalysis.Key? { (0..<12).contains(ideaKeyTonic) ? AudioAnalysis.Key(tonic: ideaKeyTonic, isMinor: ideaKeyMinor) : nil }
    /// The line being sung (asks lrclib.net, so off until turned on).
    @Published var showLyrics: Bool { didSet { save(showLyrics, "showLyrics") } }
    /// The line under the notch shows only over the free desktop.
    @Published var lyricsAvoidWindows: Bool { didSet { save(lyricsAvoidWindows, "lyricsAvoidWindows") } }
    @Published var translateLyrics: Bool { didSet { save(translateLyrics, "translateLyrics") } }
    /// The microphone beside the notch while an app listens, and its key.
    @Published var micSwitch: Bool { didSet { save(micSwitch, "micSwitch") } }
    @Published var micHotKey: Bool { didSet { save(micHotKey, "micHotKey") } }
    /// "Лимит почти кончился" at 90 %.
    @Published var agentLimitAlert: Bool { didSet { save(agentLimitAlert, "agentLimitAlert") } }
    /// Picture shown instead of a cover that hasn't loaded (user's choice, else the bundled one).
    @Published private(set) var placeholderPicture: NSImage?

    private init() {
        let d = UserDefaults.standard
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        openMode = OpenMode(rawValue: d.string(forKey: "openMode") ?? "") ?? .click
        islandScreen = IslandScreenChoice(rawValue: d.string(forKey: "islandScreen") ?? "") ?? .external
        hotKeyEnabled = bool("hotKeyEnabled", true)
        showCompactMusic = bool("showCompactMusic", true)
        onePlayerAtATime = bool("onePlayerAtATime", true)
        edgeRay = bool("edgeRay", true)
        showChargingPeek = bool("showChargingPeek", true)
        showBluetoothPeek = bool("showBluetoothPeek", true)
        showDrivePeek = bool("showDrivePeek", true)
        cleaningDuration = d.object(forKey: "cleaningDuration") as? Double ?? 120
        claudePermissionsInIsland = bool("claudePermissionsInIsland", true)
        claudeSounds = bool("claudeSounds", true)
        agentDoneSound = d.string(forKey: "agentDoneSound") ?? "chime.ring"
        agentAskSound = d.string(forKey: "agentAskSound") ?? "system.Tink"
        agentSoundVolume = d.object(forKey: "agentSoundVolume") as? Double ?? 1
        petAlwaysVisible = bool("mascotAlwaysVisible", true)
        petSleepsAtNight = bool("mascotSleepsAtNight", true)
        freeMenuBar = bool("freeMenuBar", true)
        petStyle = d.string(forKey: "petStyle") ?? "eyes"
        catSkin = d.string(forKey: "catSkin") ?? "soft"   // smoky glass, closest to the notch
        petAccessories = bool("petAccessories", true)
        coverGlow = bool("coverGlow", true)
        coverGlowBright = bool("coverGlowBright", false)
        coverGlowSavesBattery = bool("coverGlowSavesBattery", true)
        islandGestures = bool("islandGestures", true)
        musicDiary = bool("musicDiary", true)
        beatmaker = bool("beatmaker", false)
        coverLight = bool("coverLight", false)
        ideaMetronome = bool("ideaMetronome", true)
        ideaTempo = d.object(forKey: "ideaTempo") as? Int ?? 140
        ideaKeyTonic = d.object(forKey: "ideaKeyTonic") as? Int ?? -1
        ideaKeyMinor = bool("ideaKeyMinor", true)
        showLyrics = bool("showLyrics", false)
        lyricsAvoidWindows = bool("lyricsAvoidWindows", false)
        translateLyrics = bool("translateLyrics", false)
        micSwitch = bool("micSwitch", true)
        micHotKey = bool("micHotKey", true)
        agentLimitAlert = bool("agentLimitAlert", true)
        deskWidget = bool("deskWidget", false)
        usageStats = bool("usageStats", true)
        clipboardEnabled = bool("clipboardEnabled", false)
        clipboardPaused = bool("clipboardPaused", false)
        clipboardMaxItems = d.object(forKey: "clipboardMaxItems") as? Int ?? 50
        clipboardMaxAgeDays = d.object(forKey: "clipboardMaxAgeDays") as? Int ?? 7
        clipboardSkipSecrets = bool("clipboardSkipSecrets", true)
        clipboardPersist = bool("clipboardPersist", true)
        clipboardHotKey = bool("clipboardHotKey", false)
        developerModeEnabled = bool("developerModeEnabled", false)
        developerSounds = bool("developerSounds", true)
        developerLongTaskMinutes = d.object(forKey: "developerLongTaskMinutes") as? Int ?? 10
        downloadsWatchEnabled = bool("downloadsWatchEnabled", false)
        calendarEnabled = bool("calendarEnabled", false)
        calendarLeadMinutes = d.object(forKey: "calendarLeadMinutes") as? Int ?? 5
        portalEnabled = bool("portalEnabled", false)
        portalEffect = d.string(forKey: "portalEffect") ?? "pet"
        portalFolder = d.string(forKey: "portalFolder") ?? ""
        portalHTTPEnabled = bool("portalHTTPEnabled", false)
        portalHTTPPort = d.object(forKey: "portalHTTPPort") as? Int ?? 54321
        disabledActivities = Set((d.stringArray(forKey: "disabledActivities") ?? []).compactMap(ActivityKind.init(rawValue:)))
        liveActivityOrder = Self.normalizedOrder(d.stringArray(forKey: "liveActivityOrder")?.compactMap(ActivityKind.init(rawValue:)))
        placeholderPicture = Self.loadPlaceholder()
    }

    // MARK: Activities

    func isActivityEnabled(_ kind: ActivityKind) -> Bool { !disabledActivities.contains(kind) }

    func setActivity(_ kind: ActivityKind, enabled: Bool) {
        if enabled { disabledActivities.remove(kind) } else { disabledActivities.insert(kind) }
    }

    /// Saved order with unknown kinds dropped and new ones appended in their default place.
    static func normalizedOrder(_ saved: [ActivityKind]?) -> [ActivityKind] {
        var order = (saved ?? []).filter { ActivityKind.liveKinds.contains($0) }
        order = order.enumerated().filter { order.firstIndex(of: $0.element) == $0.offset }.map(\.element)
        for kind in ActivityKind.liveKinds where !order.contains(kind) { order.append(kind) }
        return order
    }

    func moveLiveActivity(_ kind: ActivityKind, by offset: Int) {
        guard let i = liveActivityOrder.firstIndex(of: kind) else { return }
        let j = min(max(i + offset, 0), liveActivityOrder.count - 1)
        guard i != j else { return }
        liveActivityOrder.swapAt(i, j)
    }

    /// Live priorities from the user's order (same band as the defaults, highest first).
    var livePriorityOverrides: [ActivityKind: Int] {
        let order = liveActivityOrder
        return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, 75 - $0 * 5) })
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    // MARK: Portal token

    /// Shared secret for `POST /upload`, created on first use. Read from the HTTP queue too.
    static var portalToken: String {
        if let t = UserDefaults.standard.string(forKey: "portalToken"), !t.isEmpty { return t }
        let t = PortalToken.generate()
        UserDefaults.standard.set(t, forKey: "portalToken")
        return t
    }

    func regeneratePortalToken() {
        objectWillChange.send()
        UserDefaults.standard.set(PortalToken.generate(), forKey: "portalToken")
    }

    // MARK: Placeholder picture

    static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchIsland", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static var customPlaceholderURL: URL { supportDir.appendingPathComponent("placeholder-picture") }

    var hasCustomPlaceholder: Bool { FileManager.default.fileExists(atPath: Self.customPlaceholderURL.path) }

    private static func loadPlaceholder() -> NSImage? {
        if let custom = NSImage(contentsOf: customPlaceholderURL) { return custom }
        return ["jpg", "png"].lazy
            .compactMap { Bundle.main.url(forResource: "placeholder", withExtension: $0) }
            .compactMap { NSImage(contentsOf: $0) }
            .first
    }

    func choosePlaceholder() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Выбрать"
        panel.message = "Картинка, которая показывается, пока обложка не загрузилась"
        guard panel.runModal() == .OK, let url = panel.url, NSImage(contentsOf: url) != nil else { return }
        try? FileManager.default.removeItem(at: Self.customPlaceholderURL)
        try? FileManager.default.copyItem(at: url, to: Self.customPlaceholderURL)
        placeholderPicture = Self.loadPlaceholder()
    }

    func resetPlaceholder() {
        try? FileManager.default.removeItem(at: Self.customPlaceholderURL)
        placeholderPicture = Self.loadPlaceholder()
    }
}
