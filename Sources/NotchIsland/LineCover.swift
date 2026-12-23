import AppKit
import Combine
import NotchIslandCore

/// "Текст не закрывает окна": is there a window under the line of the song? Looks when something could have
/// changed (next line, another app, another desktop, a window let go), never on a timer. Only the frames of
/// windows are read, which needs no permission.
@MainActor
final class LineCover {
    /// Where the line is or would be; nil when no words are shown.
    var zone: () -> CGRect? = { nil }
    var onChange: ((Bool) -> Void)?
    private var covered = false
    private var watching: [AnyCancellable] = []
    private var mouseUp: Any?

    func start(lyrics: LyricsService) {
        let settings = AppSettings.shared
        settings.$lyricsAvoidWindows.combineLatest(settings.$showLyrics).map { $0 && $1 }.removeDuplicates()
            .sink { [weak self] on in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.turn(on, lyrics) } }
            }
            .store(in: &always)
    }
    private var always: Set<AnyCancellable> = []

    private func turn(_ on: Bool, _ lyrics: LyricsService) {
        watching = []
        mouseUp.map(NSEvent.removeMonitor)
        mouseUp = nil
        guard on else { return set(false) }
        // The very turn the line changes, so it doesn't flash over a window first.
        watching.append(lyrics.$line.removeDuplicates().sink { [weak self] line in if line != nil { self?.check() } })
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            watching.append(ws.publisher(for: name).sink { [weak self] _ in self?.checkSoon() })
        }
        mouseUp = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSoon() }
        }
        check()
    }

    /// Windows settle a moment after the event.
    private var soon: DispatchWorkItem?
    private func checkSoon() {
        soon?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.check() } }
        soon = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func check() {
        guard let zone = zone(), let primary = NSScreen.screens.first else { return }
        // Window frames are counted from the top of the primary display.
        let flipped = CGRect(x: zone.minX, y: primary.frame.maxY - zone.maxY, width: zone.width, height: zone.height)
        set(LineYield.isCovered(flipped, by: Self.windows(), me: getpid()))
    }

    private func set(_ value: Bool) {
        guard value != covered else { return }
        covered = value
        debugLog("lyrics: \(value ? "a window is under the line" : "nothing under the line")")
        onChange?(value)
    }

    static func windows() -> [LineYield.Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard let bounds = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return LineYield.Window(owner: (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0,
                                    layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                                    alpha: (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1, frame: frame)
        }
    }
}
