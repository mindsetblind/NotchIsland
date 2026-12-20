import AppKit
import ApplicationServices
import NotchIslandCore

/// Watches the active app's menu bar: when its menus run under the island's ears (Xcode, Photoshop,
/// IDEs…), the island shrinks on the left or moves to the right of the notch until you switch to an
/// app with a shorter menu. Reads only the positions of the menu titles (Accessibility permission);
/// without it, a short list of apps known for long menus is used instead.
@MainActor
final class MenuBarWatcher {
    static let shared = MenuBarWatcher()

    /// Apps whose menus reach the notch on a 14" MacBook — used only without Accessibility access.
    static let knownLongMenus: Set<String> = [
        "com.apple.dt.Xcode", "com.apple.FinalCut", "com.apple.logic10", "com.apple.motionapp",
        "com.adobe.Photoshop", "com.adobe.illustrator", "com.adobe.AfterEffects", "com.adobe.PremierePro",
        "com.figma.Desktop", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "com.microsoft.Word", "com.microsoft.Excel", "com.microsoft.Powerpoint",
        "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.pycharm", "com.jetbrains.pycharm.ce",
        "com.jetbrains.goland", "com.jetbrains.WebStorm", "com.google.android.studio",
        "com.image-line.flstudio", "com.blackmagic-design.DaVinciResolve", "org.blenderfoundation.blender",
        "com.parallels.desktop.console", "com.wondershare.filmoramacos",
    ]

    /// Island geometry, from the app delegate: screen midX and notch width (AX and Cocoa share x).
    var geometry: () -> (midX: CGFloat, notchWidth: CGFloat)? = { nil }
    var onChange: ((CGFloat) -> Void)?

    /// Free room in the menu bar left of the notch (points; .infinity = no menus there).
    private(set) var room = CGFloat.infinity
    private var timer: Timer?
    private var asking = false
    private var askAgain = false
    private var observer: Any?

    var hasAccess: Bool { AXIsProcessTrusted() }

    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            // Menus are rebuilt a moment after activation.
            MainActor.assumeIsolated {
                self?.check()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.check() }
            }
        }
        ScreenRest.onChange { [weak self] resting in
            self?.timer?.invalidate()
            if !resting { self?.startPolling() }
        }
        startPolling()
    }

    /// Menus can also change inside an app (another window, a plug-in): a cheap look every few seconds.
    private func startPolling() {
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer?.tolerance = 1
        check()
    }

    func askForAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func check() {
        guard AppSettings.shared.freeMenuBar, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return set(.infinity) }
        guard hasAccess, geometry() != nil else {
            return set(Self.knownLongMenus.contains(app.bundleIdentifier ?? "") ? 0 : .infinity)
        }
        ask(app.processIdentifier)
    }

    /// The app answers when it likes, so the question never runs on the main thread.
    private func ask(_ pid: pid_t) {
        guard !asking else { askAgain = true; return }
        asking = true
        Task {
            let titles = await Task.detached(priority: .userInitiated) { Self.menuTitles(pid: pid) }.value
            asking = false
            if askAgain {
                askAgain = false
                return check()
            }
            // No answer: keep what was known. Switched off or away meanwhile: the next check decides.
            guard let titles, let geometry = geometry(), AppSettings.shared.freeMenuBar,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            let half = geometry.notchWidth / 2
            set(MenuRoom.left(of: (geometry.midX - half)...(geometry.midX + half), titles: titles))
        }
    }

    private func set(_ value: CGFloat) {
        guard value != room else { return }
        room = value
        debugLog("menu bar: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") room left \(value.isInfinite ? "∞" : "\(Int(value))")\(hasAccess ? "" : " (no AX, list)")")
        onChange?(value)
    }

    /// Frames of the app's menu titles; nil when the app doesn't answer (frozen). Off the main thread only:
    /// every request waits for the other app.
    private nonisolated static func menuTitles(pid: pid_t) -> [CGRect]? {
        // Set on the system-wide element it covers every element of this process, not just the app's own.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
        func value(_ element: AXUIElement, _ attribute: String) throws -> CFTypeRef? {
            var result: CFTypeRef?
            switch AXUIElementCopyAttributeValue(element, attribute as CFString, &result) {
            case .success: return result
            case .cannotComplete: throw CancellationError()   // no answer: don't wait for every title in turn
            default: return nil
            }
        }
        do {
            guard let bar = try value(AXUIElementCreateApplication(pid), kAXMenuBarAttribute),
                  CFGetTypeID(bar) == AXUIElementGetTypeID(),
                  let items = try value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
            return try items.compactMap { item in
                guard let pos = try value(item, kAXPositionAttribute), let size = try value(item, kAXSizeAttribute),
                      CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
                var frame = CGRect.zero
                AXValueGetValue(pos as! AXValue, .cgPoint, &frame.origin)
                AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
                return frame
            }
        } catch {
            return nil
        }
    }
}
