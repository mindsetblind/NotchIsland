import AppKit
import NotchIslandCore
import SwiftUI

/// Debug aid: `NotchIsland --snapshots <dir>` renders every island state to PNG files and quits.
/// Used to check layouts (overlaps, clipping, truncation) without clicking through the UI.
@MainActor
enum Snapshots {
    nonisolated(unsafe) static var active = false

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        active = true
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let savedTab = UserDefaults.standard.string(forKey: "selectedTab")
        if args.contains("--settings") { renderSettings(to: dir) } else { render(to: dir) }
        UserDefaults.standard.set(savedTab, forKey: "selectedTab")
        exit(0)
    }

    static func fillDeveloperSample(_ tracker: DevTaskTracker) {
        tracker.handle(DevEvent(kind: .start, id: "build", title: "swift build -c release", category: .build))
        tracker.handle(DevEvent(kind: .progress, id: "build", message: "Compiling Views.swift", progress: 0.6))
        tracker.handle(DevEvent(kind: .start, id: "tests", title: "npm test", category: .test))
        tracker.handle(DevEvent(kind: .finish, id: "tests", message: "3 failed, 41 passed", status: .failure, exitCode: 1))
    }

    /// `open -n -W NotchIsland.app --args --snapshots <dir> --settings`: the real Settings window, one PNG per
    /// sidebar section (launched through `open` so macOS asks for permissions as the app, not as the shell).
    private static func renderSettings(to dir: URL) {
        let saved = UserDefaults.standard.string(forKey: "settingsPane")
        defer { UserDefaults.standard.set(saved, forKey: "settingsPane") }
        let model = IslandModel()
        _ = NSApplication.shared
        SettingsWindow.shared.show(model: model)
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        for pane in SettingsPane.allCases {
            UserDefaults.standard.set(pane.rawValue, forKey: "settingsPane")
            pump(0.8)
            guard let window = NSApp.windows.first(where: { $0 is EditableWindow }),
                  let frame = window.contentView?.superview,
                  let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { continue }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("settings-\(pane.rawValue).png"))
        }
        for page in 0..<3 {
            let w = NSWindow(contentViewController: NSHostingController(rootView: IntroView(model: model, page: page) {}))
            w.setContentSize(IntroView.size)
            w.orderFrontRegardless()
            pump(1.5)
            guard let view = w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("intro-\(page).png"))
            w.orderOut(nil)
        }
    }

    private static func render(to dir: URL) {
        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        model.refreshMediaNow()
        let notch = model.notchSize
        let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        model.fillForSnapshots(
            shelf: ["README.md", "Package.swift", "build.sh", "Sources/SpotifyWeb.swift", "Info.plist",
                    "очень длинное название файла для проверки.pdf"].map { project.appendingPathComponent($0) },
            colors: ["#3A7BD5", "#FF6B54", "#2ECC71", "#F1C40F", "#9B59B6", "#FFFFFF"])

        func save<V: View>(_ name: String, _ size: CGSize, _ view: V) {
            let content = view
                .frame(width: size.width, height: size.height, alignment: .top)
                .background(Color.black)
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .padding(8)
                .background(Color(white: 0.5))   // grey margin makes the island's edges visible
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: dir.appendingPathComponent(name + ".png"))
        }

        let home = SmartHomeController.shared
        home.showSample(HomeSnapshot(
            rooms: [HomeRoom(id: "living", name: "Гостиная"), HomeRoom(id: "bed", name: "Спальня"), HomeRoom(id: "kitchen", name: "Кухня")],
            lamps: [HomeLamp(id: "1", name: "Люстра", roomID: "living", isOn: true, brightness: 80, color: .temperature(3000), canDim: true,
                             colorModel: "hsv", temperatureRange: 2700...6500),
                    HomeLamp(id: "2", name: "Торшер", roomID: "living", isOn: true, brightness: 35, color: .hsv(h: 280, s: 80, v: 100), canDim: true, colorModel: "hsv"),
                    HomeLamp(id: "3", name: "Ночник", roomID: "bed", isOn: false, brightness: 20, canDim: true),
                    HomeLamp(id: "4", name: "Кухня", roomID: "kitchen", isOn: true, brightness: 100, color: .temperature(5600), canDim: true,
                             temperatureRange: 2700...6500)]))
        save("home", HomeView.size, HomeView(home: home, close: {}, openSettings: {}))
        save("home-selected", HomeView.size, HomeViewSelected(home: home))
        save("home-editing", HomeView.size, HomeViewEditing(home: home))
        save("desk-widget", DeskWidgetController.size, DeskWidgetView(model: model, state: DeskWidgetState()))

        model.claude.fillForSnapshots()
        AgentHistoryStore.shared.fillForSnapshots()
        Snapshots.fillDeveloperSample(model.developer.tracker)
        let now = Date()
        model.clipboard.store.showSample([
            ClipItem(text: "https://github.com/mindsetblind/NotchIsland/pulls", kind: .link, copiedAt: now.addingTimeInterval(-40), sourceApp: "Safari"),
            ClipItem(text: "swift build -c release && ./build.sh --install", kind: .text, copiedAt: now.addingTimeInterval(-300), pinned: true, sourceApp: "Терминал"),
            ClipItem(text: "Очень длинный абзац текста, скопированный из заметок, чтобы проверить перенос строк и обрезку в карточке истории буфера обмена.", kind: .text, copiedAt: now.addingTimeInterval(-3600), sourceApp: "Заметки"),
            ClipItem(text: "#3A7BD5", kind: .text, copiedAt: now.addingTimeInterval(-7200)),
        ])
        let clipboardWasEnabled = AppSettings.shared.clipboardEnabled
        defer { AppSettings.shared.clipboardEnabled = clipboardWasEnabled }
        model.selectTab(.clipboard)
        AppSettings.shared.clipboardEnabled = false
        save("expanded-clipboard-off", model.size(for: .expanded), ExpandedView(model: model))
        AppSettings.shared.clipboardEnabled = true
        save("search-clipboard", CGSize(width: 480, height: 380),
             ClipboardSearchView(history: model.clipboard, store: model.clipboard.store, close: {}))
        if let ask = model.claude.permissions.first {
            save("permission", model.size(for: .permission), PermissionCardView(model: model, claude: model.claude, ask: ask))
        }
        for tab in IslandTab.allCases {
            model.selectTab(tab)
            save("expanded-\(tab.rawValue)", model.size(for: .expanded), ExpandedView(model: model))
        }
        save("drop", model.size(for: .drop), DropZoneView(model: model))

        let ears = { (state: IslandState) in CGSize(width: model.size(for: state).width, height: notch.height) }

        // All the small "around the notch" states on one sheet; the red box is the physical notch.
        func peek<V: View>(_ title: String, _ state: IslandState, _ view: V) -> some View {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 10)).foregroundStyle(.black).frame(width: 110, alignment: .trailing)
                view
                    .frame(width: ears(state).width, height: model.size(for: state).height)
                    .background(Color.black)
                    .overlay(Rectangle().strokeBorder(.red, lineWidth: 1).frame(width: notch.width))
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark)
                Spacer(minLength: 0)
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 8) {
            peek("pet", .idle, PetEarView(model: model))
            peek("music", .music, CompactMusicView(model: model))
            peek("agent", .agent, AgentCompactView(model: model, claude: model.claude))
            peek("agent done", .agentPeek, AgentPeekView(model: model, peek: AgentPeek(project: "NotchIsland", text: "готово", mood: .happy)))
            peek("agent waits", .agentPeek, AgentPeekView(model: model, peek: AgentPeek(project: "Weather app", text: "ждёт ответа", mood: .attention)))
            peek("charging", .charging, ChargingPeekView(model: model))
            peek("build running", .notice, NoticeView(model: model, notice: Notice(
                symbol: "hammer.fill", title: "swift build", startedAt: Date().addingTimeInterval(-83), spinning: true)))
            peek("build failed", .notice, NoticeView(model: model, notice: Notice(
                symbol: "xmark.octagon.fill", tint: .red, title: "Сборка упала", detail: "2 ошибки")))
            peek("tests passed", .notice, NoticeView(model: model, notice: Notice(
                symbol: "checkmark.circle.fill", tint: .green, title: "Тесты прошли", detail: "0:42")))
            peek("low battery", .notice, NoticeView(model: model, notice: Notice(
                symbol: "battery.25percent", tint: .red, title: "Низкий заряд", detail: "10%")))
            peek("copied", .notice, NoticeView(model: model, notice: Notice(
                symbol: "doc.on.clipboard", tint: .green, title: "Скопировано", detail: "https://github.com/mindsetblind")))
            peek("color", .color, ColorPeekView(model: model, hex: "#3A7BD5"))
            peek("airpods", .device, DevicePeekView(model: model, event:
                DeviceEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 85, detail: "L 85% · R 90%")))
            peek("keyboard", .device, DevicePeekView(model: model, event:
                DeviceEvent(name: "Magic Keyboard с Touch ID", symbol: "keyboard", connected: true)))
            peek("disconnected", .device, DevicePeekView(model: model, event:
                DeviceEvent(name: "AirPods Pro", symbol: "airpodspro", connected: false)))
            peek("drive", .device, DevicePeekView(model: model, event:
                DeviceEvent(name: "Transcend 64GB", symbol: "externaldrive.fill", connected: true, detail: "свободно 12,3 ГБ")))
        }
        .padding(10)
        .frame(width: 860, alignment: .leading)
        .background(Color(white: 0.85))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("peeks.png"))
        }
        save("peek-charging", ears(.charging), ChargingPeekView(model: model))
        save("peek-color", ears(.color), ColorPeekView(model: model, hex: "#3A7BD5"))
        let devices = [
            DeviceEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 85, detail: "L 85% · R 90%"),
            DeviceEvent(name: "Magic Keyboard с Touch ID", symbol: "keyboard", connected: true),
            DeviceEvent(name: "AirPods Pro", symbol: "airpodspro", connected: false),
            DeviceEvent(name: "Transcend 64GB", symbol: "externaldrive.fill", connected: true, detail: "свободно 12,3 ГБ"),
        ]
        for (n, e) in devices.enumerated() {
            save("peek-device-\(n)", ears(.device), DevicePeekView(model: model, event: e))
        }
        if let url = model.shelf.first {
            save("shelf-item-hover", CGSize(width: 90, height: 90), ShelfItem(model: model, url: url, hover: true))
        }
    }
}

/// Debug aid: `NotchIsland --capture-collapse <dir>` opens the island in a small window on a grey
/// background, expands it, collapses it, and saves every rendered frame of the collapse as a contact sheet.
@MainActor
enum AnimationCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-collapse"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        model.refreshMediaNow()
        let size = NSSize(width: 640, height: 260)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = NSColor(white: 0.55, alpha: 1)
        let host = NSHostingView(rootView: IslandView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()

        func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func grab() -> CGImage? {
            guard let layer = host.layer else { return nil }
            let scale = 1.0
            let w = Int(size.width * scale), h = Int(size.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            if layer.isGeometryFlipped == false && !host.isFlipped {
                // AppKit layers are bottom-up already.
            } else {
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: 1, y: -1)
            }
            (layer.presentation() ?? layer).render(in: ctx)
            return ctx.makeImage()
        }

        pump(0.8)
        model.setHovering(true)
        pump(1.2)
        var frames: [(Double, CGImage)] = []
        let start = Date()
        model.setHovering(false)
        while Date().timeIntervalSince(start) < 0.75 {
            if let img = grab() { frames.append((Date().timeIntervalSince(start), img)) }
            pump(1.0 / 60)
        }
        window.orderOut(nil)

        // Contact sheet, 6 per row, top 120 px of each frame.
        let cols = 6, fw = Int(size.width), fh = Int(size.height), label = 16
        let rows = (frames.count + cols - 1) / cols
        let W = cols * (fw + 4), H = rows * (fh + label + 4)
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (n, (t, img)) in frames.enumerated() {
            let x = (n % cols) * (fw + 4), y = H - (n / cols + 1) * (fh + label + 4)
            ctx.draw(img, in: CGRect(x: x, y: y, width: fw, height: fh))
            NSString(string: String(format: "%.0f ms", t * 1000)).draw(at: NSPoint(x: x + 2, y: y + fh + 1),
                withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
        }
        if let out = ctx.makeImage(),
           let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("collapse.png"))
        }
        print("\(frames.count) frames")
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-pet <dir>` renders the Core Animation pet in every mood,
/// a few moments apart, into one sheet.
@MainActor
enum PetCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-pet"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        if let j = args.firstIndex(of: "--skin"), j + 1 < args.count { UserDefaults.standard.set(args[j + 1], forKey: "catSkin") }
        let moods: [PetMood] = CommandLine.arguments.contains("--reactions")
            ? [.idle, .happy, .scared, .sad, .waking, .waking]
            : CommandLine.arguments.contains("--shelf")
            ? [.idle, .hungry, .gaping, .munching, .full, .full]
            : [.idle, .working, .attention, .happy, .sleeping, .dancing]
        let cell = NSSize(width: 140, height: 110)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: cell.width * CGFloat(moods.count), height: cell.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .black
        let dressed: [Set<CatAccessory>] = CommandLine.arguments.contains("--accessories")
            ? [[], [.glasses], [.nightcap], [.witchHat], [.santaHat], [.beanie, .glasses]]
            : Array(repeating: [], count: moods.count)
        let views = moods.enumerated().map { i, mood -> CatNSView in
            let v = CatNSView(pointsPerCSSPixel: 64 / 30)
            v.update(mood: CommandLine.arguments.contains("--accessories") ? (i == 2 ? .sleeping : .idle) : mood, gaze: 0,
                     accessories: dressed[i])
            return v
        }
        let container = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        for (n, v) in views.enumerated() {
            v.frame = NSRect(x: CGFloat(n) * cell.width + 19, y: 14, width: 64 * 1.6, height: 64 * 1.3)
            container.addSubview(v)
        }
        window.contentView = container
        window.orderFrontRegardless()

        var shots: [CGImage] = []
        for _ in 0..<5 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.27))
            // A window capture shows exactly what's on screen (layer.render(in:) ignores 3D transforms).
            if CommandLine.arguments.contains("--window"),
               let img = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .nominalResolution]) {
                shots.append(img)
                continue
            }
            let w = Int(container.bounds.width), h = Int(container.bounds.height)
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            container.layer?.presentation()?.render(in: ctx) ?? container.layer?.render(in: ctx)
            if let img = ctx.makeImage() { shots.append(img) }
        }
        window.orderOut(nil)

        let W = Int(window.frame.width), H = Int(window.frame.height)
        let sheet = CGContext(data: nil, width: W, height: H * shots.count + 4 * shots.count, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        sheet.setFillColor(NSColor.darkGray.cgColor)
        sheet.fill(CGRect(x: 0, y: 0, width: W, height: H * shots.count + 4 * shots.count))
        for (n, img) in shots.enumerated() {
            sheet.draw(img, in: CGRect(x: 0, y: (shots.count - 1 - n) * (H + 4), width: W, height: H))
        }
        if let out = sheet.makeImage(), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("pet.png"))
        }
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-check <dir>` records the "task done" checkmark animation frame by frame.
@MainActor
enum CheckCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-check"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let size = NSSize(width: 90, height: 90)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .black
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let mark: AnyView = args.contains("--attention")
            ? AnyView(EyesView(mood: .attention).frame(width: 64, height: 64)) : AnyView(AnimatedCheckmark(size: 64))
        let host = NSHostingView(rootView: mark.frame(width: 90, height: 90).background(Color.black))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        var frames: [CGImage] = []
        let start = Date()
        while Date().timeIntervalSince(start) < (args.contains("--attention") ? 1.8 : 1.1) {
            RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 30))
            let ctx = CGContext(data: nil, width: 90, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: 90); ctx.scaleBy(x: 1, y: -1)
            (host.layer?.presentation() ?? host.layer)?.render(in: ctx)
            if let img = ctx.makeImage() { frames.append(img) }
        }
        let sheet = CGContext(data: nil, width: 94 * frames.count, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        sheet.setFillColor(NSColor.darkGray.cgColor)
        sheet.fill(CGRect(x: 0, y: 0, width: 94 * frames.count, height: 90))
        for (n, f) in frames.enumerated() { sheet.draw(f, in: CGRect(x: n * 94, y: 0, width: 90, height: 90)) }
        if let out = sheet.makeImage(), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent(args.contains("--attention") ? "attention.png" : "check.png"))
        }
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-search <dir>` opens the real clipboard search panel on sample
/// data (types a query, moves the selection) and saves what its layers render. ImageRenderer can't
/// draw text fields or scroll views, so `--snapshots` alone can't show this window.
@MainActor
enum SearchCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-search"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let history = ClipboardHistory()
        let now = Date()
        var sample: [ClipItem] = []
        for n in 0..<12 {
            let isLink = n % 3 == 0
            let text = isLink ? "https://example.com/page/\(n)" : "Заметка номер \(n): немного текста для проверки поиска"
            let date = now.addingTimeInterval(Double(-n * 400))
            sample.append(ClipItem(text: text, kind: isLink ? .link : .text, copiedAt: date,
                                   pinned: n == 4, sourceApp: n % 2 == 0 ? "Safari" : "Заметки"))
        }
        history.store.showSample(sample)
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        pump(0.3)
        let frontBefore = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-"
        ClipboardSearchWindow.shared.show(history: history, below: CGRect(x: 600, y: 900, width: 185, height: 32))
        pump(0.6)
        print("frontmost before: \(frontBefore), after: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
        guard let panel = NSApp.windows.first(where: { $0 is ClipboardSearchPanel }), let view = panel.contentView else { exit(1) }

        func save(_ name: String) {
            guard let layer = view.layer else { return }
            let size = view.bounds.size, scale: CGFloat = 2
            guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(NSColor(white: 0.5, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
            ctx.scaleBy(x: scale, y: scale)
            if view.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            layer.render(in: ctx)
            guard let image = ctx.makeImage(),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
            try? png.write(to: dir.appendingPathComponent(name + ".png"))
        }
        save("search-all")
        print("search panel is key:", panel.isKeyWindow)
        // Type "сафари"-less query and move the selection down twice.
        for ch in "номер 1" {
            let s = String(ch)
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: panel.windowNumber, context: nil, characters: s,
                                        charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0) {
                panel.sendEvent(e)
            }
        }
        pump(0.3)
        for _ in 0..<2 {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                        windowNumber: panel.windowNumber, context: nil, characters: "\u{F701}",
                                        charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125) {
                panel.sendEvent(e)
            }
        }
        pump(0.3)
        save("search-query")
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-tabs <dir>` hosts the expanded island in a real window and saves
/// what its layers render for every tab — unlike `--snapshots`, this includes scroll views.
@MainActor
enum TabsCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-tabs"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let savedTab = UserDefaults.standard.string(forKey: "selectedTab")
        defer { UserDefaults.standard.set(savedTab, forKey: "selectedTab") }

        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        let cover = args.firstIndex(of: "--cover").flatMap { $0 + 1 < args.count ? NSImage(contentsOfFile: args[$0 + 1]) : nil }
        let np = NowPlaying(source: .spotify, title: "Название трека", artist: "Исполнитель", album: "Альбом", duration: 215, position: 84,
                            isPlaying: true, volume: 60, fetchedAt: Date())
        let now = Date()
        model.clipboard.store.showSample([
            ClipItem(text: "https://github.com/apple/swift/pulls", kind: .link, copiedAt: now.addingTimeInterval(-40)),
            ClipItem(text: "swift build -c release && ./build.sh --install", kind: .text, copiedAt: now.addingTimeInterval(-300), pinned: true),
            ClipItem(text: "Очень длинный абзац текста, скопированный из заметок, чтобы проверить перенос строк и обрезку в карточке истории буфера обмена.", kind: .text, copiedAt: now.addingTimeInterval(-3600)),
            ClipItem(text: "#3A7BD5", kind: .text, copiedAt: now.addingTimeInterval(-7200)),
        ])

        let size = CGSize(width: 900, height: 560)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        var host: NSView = NSHostingView(rootView: IslandView(model: model).frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(white: 0.5)))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func shot(_ name: String) {
            pump(1.2)
            guard let layer = host.layer else { return }
            let scale: CGFloat = 2
            guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: scale, y: scale)
            if host.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            (layer.presentation() ?? layer).render(in: ctx)
            if let image = ctx.makeImage(),
               let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }

        // Collapsed.
        model.fillMusicForSnapshots(np, cover: cover, liked: true)
        shot("small-music")
        model.showVolumeForSnapshots(true)
        shot("small-volume")
        model.showVolumeForSnapshots(false)
        model.setHoverHint(true)
        shot("small-music-hover")
        model.setOverMic(true)
        Microphone.shared.fillForSnapshots(["Discord"], off: false)
        shot("mic-hover")
        model.setOverMic(false)
        model.setHoverHint(false)
        shot("mic-music")
        Microphone.shared.fillForSnapshots(["Discord"], off: true)
        shot("mic-music-off")
        model.setMenuRoom(0)
        shot("mic-menu-long")
        model.setMenuRoom(.infinity)
        Microphone.shared.fillForSnapshots([], off: false)
        model.claude.fillForSnapshots()
        model.claude.dismissPermissionsForSnapshots()
        shot("small-music-agent")
        for (name, room) in [("tight", CGFloat(43)), ("long", 0)] {
            model.setMenuRoom(room)
            shot("menu-\(name)-music")
        }
        model.setMenuRoom(.infinity)
        model.fillMusicForSnapshots(nil, cover: nil)
        shot("small-agent-waits")
        model.claude.fillForSnapshots(waiting: false)
        model.claude.dismissPermissionsForSnapshots()
        shot("small-agent")
        Microphone.shared.fillForSnapshots(["Discord"], off: false)
        model.setOverMic(true)
        model.setOverMic(false)
        shot("mic-agent")
        Microphone.shared.fillForSnapshots([], off: false)
        model.claude.fillForSnapshots(waiting: false, agent: .codex)
        model.claude.dismissPermissionsForSnapshots()
        shot("small-codex")
        // Both at work: they take turns.
        model.claude.fillForSnapshots(waiting: false, both: true)
        model.claude.dismissPermissionsForSnapshots()
        shot("small-both-1")
        pump(2.7)
        shot("small-both-2")
        model.post(.device, "x", .device(DeviceEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 85, detail: nil)), duration: 3)
        shot("small-device")
        pump(2.5)

        // The pet's newer moods, big and as beside the notch.
        let island = window.contentView!
        let moods: [PetMood] = [.hushed, .dancing, .raving, .petted, .loving, .waking]
        window.contentView = NSHostingView(rootView: VStack(spacing: 30) {
            HStack(spacing: 20) { ForEach(Array(moods.enumerated()), id: \.offset) { PetFace(mood: $1, size: 70) } }
            HStack(spacing: 20) { ForEach(Array(moods.enumerated()), id: \.offset) { PetView(mood: $1).frame(width: 112) } }
        }.frame(width: size.width, height: size.height).background(.black))
        host = window.contentView!
        shot("pet-moods")
        window.contentView = island
        host = island

        // Open.
        model.setHovering(true)
        AgentHistoryStore.shared.fillForSnapshots()
        model.selectTab(.music)
        shot("home-agents")
        model.claude.clearForSnapshots()
        shot("home-quiet")
        model.setHovering(false)
        Microphone.shared.fillForSnapshots(["Discord"], off: true)
        shot("mic-idle-off")
        model.setHovering(true)
        shot("mic-open-off")
        Microphone.shared.fillForSnapshots([], off: false)
        for (name, card) in [("claude", IslandModel.AgentCard.limits(.claude)), ("codex", .limits(.codex)), ("sessions", .sessions(.codex))] {
            model.agentCard = card
            shot("home-limits-\(name)")
        }
        model.agentCard = nil
        model.fillMusicForSnapshots(np, cover: cover, liked: true)
        shot("home-music")
        MusicDiary.shared.fillForSnapshots()
        model.toggleWeek()
        shot("home-week")
        model.toggleWeek()
        var shuffled = np
        shuffled.isShuffling = true
        model.fillMusicForSnapshots(shuffled, cover: cover, liked: true)
        shot("home-music-on")
        model.fillMusicForSnapshots(np, cover: cover, liked: true)
        Snapshots.fillDeveloperSample(model.developer.tracker)
        for tab in IslandTab.allCases where tab != .music {
            model.selectTab(tab)
            AgentHistoryStore.shared.fillForSnapshots()
            shot("tab-\(tab.rawValue)")
        }
        // The shelf with files (the first one as if under the pointer), then both sizes of the floating player.
        if let i = args.firstIndex(of: "--cover"), i + 1 < args.count {
            let picture = URL(fileURLWithPath: args[i + 1])
            model.fillForSnapshots(shelf: [picture, URL(fileURLWithPath: "/usr/share/dict/README"), URL(fileURLWithPath: "/System/Applications/Notes.app")],
                                   colors: model.colorHistory)
            model.selectTab(.shelf)
            shot("shelf-files")
            if let i = args.firstIndex(of: "--sounds"), i + 1 < args.count {
                let sounds = args[i + 1].split(separator: ":").map { URL(fileURLWithPath: String($0)) }
                model.fillForSnapshots(shelf: sounds + [picture], colors: model.colorHistory)
                pump(2)
                shot("shelf-sounds")
                let settings = AppSettings.shared, was = (settings.ideaKeyTonic, settings.ideaKeyMinor)
                (settings.ideaKeyTonic, settings.ideaKeyMinor) = (9, true)
                shot("idea-key")
                MacSampler.shared.fillForSnapshots(recording: true, at: 7)
                shot("sample-recording")
                MacSampler.shared.fillForSnapshots(recording: false)
                (settings.ideaKeyTonic, settings.ideaKeyMinor) = was
                let idea = IdeaRecorder.shared
                for (name, phase, time) in [("count", IdeaRecorder.Phase.recording, -2.5), ("recording", .recording, 3), ("working", .working, 0)] {
                    idea.fillForSnapshots(phase, at: time)
                    shot("idea-\(name)")
                }
                idea.fillForSnapshots(.idle)
                model.fillForSnapshots(shelf: sounds + sounds.map { $0.appendingPathComponent("x") }, colors: model.colorHistory)
                shot("shelf-sounds-many")
            }
            let players = HStack(alignment: .top, spacing: 20) {
                FloatingPlayerView(model: model, size: .mini).frame(width: 340, height: 68)
                FloatingPlayerView(model: model, size: .cover).frame(width: 320, height: 320)
                VStack {
                    ShelfItem(model: model, url: picture, hover: true).frame(width: 138, height: IslandModel.cardHeight).environment(\.colorScheme, .dark)
                    ShelfItem(model: model, url: picture, hover: true, choosing: true).frame(width: 138, height: IslandModel.cardHeight).environment(\.colorScheme, .dark)
                }
            }
            window.contentView = NSHostingView(rootView: IslandView(model: model).frame(width: 0, height: 0).hidden()
                .overlay(alignment: .topLeading) { players.fixedSize() }
                .frame(width: size.width, height: size.height, alignment: .topLeading).background(Color(white: 0.5)))
            host = window.contentView!
            shot("floating")
        }
        UserDefaults.standard.set(savedTab, forKey: "selectedTab")
        exit(0)
    }
}

/// Debug aid: `NotchIsland --convert-all <dir>` turns every file there into every format it offers and quits.
@MainActor
enum ConvertCheck {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--convert-all"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        _ = NSApplication.shared
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var log = ""
        Task {
            for file in files.sorted(by: { $0.path < $1.path }) {
                for format in ConvertFormat.available(extension: file.pathExtension) {
                    let start = Date()
                    var line = "\(file.lastPathComponent) → \(format.rawValue): "
                    do { line += try await ShelfConverter.convert(file, to: format).lastPathComponent } catch { line += "ERROR \(error)" }
                    log += line + String(format: "  %.1f s\n", Date().timeIntervalSince(start))
                }
            }
            try? log.write(to: dir.appendingPathComponent("log.out"), atomically: true, encoding: .utf8)
            exit(0)
        }
        RunLoop.main.run()
    }
}

/// Debug aid: `NotchIsland --bench-gaze` hosts the real island in a window and drives the pet's
/// gaze the way cursor movement near the top of the screen does (~60 changes/s for 6 s), then prints
/// the CPU time the process spent. Used to measure per-update cost of the island view.
@MainActor
enum GazeBenchmark {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--bench-gaze") else { return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        let size = NSSize(width: 900, height: 200)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: IslandView(model: model))
        window.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func cpu() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        pump(1.5)
        let c0 = cpu(), t0 = Date()
        var i = 0
        while Date().timeIntervalSince(t0) < 6 {
            model.setPetGaze((CGFloat(sin(Double(i) * 0.15)) * 4).rounded() / 4)
            i += 1
            pump(1.0 / 60)
        }
        let used = cpu() - c0, wall = Date().timeIntervalSince(t0)
        print(String(format: "gaze updates: %d, CPU %.2f s over %.1f s = %.1f%%", i, used, wall, used / wall * 100))
        exit(0)
    }
}

/// Debug aid: `NotchIsland --bench-states` shows each collapsed state in the real island for 4 s and
/// prints the CPU the process spent on it (render + animations), to find expensive states.
@MainActor
enum StatesBenchmark {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--bench-states") else { return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 900, height: 200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: IslandView(model: model))
        window.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func cpu() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        func measure(_ name: String, _ setUp: () -> Void) {
            setUp()
            let c0 = cpu()
            pump(4)
            print(String(format: "%-28@ %5.1f%%", name as NSString, (cpu() - c0) / 4 * 100))
        }
        pump(1.5)
        if CommandLine.arguments.contains("--churn") {
            window.setContentSize(NSSize(width: 900, height: 640))
            model.refreshMediaNow()
            pump(1)
            print("churning, pid \(getpid())")
            let c0 = cpu()
            for i in 0..<14 {
                if i % 2 == 0 {
                    model.post(.agent, "c", .agentPeek(AgentPeek(project: "NotchIsland", text: "готово", mood: .happy)), duration: 30)
                } else {
                    model.activities.dismissAll(.agent)
                }
                pump(1)
            }
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            print(String(format: "churn avg %.1f%%  (process total user %.2f s, sys %.2f s, involuntary ctx switches %ld, voluntary %ld)",
                         (cpu() - c0) / 14 * 100,
                         Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6,
                         Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6, u.ru_nivcsw, u.ru_nvcsw))
            exit(0)
        }
        if CommandLine.arguments.contains("--real") {
            window.setContentSize(NSSize(width: 900, height: 640))
            model.refreshMediaNow()
            pump(1)
            measure("music playing (compact)") {}
            measure("claude starts working") {
                model.claude.handleHookEvent(["hook_event_name": "UserPromptSubmit", "session_id": "bench", "cwd": "/tmp/bench"], connection: -1)
            }
            measure("claude working") {}
            do {
                model.claude.handleHookEvent(["hook_event_name": "Stop", "session_id": "bench", "cwd": "/tmp/bench"], connection: -1)
                var line = "Stop, CPU per 0.25 s:"
                for _ in 0..<20 {
                    let c0 = cpu()
                    pump(0.25)
                    line += String(format: " %.0f", (cpu() - c0) / 0.25 * 100)
                }
                print(line + " (%)")
            }
            measure("after готово") {}
            measure("after готово (2)") {}
            exit(0)
        }
        if CommandLine.arguments.contains("--tail") {
            measure("device peek") {
                model.post(.device, "d", .device(DeviceEvent(name: "AirPods", symbol: "airpods", connected: true)), duration: 30)
            }
            model.activities.dismissAll(.device)
            print("idling for sampling, pid \(getpid())")
            for _ in 0..<5 { measure("  idle after device") {} }
            exit(0)
        }
        measure("idle (pet)") {}
        measure("sound Glass") { NSSound(named: "Glass")?.play() }
        measure("idle after sound") {}
        measure("pet happy (cheer)") { model.cheer() }
        measure("idle after cheer") {}
        measure("agent done (checkmark)") {
            model.post(.agent, "a", .agentPeek(AgentPeek(project: "NotchIsland", text: "готово", mood: .happy)), duration: 30)
        }
        model.activities.dismissAll(.agent)
        measure("  idle after checkmark") {}
        measure("agent waits (attention)") {
            model.post(.agent, "b", .agentPeek(AgentPeek(project: "NotchIsland", text: "ждёт ответа", mood: .attention)), duration: 30)
        }
        model.activities.dismissAll(.agent)
        measure("  idle after attention") {}
        measure("device peek") {
            model.post(.device, "d", .device(DeviceEvent(name: "AirPods", symbol: "airpods", connected: true, battery: 80)), duration: 30)
        }
        model.activities.dismissAll(.device)
        measure("  idle after device") {}
        measure("notice with timer+spinner") {
            model.post(.developer, "x", .notice(Notice(symbol: "hammer.fill", title: "swift build", startedAt: Date(), spinning: true)), duration: 30)
        }
        model.activities.dismissAll(.developer)
        measure("  idle after notice") {}
        measure("back to idle") {}
        exit(0)
    }
}

/// Debug aid: `NotchIsland --bench-glow [--still] [--view none|equalizer|eyes-<mood>|icosa-<mood>] [--dark] [--for 40]`
/// shows one moving part of the island, so its cost can be read from `top` (this process and WindowServer).
@MainActor
enum GlowBenchmark {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.contains("--bench-glow") else { return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        model.fillMusicForSnapshots(NowPlaying(source: .spotify, title: "A", artist: "B", album: "C", duration: 600, position: 1, isPlaying: true,
                                               fetchedAt: Date()), cover: nil)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 320, height: 60), styleMask: .borderless, backing: .buffered, defer: false)
        let value = { (flag: String) in args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let glow = CoverGlowView(palette: .silver, moving: !args.contains("--still"), opacity: 0.6, notch: model.notchSize)
        let moods: [String: PetMood] = ["idle": .idle, "working": .working, "dancing": .dancing, "sleeping": .sleeping]
        let view: AnyView = switch value("--view") ?? "glow" {
        case "none": AnyView(Color.black)
        case "equalizer": AnyView(EqualizerView(isPlaying: true, tint: .white).frame(width: 20, height: 16))
        case let name where name.hasPrefix("eyes-"):
            AnyView(EyesView(mood: moods[String(name.dropFirst(5))] ?? .idle).frame(width: 40, height: 22))
        case let name where name.hasPrefix("icosa-"):
            AnyView(IcosaPetView(input: IcosaInput(mood: moods[String(name.dropFirst(6))] ?? .idle)).frame(width: 40, height: 26))
        default: AnyView(glow)
        }
        window.contentView = NSHostingView(rootView: view.frame(width: 289, height: 32).background(.black))
        window.level = .statusBar   // a covered window, or one on another desktop, may stop drawing
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.orderFrontRegardless()
        if args.contains("--dark") {
            // As if the display went off: this centre is the process's own.
            ScreenRest.onChange { _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
            }
        }
        // Real event handling: without it the system never says that the window is visible.
        let end = Date().addingTimeInterval(value("--for").flatMap(Double.init) ?? 40)
        while let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-line-yield <dir>`: the song's line shown, folded away and back, and
/// what the window list says is under it on this screen right now. The pointer isn't touched.
@MainActor
enum LineYieldCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-line-yield"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let saved = UserDefaults.standard.object(forKey: "showLyrics")
        AppSettings.shared.showLyrics = true
        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        let np = NowPlaying(source: .spotify, title: "Название трека", artist: "Исполнитель", album: "Альбом", duration: 215, position: 2,
                            isPlaying: true, volume: 60, fetchedAt: Date())
        model.lyrics.remember(SyncedLyrics(lrc: "[00:01.00] Утро медленно плывёт\n[00:50.00] Дальше")!, for: np.trackKey)
        let size = CGSize(width: 400, height: 100)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: IslandView(model: model).frame(width: size.width, height: size.height, alignment: .top).background(Color(white: 0.5)))
        window.contentView = host
        window.orderFrontRegardless()
        func shot(_ name: String) {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            print(name, "height", model.islandSize.height, "line zone", model.lyricLineHeight ?? 0)
            guard let layer = host.layer, let ctx = CGContext(data: nil, width: 800, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: 2, y: 2)
            if host.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            (layer.presentation() ?? layer).render(in: ctx)
            if let image = ctx.makeImage() {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }
        model.fillMusicForSnapshots(np, cover: nil)
        shot("1-shown")
        model.setLineYields(true)
        shot("2-pointer-near")
        model.setLineYields(false)
        shot("3-back")
        model.setLineCovers(true)
        shot("4-window-under")
        if let screen = NSScreen.screens.first {
            let zone = CGRect(x: screen.frame.midX - 145, y: screen.safeAreaInsets.top, width: 290, height: 28)
            let start = Date()
            let windows = LineCover.windows()
            print("windows:", windows.filter { $0.layer == 0 }.count, "under the line now:", LineYield.isCovered(zone, by: windows, me: getpid()),
                  String(format: "%.1f ms", Date().timeIntervalSince(start) * 1000))
        }
        UserDefaults.standard.set(saved, forKey: "showLyrics")
        UserDefaults.standard.synchronize()
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-lyric-swap <dir>`: one lyric line giving way to the next, frame by frame.
@MainActor
enum LyricSwapCapture {
    private final class Line: ObservableObject { @Published var text = "♪ Я вижу свет в конце тоннеля" }

    private struct Strip: View {
        @ObservedObject var line: Line
        var body: some View {
            ZStack {
                Text(line.text).font(.system(size: 12.5)).foregroundStyle(Color(red: 0.8, green: 0.85, blue: 1))
                    .frame(width: 300, height: 20).id(line.text).transition(.lyricSwap)
            }
            .frame(width: 300, height: 20).clipped()
            .background(.black)
        }
    }

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-lyric-swap"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let line = Line(), size = NSSize(width: 300, height: 20)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Strip(line: line))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func grab() -> CGImage? {
            guard let layer = host.layer, let ctx = CGContext(data: nil, width: 600, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.scaleBy(x: 2, y: 2)
            (layer.presentation() ?? layer).render(in: ctx)
            return ctx.makeImage()
        }
        pump(0.6)
        var frames: [(Double, CGImage)] = []
        let start = Date()
        withAnimation(IslandModel.spring) { line.text = "♪ И он горит, пока мы рядом" }
        while Date().timeIntervalSince(start) < 0.7 {
            if let img = grab() { frames.append((Date().timeIntervalSince(start), img)) }
            pump(1.0 / 30)
        }
        let W = 600 + 80, H = frames.count * 44
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (n, (t, img)) in frames.enumerated() {
            let y = H - (n + 1) * 44
            ctx.draw(img, in: CGRect(x: 80, y: y + 2, width: 600, height: 40))
            NSString(string: String(format: "%.0f ms", t * 1000)).draw(at: NSPoint(x: 6, y: y + 14),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
        }
        if let out = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("lyric-swap.png"))
        }
        exit(0)
    }
}

/// Debug aid: `NotchIsland --capture-translation <dir> [--cover <png>] [--download]`: made-up songs go through
/// the real translator; the island is drawn collapsed and open. `--download` also opens the language window.
@MainActor
enum TranslationCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-translation"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        // The user's own choices come back afterwards.
        let keys = ["showLyrics", "translateLyrics", "selectedTab"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        func finish() -> Never {
            for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) }
            UserDefaults.standard.synchronize()
            exit(0)
        }

        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        let cover = args.firstIndex(of: "--cover").flatMap { $0 + 1 < args.count ? NSImage(contentsOfFile: args[$0 + 1]) : nil }
        let songs = [
            "en": "[00:01.00] Morning is slow\n[00:20.00] I keep the kitchen light on every night in case you find your way\n[00:40.00] Oh\n[00:60.00] Leave the keys under the mat",
            "es": "[00:01.00] La lluvia cae sobre la ventana\n[00:20.00] Debería haberte llamado ayer",
            "ru": "[00:01.00] Дождь стучит в моё окно\n[00:20.00] Я так и не перезвонил тебе",
        ]
        func play(_ name: String, at position: Double) {
            let np = NowPlaying(source: .spotify, title: "Название трека", artist: "Исполнитель " + name, album: "Альбом", duration: 215, position: position,
                                isPlaying: true, volume: 60, fetchedAt: Date())
            model.lyrics.remember(SyncedLyrics(lrc: songs[name]!)!, for: np.trackKey)
            model.fillMusicForSnapshots(np, cover: cover, liked: true)
        }

        let size = CGSize(width: 900, height: 330)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: IslandView(model: model).frame(width: size.width, height: size.height, alignment: .top).background(Color(white: 0.5)))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func shot(_ name: String) {
            pump(1.2)
            guard let layer = host.layer, let ctx = CGContext(data: nil, width: 1800, height: 660, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: 2, y: 2)
            if host.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            (layer.presentation() ?? layer).render(in: ctx)
            if let image = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }

        AppSettings.shared.showLyrics = true
        AppSettings.shared.translateLyrics = true
        play("en", at: 2)
        let start = Date()
        while model.lyrics.translator.table.isEmpty, Date().timeIntervalSince(start) < 15 { pump(0.02) }
        print(String(format: "translated in %.2f s", Date().timeIntervalSince(start)), model.lyrics.translator.table)
        shot("small-short")
        play("en", at: 21)
        shot("small-long")
        play("en", at: 41)
        shot("small-same")
        play("en", at: 61)
        model.setHovering(true)
        model.selectTab(.music)
        shot("open")
        play("en", at: 21)
        shot("open-long")
        AppSettings.shared.translateLyrics = false
        shot("open-off")
        AppSettings.shared.translateLyrics = true
        shot("open-on-again")
        play("es", at: 2)
        shot("open-download")
        print("es:", model.lyrics.translator.offer)
        play("ru", at: 2)
        shot("open-russian")
        print("ru:", model.lyrics.translator.offer)
        if args.contains("--download") {
            play("es", at: 2)
            pump(0.5)
            model.lyrics.translator.download()
            pump(4)
            for w in NSApp.windows where w.isVisible { print("window:", w.title, w.frame.size, "sheet:", w.attachedSheet.map { "\($0.frame.size)" } ?? "none") }
        }
        finish()
    }
}

/// Debug aid: `NotchIsland --capture-ray <dir>` runs the light along the island's edge for a few events,
/// saves frames of it and prints the CPU it cost.
@MainActor
enum RayCapture {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-ray"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let model = IslandModel()
        model.notchSize = CGSize(width: 185, height: 32)
        let size = CGSize(width: 560, height: 150)
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: IslandView(model: model).frame(width: size.width, height: size.height, alignment: .top)
            .background(Color(hex: "#34384F")))
        window.contentView = host
        window.orderFrontRegardless()
        func pump(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func cpu() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        func shot(_ name: String) {
            guard let layer = host.layer,
                  let ctx = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: 2, y: 2)
            if host.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            (layer.presentation() ?? layer).render(in: ctx)
            guard let image = ctx.makeImage() else { return }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        let events: [(String, ActivityKind, IslandActivity)] = [
            ("claude", .agent, .agentPeek(AgentPeek(project: "NotchIsland", text: "готово", mood: .happy))),
            ("airpods", .device, .device(DeviceEvent(name: "AirPods Pro", symbol: "airpodspro", connected: true, battery: 85))),
            ("file", .download, .notice(Notice(symbol: "arrow.down.circle.fill", tint: .blue, title: "Макет.pdf", detail: "загружено"))),
        ]
        pump(1.5)
        for (name, kind, event) in events {
            model.post(kind, name, event, duration: 3.5)
            pump(EdgeRayNSView.delay)
            var at = 0.0
            for t in [0.25, 0.5, 0.7, 0.9, 1.3] {
                pump(t - at)
                at = t
                shot("\(name)-\(Int(t * 100))")
            }
            pump(3.2)
        }
        // The user's own setting stays as it was.
        let saved = UserDefaults.standard.object(forKey: "edgeRay")
        defer { exit(0) }
        defer { UserDefaults.standard.set(saved, forKey: "edgeRay") }
        for on in [false, true] {
            model.settings.edgeRay = on
            var spent = 0.0
            for n in 0..<3 {
                let before = cpu()
                model.post(.download, "bench-\(on)-\(n)", events[2].2, duration: 2.8)
                pump(3.6)
                spent += cpu() - before
            }
            print(String(format: "ray %@: %.0f ms of CPU per event", on ? "on " : "off", spent / 3 * 1000))
        }
    }
}
