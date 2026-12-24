import AppKit
import Carbon
import NotchIslandCore
import SwiftUI

/// Borderless panel that floats above the menu bar and never steals focus.
final class IslandPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        ignoresMouseEvents = true
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets buttons react to the very first click even though the panel is never key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var swipeDX: CGFloat = 0, swipeDY: CGFloat = 0
    private var swipeDone = false
    /// A sideways row (clipboard, apps, shelf) under the pointer when the gesture began.
    private weak var swipeRow: NSScrollView?
    /// Over a row: undecided for the first few points, then either the row scrolls (`pass`) or, when
    /// the row is already at its end in that direction, the gesture switches tabs (`tabs`).
    private enum SwipeMode { case undecided, tabs, pass }
    private var swipeMode = SwipeMode.undecided
    /// Fingers going up or down over a sideways row: it scrolls sideways instead, momentum included.
    private var swipeTurned = false

    /// A swipe that began over the collapsed island; nil between gestures.
    private var islandSwipe: IslandSwipe?

    /// Two fingers over the collapsed island: sideways changes the track, up and down its volume.
    private func handleCollapsedSwipe(_ event: NSEvent) -> NSEvent? {
        if event.phase == .began {
            islandSwipe = model.canSwipeMusic && grabRect.contains(NSEvent.mouseLocation) ? IslandSwipe() : nil
        }
        guard islandSwipe != nil else { return event }
        if event.phase == .began || event.phase == .changed {
            // Where the fingers went, whatever the "natural scrolling" setting.
            let natural: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            if let action = islandSwipe?.move(dx: event.scrollingDeltaX * natural, dy: -event.scrollingDeltaY * natural) {
                model.swipe(action)
            }
        } else if event.phase == .ended || event.phase == .cancelled {
            islandSwipe = nil
            enteredAt = nil      // "open on hover" counts from here
            trackMouse()
        }
        return nil
    }

    /// Trackpad swipe → neighbouring tab, once per gesture. Returns the event to deliver (nil = swallowed).
    private func handleSwipe(_ event: NSEvent) -> NSEvent? {
        guard event.hasPreciseScrollingDeltas else {
            // A mouse wheel only turns up and down: over a sideways row it moves the row.
            guard model.state == .expanded, abs(event.scrollingDeltaX) < abs(event.scrollingDeltaY),
                  let row = sidewaysRow(at: event.locationInWindow) else { return event }
            Self.move(row, by: event.scrollingDeltaY * 24)
            return nil
        }
        if !model.isExpanded || islandSwipe != nil { return handleCollapsedSwipe(event) }
        guard model.state == .expanded else { return event }
        if event.phase == .began {
            swipeDX = 0; swipeDY = 0; swipeDone = false; swipeMode = .undecided; swipeTurned = false
            swipeRow = sidewaysRow(at: event.locationInWindow)
        }
        if event.phase == .began || event.phase == .changed {
            swipeDX += event.scrollingDeltaX
            swipeDY += event.scrollingDeltaY
            // Where the fingers went, whatever the "natural scrolling" setting: left → next tab.
            let finger = event.isDirectionInvertedFromDevice ? swipeDX : -swipeDX
            let sideways = abs(swipeDX) > 1.5 * abs(swipeDY)
            if swipeMode == .undecided, let row = swipeRow, abs(swipeDX) + abs(swipeDY) > 8 {
                // By where the content goes, not the fingers: they part ways without "natural scrolling".
                let rowCanMove = swipeDX < 0 ? Self.room(in: row).forward : Self.room(in: row).back
                swipeMode = sideways && !rowCanMove ? .tabs : .pass
                swipeTurned = abs(swipeDY) > 1.5 * abs(swipeDX)
            }
            if swipeMode != .pass, !swipeDone, abs(swipeDX) > 40, sideways {
                swipeDone = true
                model.selectAdjacentTab(finger < 0 ? 1 : -1)
            }
        }
        if let row = swipeRow {
            // The row is moved from here, start to end and momentum too: handing the scroll view part of a
            // gesture, or a rebuilt event (it arrives without its window), leaves the row standing.
            if swipeMode == .pass { Self.move(row, by: swipeTurned ? event.scrollingDeltaY : event.scrollingDeltaX) }
            return nil
        }
        if swipeMode == .pass { return event }
        // Momentum after a tab switch shouldn't scroll whatever is under the pointer.
        return swipeDone ? nil : event
    }

    /// The row under the pointer that can itself scroll sideways (apps, shelf, clipboard, colours).
    private func sidewaysRow(at point: NSPoint) -> NSScrollView? {
        var view = panel.contentView?.hitTest(point)
        while let v = view {
            if let sv = v as? NSScrollView, Self.furthest(sv) > 1 { return sv }
            view = v.superview
        }
        return nil
    }

    private static func furthest(_ row: NSScrollView) -> CGFloat { (row.documentView?.frame.width ?? 0) - row.contentView.bounds.width }

    private static func room(in row: NSScrollView) -> (back: Bool, forward: Bool) {
        let x = row.contentView.bounds.origin.x
        return (back: x > 1, forward: x < furthest(row) - 1)
    }

    /// Up and down as left and right: down shows what comes next.
    private static func move(_ row: NSScrollView, by delta: CGFloat) {
        let clip = row.contentView
        clip.scroll(to: NSPoint(x: min(max(0, clip.bounds.origin.x - delta), furthest(row)), y: clip.bounds.origin.y))
        row.reflectScrolledClipView(clip)
    }

    private var panel: IslandPanel!
    private let model = IslandModel()
    /// One-shot re-check while a hover delay is pending (expand after 0.15 s, collapse after 0.25 s).
    private var recheckTimer: Timer?
    /// Drag pasteboard generation at the last mouse-down: a change during dragging means a real drag session.
    private var dragChangeCount = 0
    private var dragWatch: Timer?
    private var hotKey: HotKey?
    private var hotKeyObserver: Any?
    private var screenChoiceObserver: Any?
    /// ⌃⌥V: clipboard history search (opt-in, see Settings).
    private var clipboardKey: HotKey?
    private var micKey: HotKey?
    private var micKeyObserver: Any?
    private var clipboardKeyObserver: Any?
    /// Space = play/pause, but only while the pointer is on the open island's Home tab.
    private var spaceKey: HotKey?
    private var pointerOnIsland = false { didSet { if pointerOnIsland != oldValue { updateSpaceKey() } } }
    private var stateObserver: Any?
    private var enteredAt: Date?
    private var lineYield = LineYield()
    private let lineCover = LineCover()
    private var leftAt: Date?
    /// The display the island is on, chosen at layout time (see `ScreenPlacement.pick`).
    private var screen: NSScreen?
    private var screenInfo: ScreenInfo?

    private let canvasSize = CGSize(width: 900, height: 660)

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: canvasSize))
        let host = FirstMouseHostingView(rootView: IslandView(model: model))
        host.frame = NSRect(origin: .zero, size: canvasSize)
        panel.contentView = host
        layoutPanel()
        panel.orderFrontRegardless()

        // Displays plugged in/out, resolution or arrangement changed, primary display changed.
        NotificationCenter.default.addObserver(self, selector: #selector(layoutPanel),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        // Settings → Остров → Экран.
        screenChoiceObserver = AppSettings.shared.$islandScreen.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.layoutPanel() } }
        }
        // After sleep, a display may come back with another ID/frame, and the window server may have
        // reshuffled windows: lay out again and make sure the panel is ordered in.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            ws.addObserver(self, selector: #selector(systemDidWake), name: name, object: nil)
        }
        ws.addObserver(self, selector: #selector(spaceDidChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        // React to real mouse movement instead of polling: zero work while the mouse is still.
        NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            let dragged = event.type == .leftMouseDragged
            MainActor.assumeIsolated {
                if dragged { self?.detectFileDrag() }
                self?.trackMouse()
            }
        }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dragChangeCount = NSPasteboard(name: .drag).changeCount
                // Opened from the keyboard: a click anywhere else closes it.
                if self.model.pinnedOpen, !self.islandRect(padding: 4).contains(NSEvent.mouseLocation) {
                    self.model.setHovering(false)
                }
            }
        }

        // ⌥Space opens/closes the island (can be switched off in Settings).
        hotKeyObserver = AppSettings.shared.$hotKeyEnabled.sink { [weak self] enabled in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hotKey = enabled
                    ? HotKey(keyCode: kVK_Space, modifiers: optionKey) { [weak self] in
                        MainActor.assumeIsolated { self?.model.toggleFromHotKey() }
                    }
                    : nil
            }
        }
        clipboardKeyObserver = AppSettings.shared.$clipboardHotKey.combineLatest(AppSettings.shared.$clipboardEnabled)
            .sink { [weak self] key, enabled in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let wanted = key && enabled
                    guard wanted != (self.clipboardKey != nil) else { return }
                    self.clipboardKey = wanted
                        ? HotKey(keyCode: kVK_ANSI_V, modifiers: controlKey | optionKey) { [weak self] in
                            MainActor.assumeIsolated { self?.model.toggleClipboardSearch() }
                        }
                        : nil
                }
            }
        micKeyObserver = AppSettings.shared.$micHotKey.combineLatest(AppSettings.shared.$micSwitch).sink { [weak self] key, on in
            MainActor.assumeIsolated {
                guard let self, (key && on) != (self.micKey != nil) else { return }
                self.micKey = key && on
                    ? HotKey(keyCode: kVK_ANSI_M, modifiers: controlKey | optionKey) { MainActor.assumeIsolated { Microphone.shared.toggle() } }
                    : nil
            }
        }
        DeskWidgetController.shared.start(model: model)
        PortalEffectController.shared.islandScreen = { [weak self] in self?.screen }
        model.islandScreenRect = { [weak self] in
            guard let info = self?.screenInfo, let model = self?.model else { return nil }
            return ScreenPlacement.islandRect(size: model.notchSize, padding: 0, on: info)
        }
        // Click on the collapsed island → open it. The click is consumed so nothing underneath reacts.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                // The permission card has its own buttons: let the click reach them.
                guard let self, !self.model.isExpanded, !self.model.fileDragActive,
                      self.model.state != .permission,
                      self.grabRect.contains(NSEvent.mouseLocation) else { return false }
                if self.isOverMic(NSEvent.mouseLocation) { Microphone.shared.toggle() } else { self.model.openFromClick() }
                return true
            }
            return consumed ? nil : event
        }
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseExited]) { [weak self] event in
            MainActor.assumeIsolated { self?.trackMouse() }
            return event
        }
        // Two-finger horizontal swipe on the open island switches tabs (a sideways row keeps it until it hits its end).
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // NSEvent isn't Sendable; the monitor already runs on the main thread.
            nonisolated(unsafe) let incoming = event
            nonisolated(unsafe) var outgoing: NSEvent? = incoming
            MainActor.assumeIsolated { if let self { outgoing = self.handleSwipe(incoming) } }
            return outgoing
        }
        model.onDragOutEnded = { [weak self] in self?.trackMouse() }
        // The transparent canvas covers the top of the screen; while a shelf file is dragged out it must
        // let drops through everywhere except the island itself, or drops there are rejected.
        model.onDragOutTick = { [weak self] in
            guard let self else { return }
            self.panel.ignoresMouseEvents = !self.islandRect(padding: 4).contains(NSEvent.mouseLocation)
        }
        stateObserver = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateSpaceKey() } }
        }
        model.start()
        lineCover.zone = { [weak self] in self?.lineZone }
        lineCover.onChange = { [weak self] in self?.model.setLineCovers($0) }
        lineCover.start(lyrics: model.lyrics)
        LoginItem.applyOnLaunch()
        _ = Updates.shared   // starts the daily update check
        let watcher = MenuBarWatcher.shared
        watcher.geometry = { [weak self] in
            guard let self, let info = self.screenInfo else { return nil }
            return (info.frame.midX, self.model.notchSize.width)
        }
        watcher.onChange = { [weak self] room in self?.model.setMenuRoom(room) }
        watcher.start()
        IntroWindow.shared.showIfFirstRun(model: model)
    }

    private var targetScreen: NSScreen? { screen }

    static func info(for screen: NSScreen) -> ScreenInfo {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return ScreenInfo(id: id, frame: screen.frame, visibleFrame: screen.visibleFrame,
                          safeTop: screen.safeAreaInsets.top,
                          auxLeftWidth: screen.auxiliaryTopLeftArea?.width,
                          auxRightWidth: screen.auxiliaryTopRightArea?.width,
                          isBuiltIn: CGDisplayIsBuiltin(id) != 0)
    }

    /// Picks the display and moves the panel there. Called on every display change and after wake;
    /// does nothing when nothing changed, so it's cheap to call often. The island's state lives in
    /// the model and is untouched — only the geometry follows the display.
    @objc private func layoutPanel() {
        let screens = NSScreen.screens
        let infos = screens.map(Self.info(for:))
        guard let chosen = ScreenPlacement.pick(infos, choice: AppSettings.shared.islandScreen,
                                                mouse: NSEvent.mouseLocation),
              let index = infos.firstIndex(of: chosen) else {
            // No displays at all (e.g. mid-reconfiguration while waking): keep the old placement.
            return
        }
        screen = screens[index]
        let notch = ScreenPlacement.notchSize(of: chosen)
        if model.notchSize != notch { model.notchSize = notch }
        let frame = ScreenPlacement.panelFrame(canvas: canvasSize, on: chosen)
        if chosen != screenInfo || panel.frame != frame {
            if let old = screenInfo, old.id != chosen.id {
                debugLog("island moved to display \(chosen.id)")
                // Other menu bar, other menus under the ears.
                DispatchQueue.main.async { MainActor.assumeIsolated { MenuBarWatcher.shared.check() } }
            }
            panel.setFrame(frame, display: true)
        }
        screenInfo = chosen
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Another desktop: only the window matters, nothing in the world has changed.
    @objc private func spaceDidChange() {
        layoutPanel()
        panel.orderFrontRegardless()
    }

    /// Not left switched off for a reason nobody remembers.
    func applicationWillTerminate(_ notification: Notification) {
        Microphone.shared.restore()
    }

    @objc private func systemDidWake() {
        layoutPanel()
        panel.orderFrontRegardless()
        // "The Mac woke" and "the display woke" come in a pair: the world is asked once.
        if let last = lastWake, Date().timeIntervalSince(last) < 5 { return }
        lastWake = Date()
        model.systemDidWake()
    }
    private var lastWake: Date?

    // MARK: File drag → AirDrop

    /// Another app (Finder, Desktop…) started dragging files: let the island act as a drop target.
    private func detectFileDrag() {
        guard !model.fileDragActive else { return }
        let pb = NSPasteboard(name: .drag)
        guard pb.changeCount != dragChangeCount,
              pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return }
        model.setFileDrag(true)
        // Drag sessions swallow mouse-up in some cases, so watch the button state until it's released.
        dragWatch?.invalidate()
        dragWatch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            timer.invalidate()
            // Leave a moment for the drop itself to be delivered before tearing the drop zone down.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated {
                    self?.model.setFileDrag(false)
                    self?.trackMouse()
                }
            }
        }
    }

    /// Registered only while it's needed, so everywhere else Space keeps working as usual.
    private func updateSpaceKey() {
        // A hot key is system-wide: opened from the keyboard, the island must leave Space to whoever is typing.
        let wanted = pointerOnIsland && !model.pinnedOpen && model.isExpanded && model.selectedTab == .music && model.nowPlaying != nil
        guard wanted != (spaceKey != nil) else { return }
        spaceKey = wanted
            ? HotKey(keyCode: kVK_Space, modifiers: 0) { [weak self] in MainActor.assumeIsolated { self?.model.perform(.playPause) } }
            : nil
    }

    /// The pet follows the cursor with its eyes when it's near the top of the screen.
    private func updatePetGaze(mouse: NSPoint, screen: NSScreen) {
        guard model.showsPet, !model.isExpanded else { return model.setPetGaze(nil) }
        // The face sits in the middle of the right ear, whose width depends on the current state.
        let rightEdge = model.islandShift + model.size(for: model.state).width / 2 - model.micWidth(model.state)
        // At rest the cat is centred in its ear; in other states the ear content starts after a gap.
        let earStart = model.notchSize.width / 2 + (model.state == .idle ? 0 : EarsLayout<EmptyView, EmptyView>.notchGap)
        let faceX = screen.frame.midX + (earStart + rightEdge) / 2
        let fromTop = screen.frame.maxY - mouse.y
        let touches = abs(mouse.x - faceX) < 24 && fromTop <= model.notchSize.height + 2
        model.strokePet(x: touches ? mouse.x : nil)
        guard fromTop < 260 else { return model.setPetGaze(nil) }
        let raw = max(-1, min(1, (mouse.x - faceX) / 220))
        model.setPetGaze((raw * 4).rounded() / 4)   // quarter steps: no re-render on every pixel
    }

    /// "Экран с курсором": the collapsed island hops to the display the pointer moved to. Never while
    /// it's open, or a file is being dragged — those stay where they started.
    private func followMouseToAnotherDisplay(_ mouse: NSPoint) {
        guard AppSettings.shared.islandScreen == .mouse, let info = screenInfo,
              !ScreenPlacement.contains(info.frame, mouse),
              !model.isExpanded, !model.fileDragActive else { return }
        layoutPanel()
    }

    private func islandRect(padding pad: CGFloat) -> CGRect {
        guard let screenInfo else { return .zero }
        return ScreenPlacement.islandRect(size: model.islandSize, padding: pad, on: screenInfo, shift: model.islandShift)
    }

    /// The microphone sits at the island's right end; hovering widens the island evenly on both sides.
    private func isOverMic(_ mouse: NSPoint) -> Bool {
        let width = model.micWidth(model.state)
        guard width > 0, let info = screenInfo else { return false }
        let right = info.frame.midX + model.islandShift + model.size(for: model.state).width / 2
        return mouse.x >= right - width && mouse.x <= right + 11 && mouse.y >= info.frame.maxY - model.notchSize.height
    }

    /// Where the collapsed island takes clicks, swipes and hovering.
    private var grabRect: CGRect {
        guard model.onlyStripIsMine, let screenInfo else { return islandRect(padding: 8) }
        let strip = CGSize(width: model.islandSize.width, height: model.notchSize.height)
        return ScreenPlacement.islandRect(size: strip, padding: 0, on: screenInfo, shift: model.islandShift).insetBy(dx: -8, dy: 0)
    }

    private var lineZone: CGRect? {
        guard let screenInfo, let height = model.lyricLineHeight else { return nil }
        return LineYield.zone(island: model.size(for: model.state), strip: model.notchSize.height, line: height, on: screenInfo, shift: model.islandShift)
    }

    private func trackMouse() {
        let mouse = NSEvent.mouseLocation
        followMouseToAnotherDisplay(mouse)
        guard let screen = targetScreen else { return }
        // Most of the time the pointer is nowhere near: nothing to work out then.
        if screen.frame.maxY - mouse.y > 300, !model.isExpanded, !model.fileDragActive, !model.hoverHint, !lineYield.hidden,
           !pointerOnIsland, enteredAt == nil, panel.ignoresMouseEvents {
            return model.setPetGaze(nil)
        }
        updatePetGaze(mouse: mouse, screen: screen)

        if model.fileDragActive {
            // Generous zone around the notch so the drop target opens before you hit it exactly.
            let near = mouse.y > screen.frame.maxY - 170 && abs(mouse.x - screen.frame.midX) < 320
            model.setDropNear(near)
            pointerOnIsland = false
            panel.ignoresMouseEvents = !near
            return
        }
        let inside = model.isExpanded ? islandRect(padding: 4).contains(mouse) : grabRect.contains(mouse)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        pointerOnIsland = inside
        let overMic = inside && isOverMic(mouse)
        model.setOverMic(overMic)
        let back = lineYield.update(near: lineZone.map { LineYield.isNear(mouse, zone: $0) } ?? false, now: Date())
        model.setLineYields(lineYield.hidden)

        let now = Date()
        let opensOnHover = AppSettings.shared.openMode == .hover
        if inside {
            leftAt = nil
            model.unpin()
            if !model.isExpanded {
                // "Click" mode: hover only lifts the island (a click opens it, see the mouse-down monitor).
                // "Hover" mode: it opens after resting on it briefly.
                model.setHoverHint(true)
                // On the microphone it waits for a click instead of opening.
                if enteredAt == nil || overMic { enteredAt = now }
                if opensOnHover, islandSwipe == nil, now.timeIntervalSince(enteredAt!) > 0.15 { Usage.track(.islandOpenedHover); model.setHovering(true) }
            }
        } else {
            islandSwipe = nil
            enteredAt = nil
            model.setHoverHint(false)
            if model.isExpanded && !model.dragOutActive && !model.staysOpen {
                if leftAt == nil { leftAt = now }
                if now.timeIntervalSince(leftAt!) > 0.25 { model.setHovering(false) }
            }
        }

        // The mouse may stop moving while a delay is still running — check again shortly.
        let pending = (inside && !model.isExpanded && opensOnHover) || (!inside && model.isExpanded && !model.staysOpen)
        recheckTimer?.invalidate()
        recheckTimer = (pending ? 0.05 : back).map {
            Timer.scheduledTimer(withTimeInterval: $0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.trackMouse() }
            }
        }
    }
}

/// Debug aid: `NotchIsland --check-shelf-scroll <dir>`: the shelf with a few files in a real window gets
/// wheel and trackpad events through the app's own handling, and prints how far its row moved.
extension AppDelegate {
    static func checkShelfScrollIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--check-shelf-scroll"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let saved = ["selectedTab", "beatmaker", "shelfPaths"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        let me = AppDelegate()
        me.model.notchSize = CGSize(width: 185, height: 32)
        me.panel = IslandPanel(contentRect: NSRect(origin: .zero, size: me.canvasSize))
        me.panel.level = .normal
        me.panel.alphaValue = 0
        // An event made here has no window, only a place on the screen: in this corner they are the same.
        me.panel.setFrameOrigin(.zero)
        let host = FirstMouseHostingView(rootView: IslandView(model: me.model))
        me.panel.contentView = host
        me.panel.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func row() -> NSScrollView? {
            var queue: [NSView] = [host]
            while !queue.isEmpty {
                let v = queue.removeFirst()
                if let s = v as? NSScrollView { return s }
                queue += v.subviews
            }
            return nil
        }
        func send(_ x: Int32, _ y: Int32, precise: Bool, phase: Int64 = 0, at point: NSPoint) {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) else { return }
            let onScreen = me.panel.convertPoint(toScreen: point)
            cg.location = CGPoint(x: onScreen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - onScreen.y)
            if precise {
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            }
            guard let event = NSEvent(cgEvent: cg) else { return }
            guard let out = me.handleSwipe(event) else { return }
            me.panel.sendEvent(out)
        }
        me.model.setHovering(true)
        for beat in [true, false] {
            AppSettings.shared.beatmaker = beat
            for count in [3, 4, 8] {
                me.model.selectTab(.shelf)
                let files = (1...count).map { dir.appendingPathComponent("Файл \($0).txt") }
                for f in files where !FileManager.default.fileExists(atPath: f.path) { try? Data("x".utf8).write(to: f) }
                me.model.fillForSnapshots(shelf: files, colors: [])
                pump(0.6)
                print("beat tools", beat, "files", count, "island", me.model.islandSize)
                guard let sv = row(), let doc = sv.documentView else { print("   no row that scrolls"); continue }
                print("   content", doc.frame.width, "visible", sv.contentView.bounds.width)
                let middle = sv.convert(NSPoint(x: sv.bounds.midX, y: sv.bounds.midY), to: nil)
                for (name, x, y, precise) in [("wheel", 0, -3, false), ("trackpad up", 0, -20, true), ("trackpad left", -20, 0, true), ("trackpad right at the start", 20, 0, true)] as [(String, Int32, Int32, Bool)] {
                    sv.contentView.scroll(to: .zero)
                    pump(0.1)
                    if precise {
                        send(0, 0, precise: true, phase: 1, at: middle)
                        for _ in 0..<8 { send(x, y, precise: true, phase: 2, at: middle); pump(0.016) }
                        send(0, 0, precise: true, phase: 4, at: middle)
                    } else {
                        for _ in 0..<3 { send(x, y, precise: false, at: middle); pump(0.05) }
                    }
                    pump(0.4)
                    print("  ", name, "→ moved", sv.contentView.bounds.origin.x, "tab", me.model.selectedTab)
                    me.model.selectTab(.shelf)
                }
                // A file comes while the row is scrolled away.
                pump(0.3)
                if let sv = row() { Self.move(sv, by: -100) }
                let new = dir.appendingPathComponent("Новый.txt")
                try? Data("x".utf8).write(to: new)
                me.model.addToShelf(urls: [new])
                pump(0.8)
                print("   added:", me.model.shelf.first?.lastPathComponent ?? "", "row at", row()?.contentView.bounds.origin.x ?? -1)
            }
        }
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        UserDefaults.standard.synchronize()
        exit(0)
    }
}

MainActor.assumeIsolated {
    Snapshots.runIfRequested()
    AppDelegate.checkShelfScrollIfRequested()
    AnimationCapture.runIfRequested()
    PetCapture.runIfRequested()
    IcosaPetScene.captureSheetIfRequested()
    CheckCapture.runIfRequested()
    SearchCapture.runIfRequested()
    PortalCapture.runIfRequested()
    TabsCapture.runIfRequested()
    LineYieldCapture.runIfRequested()
    RayCapture.runIfRequested()
    ConvertCheck.runIfRequested()
    AudioCheck.runIfRequested()
    LyricSwapCapture.runIfRequested()
    TranslationCapture.runIfRequested()
    Microphone.checkIfRequested()
    GazeBenchmark.runIfRequested()
    GlowBenchmark.runIfRequested()
    StatesBenchmark.runIfRequested()
}

// Writing to a pipe whose reader already exited (e.g. `claude` quit early) must fail the write, not kill the app.
signal(SIGPIPE, SIG_IGN)

MainActor.assumeIsolated {
    OtherCopy.stepAsideIfNeeded()
    IntroWindow.markFirstRun()   // before the settings are read and written
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
