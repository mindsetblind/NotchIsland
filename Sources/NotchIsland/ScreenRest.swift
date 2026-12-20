import AppKit

/// Nobody can see the island: the display is off or the Mac is locked. Everything that ticks or draws
/// by itself stops then and catches up afterwards.
@MainActor
enum ScreenRest {
    private(set) static var isResting = false
    private static var asleep = false, locked = false
    private static var handlers: [(Bool) -> Void] = []
    private static var started = false

    /// `handler` is kept for the app's lifetime; it runs on every change.
    static func onChange(_ handler: @escaping (Bool) -> Void) {
        start()
        handlers.append(handler)
    }

    private static func start() {
        guard !started else { return }
        started = true
        func watch(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor () -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { change(); update() }
            }
        }
        let displays = NSWorkspace.shared.notificationCenter, session = DistributedNotificationCenter.default()
        watch(displays, NSWorkspace.screensDidSleepNotification) { asleep = true }
        watch(displays, NSWorkspace.screensDidWakeNotification) { asleep = false }
        watch(session, Notification.Name("com.apple.screenIsLocked")) { locked = true }
        watch(session, Notification.Name("com.apple.screenIsUnlocked")) { locked = false }
    }

    private static func update() {
        let resting = asleep || locked
        guard resting != isResting else { return }
        isResting = resting
        debugLog("screen: \(resting ? "resting" : "awake")")
        handlers.forEach { $0(resting) }
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// For views, which come and go.
    static let changed = Notification.Name("NotchIslandScreenRestChanged")
}
