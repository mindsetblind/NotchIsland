import AppKit
import NotchIslandCore

/// A second copy (from the DMG, or a local build next to /Applications) asks before it takes over.
@MainActor
enum OtherCopy {
    static func stepAsideIfNeeded() {
        guard let other = running() else { return }
        // Right after an update the old copy may still be on its way out.
        for _ in 0..<30 where isAlive(other) { usleep(100_000) }
        guard isAlive(other) else { return }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let alert = NSAlert()
        alert.messageText = "NotchIsland уже запущен"
        alert.informativeText = "Работает копия \(other.bundleURL?.path ?? "NotchIsland"). Две сразу мешают друг другу."
        alert.addButton(withTitle: "Оставить её")
        alert.addButton(withTitle: "Открыть эту")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { exit(0) }
        other.terminate()
        for _ in 0..<50 where isAlive(other) { usleep(100_000) }
        if isAlive(other) { exit(0) }
    }

    private static func running() -> NSRunningApplication? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }   // `swift run`: no bundle
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        let copies = apps.map { SingleInstance.Copy(pid: $0.processIdentifier, launched: $0.launchDate) }
        let me = SingleInstance.Copy(pid: getpid(), launched: NSRunningApplication.current.launchDate)
        return SingleInstance.earlier(than: me, among: copies).flatMap { found in apps.first { $0.processIdentifier == found.pid } }
    }

    private static func isAlive(_ app: NSRunningApplication) -> Bool { kill(app.processIdentifier, 0) == 0 }
}
