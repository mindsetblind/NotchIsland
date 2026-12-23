import AppKit
import NotchIslandCore
import SwiftUI

/// Regular titled window hosting the settings (the island itself can't take keyboard input).
/// Black with cards, like the open island: sections on the left, the chosen one on the right.
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(model: IslandModel) {
        if window == nil {
            let w = EditableWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "Настройки NotchIsland"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.useIslandLook()
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 760, height: 580))
            w.contentMinSize = NSSize(width: 660, height: 440)
            w.setFrameAutosaveName("NotchIslandSettings")
            if !w.setFrameUsingName("NotchIslandSettings") { w.center() }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

extension NSWindow {
    func useIslandLook() {
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .black
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
    }
}

/// A window whose text fields get ⌘A / ⌘C / ⌘V / ⌘X / ⌘Z without a menu bar (see EditShortcuts).
final class EditableWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        super.performKeyEquivalent(with: event) || EditShortcuts.handle(event)
    }
}

/// Sections of the Settings window, in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, peeks, pet, music, agents, tools, home, portal, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "Остров"
        case .peeks:   "Уведомления"
        case .pet:     "Pet"
        case .music:   "Музыка"
        case .agents:  "Агенты"
        case .tools:   "Инструменты"
        case .home:    "Дом"
        case .portal:  "Portal"
        case .about:   "О программе"
        }
    }

    var icon: String {
        switch self {
        case .general: "rectangle.topthird.inset.filled"
        case .peeks:   "bell"
        case .pet:     "eyes"
        case .music:   "music.note"
        case .agents:  "terminal"
        case .tools:   "wrench.and.screwdriver"
        case .home:    "house"
        case .portal:  "iphone"
        case .about:   "info.circle"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: IslandModel
    @AppStorage("settingsPane") private var pane: SettingsPane = .general

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(SettingsPane.allCases) { p in row(p) }
                Spacer(minLength: 0)
            }
            .padding(.top, 44)
            .padding(.leading, 14)
            .frame(width: 184)
            VStack(alignment: .leading, spacing: 0) {
                Text(pane.title).font(.system(size: 20, weight: .semibold))
                    .padding(.leading, 22)
                    .padding(.top, 18)
                detail(pane).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .id(pane)
        }
        .foregroundStyle(.white)
        .background(.black)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 660, minHeight: 440)
    }

    private func row(_ p: SettingsPane) -> some View {
        let selected = p == pane
        return Button { pane = p } label: {
            HStack(spacing: 10) {
                Image(systemName: p.icon).font(.system(size: 13, weight: .medium)).frame(width: 18)
                Text(p.title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Color.black : .white.opacity(0.65))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(.white.opacity(selected ? 0.92 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(SoftButtonStyle(corner: 16, scale: 1.02))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder private func detail(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettings()
        case .peeks:   PeekSettings(calendar: model.calendar)
        case .pet:     PetSettings()
        case .music:   MusicSettings(model: model)
        case .agents:  SettingsPage { AgentSettings(); DeveloperSettings() }
        case .tools:   SettingsPage { ClipboardSettings(history: model.clipboard); MicSettings(); BeatmakerSettings(); CleaningSettings() }
        case .home:    HomeSettings(home: SmartHomeController.shared)
        case .portal:  PortalSettings(portal: PortalService.shared)
        case .about:   AboutSettings(model: model)
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var hasAccess = MenuBarWatcher.shared.hasAccess

    var body: some View {
        SettingsPage {
            SettingsSection {
                SettingsPicker("Раскрывать", selection: $settings.openMode) {
                    ForEach(AppSettings.OpenMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Открывать и закрывать по ⌥Space", isOn: $settings.hotKeyEnabled)
                SettingsPicker("Экран", selection: $settings.islandScreen) {
                    ForEach(IslandScreenChoice.allCases, id: \.self) { Text(AppSettings.title($0)).tag($0) }
                }
                Toggle("Запускать при входе в систему", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in LoginItem.setEnabled(on) }
            } header: {
                SettingsHeader("Основное", info: "На экране без выреза остров — небольшая «пилюля» по центру верхнего края.")
            }
            SettingsSection {
                Toggle("Показывать, что играет", isOn: $settings.showCompactMusic)
                Toggle("Цвет обложки вокруг выреза", isOn: $settings.coverGlow)
                if settings.coverGlow {
                    SettingsPicker("Яркость", selection: $settings.coverGlowBright) {
                        Text("Мягкая").tag(false)
                        Text("Яркая").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Беречь батарею", isOn: $settings.coverGlowSavesBattery)
                        .help("Без зарядки цвет не движется")
                }
                Toggle("Музыка двумя пальцами", isOn: $settings.islandGestures)
                    .help("Влево и вправо меняют трек, вверх и вниз — громкость плеера")
                Toggle("Уступать место длинному меню", isOn: $settings.freeMenuBar)
                    .onChange(of: settings.freeMenuBar) { _, _ in MenuBarWatcher.shared.check() }
                if settings.freeMenuBar, !hasAccess {
                    HStack {
                        Text("Точнее с «Универсальным доступом»").foregroundStyle(.secondary)
                        Spacer()
                        Button("Разрешить…") { MenuBarWatcher.shared.askForAccess() }
                    }
                }
            } header: {
                SettingsHeader("Свёрнутый остров", info: "«Музыка двумя пальцами»: проведи по трекпаду, когда курсор на острове. Влево — следующий трек, вправо — предыдущий, вверх и вниз — громкость плеера.\n\n«Беречь батарею»: без зарядки цвет не движется. На паузе, на заблокированном экране и в режиме энергосбережения он неподвижен всегда.\n\nКогда меню приложения доходит до острова, он сужается слева, а если места нет совсем, уходит вправо от выреза. С «Универсальным доступом» остров видит, где кончается меню любого приложения (только положение пунктов), без него — знает самые частые.")
            }
            SettingsSection {
                ForEach(Array(settings.liveActivityOrder.enumerated()), id: \.element) { index, kind in
                    HStack {
                        Text(PeekSettings.title(kind))
                        Spacer()
                        Button { settings.moveLiveActivity(kind, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0)
                            .accessibilityLabel("\(PeekSettings.title(kind)): выше")
                        Button { settings.moveLiveActivity(kind, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == settings.liveActivityOrder.count - 1)
                            .accessibilityLabel("\(PeekSettings.title(kind)): ниже")
                    }
                }
            } header: {
                SettingsHeader("Что важнее", info: "Если идёт несколько дел сразу, свёрнутый остров показывает верхнее из них.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccess = MenuBarWatcher.shared.hasAccess
        }
    }
}

struct PeekSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject var calendar: CalendarMonitor

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Луч по краю выреза", isOn: $settings.edgeRay)
                    .help("Свет пробегает по краю, когда что-то случилось; цвет подсказывает, что именно")
            }
            SettingsSection {
                Toggle("Зарядка", isOn: $settings.showChargingPeek)
                alert(.battery)
                Toggle("AirPods и другие Bluetooth-устройства", isOn: $settings.showBluetoothPeek)
                Toggle("Флешки и внешние диски", isOn: $settings.showDrivePeek)
                alert(.disk)
            } header: { SettingsHeader("Mac") }
            SettingsSection {
                ForEach(AlertToggle.all.filter { ![.battery, .disk].contains($0.kind) }, id: \.kind) { alert($0.kind) }
            } header: { SettingsHeader("NotchIsland") }
            SettingsSection {
                Toggle("Завершённые загрузки", isOn: $settings.downloadsWatchEnabled)
                Toggle("События календаря", isOn: $settings.calendarEnabled)
                if settings.calendarEnabled {
                    SettingsPicker("Напоминать за", selection: $settings.calendarLeadMinutes) {
                        ForEach([1, 5, 10, 15], id: \.self) { Text("\($0) мин").tag($0) }
                    }
                    if calendar.access == .denied {
                        HStack {
                            Text("Нет доступа к календарю").foregroundStyle(.secondary)
                            Spacer()
                            Button("Открыть настройки") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                    }
                }
            } header: {
                SettingsHeader("С разрешением macOS", info: "При включении macOS спросит доступ к папке «Загрузки» или к календарю. Данные читаются только на этом Mac.")
            }
        }
    }

    @ViewBuilder private func alert(_ kind: ActivityKind) -> some View {
        if let item = AlertToggle.all.first(where: { $0.kind == kind }) {
            Toggle(item.title, isOn: Binding(get: { settings.isActivityEnabled(kind) },
                                             set: { settings.setActivity(kind, enabled: $0) }))
        }
    }
}

/// Alert kinds with a plain on/off switch (the older ones above have their own settings keys).
struct AlertToggle {
    let kind: ActivityKind
    let title: String
    static let all = [
        AlertToggle(kind: .battery, title: "Низкий заряд"),
        AlertToggle(kind: .disk, title: "Мало места на диске"),
        AlertToggle(kind: .color, title: "Пипетка: цвет скопирован"),
        AlertToggle(kind: .clipboard, title: "Буфер: скопировано из истории"),
        AlertToggle(kind: .portal, title: "Portal: файл прилетел с iPhone"),
        AlertToggle(kind: .polygon, title: "Polygon: задача сделана, скоро событие"),
    ]
}

extension PeekSettings {
    static func title(_ kind: ActivityKind) -> String {
        switch kind {
        case .agent: return "Агент работает"
        case .developer: return "Задачи разработчика (сборки, тесты)"
        case .music: return "Музыка"
        default: return kind.rawValue
        }
    }
}

private struct ClipboardSettings: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        SettingsSection {
            Toggle("Вести историю", isOn: $settings.clipboardEnabled)
            if settings.clipboardEnabled {
                Toggle("Пауза", isOn: $settings.clipboardPaused)
                Toggle("Поиск по ⌃⌥V", isOn: $settings.clipboardHotKey)
                Toggle("Пропускать пароли и токены", isOn: $settings.clipboardSkipSecrets)
                Toggle("Хранить между перезапусками", isOn: $settings.clipboardPersist)
                SettingsPicker("Сколько записей", selection: $settings.clipboardMaxItems) {
                    ForEach([20, 50, 100, 200], id: \.self) { Text("\($0)").tag($0) }
                }
                SettingsPicker("Как долго", selection: $settings.clipboardMaxAgeDays) {
                    Text("1 день").tag(1)
                    Text("7 дней").tag(7)
                    Text("30 дней").tag(30)
                    Text("Без срока").tag(0)
                }
            }
            if !history.store.items.isEmpty {
                HStack {
                    Text("В истории: \(history.store.items.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Очистить, кроме закреплённых") { history.store.clearUnpinned() }
                    Button("Удалить всё…", role: .destructive) { history.confirmClearAll() }
                }
            }
        } header: {
            SettingsHeader("Буфер обмена", info: "Сохраняются только текст и ссылки, и только на этом Mac: ~/Library/Application Support/NotchIsland/clipboard-history.json.\n\nВсегда пропускается то, что менеджеры паролей помечают как скрытое, и всё скопированное, пока они на переднем плане. «Пропускать пароли и токены» узнаёт ещё частые форматы ключей и случайные строки, но не любой секрет.\(history.skippedSecrets > 0 ? " Пропущено с запуска: \(history.skippedSecrets)." : "")\n\nЗакреплённые записи не удаляются по сроку.")
        }
    }
}

private struct MusicSettings: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var settings = AppSettings.shared
    @State private var clientID = ""

    var body: some View {
        SettingsPage {
            SettingsSection {
                if model.spotifyLoggedIn {
                    HStack {
                        DoneLabel("Вход выполнен")
                        Spacer()
                        Button("Выйти") { model.spotifyLogout() }
                    }
                } else {
                    SettingsField(title: "Client ID", text: $clientID, prompt: "из developer.spotify.com")
                        .onSubmit { model.setSpotifyClientID(clientID) }
                    HStack {
                        Text("Нужен для плейлиста и «Нравится»").foregroundStyle(.secondary)
                        Spacer()
                        Button("Войти") {
                            model.setSpotifyClientID(clientID)
                            model.spotifyLogin()
                        }
                        .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            } header: {
                SettingsHeader("Spotify", info: "1. На developer.spotify.com создай приложение.\n2. Redirect URI в его настройках: \(SpotifyWeb.redirectURI)\n3. Скопируй Client ID сюда и войди.\n\nОбложка, пауза и перемотка работают и без входа.")
            }
            SettingsSection {
                if model.mediaProblem == .denied(.music) {
                    HStack {
                        Text("Нет доступа к «Музыке»").foregroundStyle(.secondary)
                        Spacer()
                        Button("Разрешить…") { model.openAutomationSettings() }
                    }
                } else {
                    DoneLabel("Вход не нужен")
                }
            } header: {
                SettingsHeader("Apple Music", info: "Остров управляет приложением «Музыка»: обложка, перемотка, громкость, перемешивание, «Нравится», плейлист и текст песни.\n\nУ радио и треков не из медиатеки «Музыка» не отдаёт плейлист и может не принять «Нравится».")
            }
            SettingsSection {
                Toggle("Текст песни", isOn: $settings.showLyrics)
                if #available(macOS 15, *), settings.showLyrics {
                    Toggle("Перевод текста на русский", isOn: $settings.translateLyrics)
                }
                if settings.showLyrics {
                    Toggle("Текст не закрывает окна", isOn: $settings.lyricsAvoidWindows)
                        .help("Строка под вырезом видна, только когда под ней нет окна. На карточке музыки текст есть всегда")
                }
                Toggle("Играет что-то одно", isOn: $settings.onePlayerAtATime)
                Toggle("Помнить, что играло", isOn: $settings.musicDiary)
                if settings.musicDiary {
                    HStack {
                        Text("Музыка за неделю").foregroundStyle(.secondary)
                        Spacer()
                        Button("Очистить") { MusicDiary.shared.clear() }
                    }
                }
                HStack(spacing: 10) {
                    Text("Картинка, если нет обложки")
                    Spacer()
                    if settings.hasCustomPlaceholder {
                        Button("Сбросить") { settings.resetPlaceholder() }
                    }
                    Button("Выбрать…") { settings.choosePlaceholder() }
                    Group {
                        if let picture = settings.placeholderPicture {
                            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.1).overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.6)))
                        }
                    }
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            } header: {
                SettingsHeader("Плеер", info: "Слова берутся с lrclib.net: туда уходят название, исполнитель, альбом и длительность трека. Есть не для всех песен.\n\n«Играет что-то одно»: Spotify ставит видео на паузу и наоборот.\n\n«Помнить, что играло»: треки, артисты и часы за неделю, кнопка с графиком на вкладке «Главная». Хранится только на этом Mac, не дольше пяти недель. Видео из браузера не считаются.")
            }
        }
        .onAppear { clientID = model.spotify.clientID ?? "" }
    }
}

private struct AgentSettings: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        SettingsSection {
            ForEach(CodingAgent.allCases) { AgentHookRow(agent: $0) }
            Toggle("Спрашивать разрешения в острове", isOn: $settings.claudePermissionsInIsland)
            Toggle("Предупреждать о лимите с 90%", isOn: $settings.agentLimitAlert)
        } header: {
            SettingsHeader("Claude и Codex", info: "Подключение добавляет хуки в настройки агента (с резервной копией): остров видит сессии, «готово» и «ждёт ответа». Если остров не запущен, агенты работают как обычно.\n\nЕсли не спрашивать разрешения в острове, агент спросит их у себя.")
        }
        SettingsSection {
            Toggle("Звуки агентов", isOn: $settings.claudeSounds)
            if settings.claudeSounds {
                SoundPicker(title: "Закончил работу", selection: $settings.agentDoneSound)
                SoundPicker(title: "Просит разрешение", selection: $settings.agentAskSound)
                SoundVolumeSlider(volume: $settings.agentSoundVolume, preview: settings.agentDoneSound)
            }
        } header: { SettingsHeader("Звуки") }
    }
}

/// Picks a NotificationSound and plays it on change; ▶︎ plays it again.
struct SoundPicker: View {
    let title: String
    @Binding var selection: String

    var body: some View {
        HStack {
            SettingsPicker(title, selection: $selection) {
                Section("NotchIsland") {
                    ForEach(NotificationSound.chimes) { Text($0.title).tag($0.id) }
                }
                Section("Системные") {
                    ForEach(NotificationSound.system) { Text($0.title).tag($0.id) }
                }
                Divider()
                Text(NotificationSound.none.title).tag(NotificationSound.none.id)
            }
            .onChange(of: selection) { _, id in NotificationSound.named(id).play() }
            Button { NotificationSound.named(selection).play() } label: { Image(systemName: "play.fill") }
                .buttonStyle(.plain)
                .disabled(selection == NotificationSound.none.id)
                .help("Прослушать")
                .accessibilityLabel("Прослушать «\(NotificationSound.named(selection).title)»")
        }
    }
}

/// Loudness of the agent sounds; plays the chosen sound when the knob is let go.
private struct SoundVolumeSlider: View {
    @Binding var volume: Double
    let preview: String

    var body: some View {
        HStack(spacing: 8) {
                Text("Громкость")
                Spacer()
                Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                Slider(value: $volume, in: 0.05...1) { editing in
                    if !editing { NotificationSound.named(preview).play() }
                }
                .frame(maxWidth: 220)
                .accessibilityLabel("Громкость звуков агентов")
                .accessibilityValue("\(Int((volume * 100).rounded())) процентов")
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                Text("\(Int((volume * 100).rounded()))%")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
        }
    }
}

struct AgentHookRow: View {
    let agent: CodingAgent
    @State private var installed = false

    var body: some View {
        HStack(spacing: 10) {
            AgentIcon(agent: agent, size: 18)
            Text(agent.name)
            Spacer()
            if installed {
                DoneLabel("Подключён")
                Button("Отключить…") { AgentHooks.uninstall(agent); refresh() }
            } else {
                Button("Подключить…") { AgentHooks.install(agent); refresh() }
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() { installed = AgentHooks.isInstalled(agent) }
}

private struct DeveloperSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var copied = false

    private var linkCommand: String { "ln -sf '\(DeveloperMonitor.cliPath)' /usr/local/bin/notchisland-cli" }

    var body: some View {
        SettingsSection {
            Toggle("Показывать сборки, тесты и скрипты", isOn: $settings.developerModeEnabled)
            if settings.developerModeEnabled {
                Toggle("Звук при ошибке", isOn: $settings.developerSounds)
                SettingsPicker("Предупредить, если дольше", selection: $settings.developerLongTaskMinutes) {
                    Text("5 мин").tag(5)
                    Text("10 мин").tag(10)
                    Text("30 мин").tag(30)
                    Text("Не предупреждать").tag(0)
                }
                HStack {
                    Text("Команда notchisland-cli")
                    Spacer()
                    Button(copied ? "Скопировано" : "Скопировать установку") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(linkCommand, forType: .string)
                        copied = true
                    }
                }
            }
        } header: {
            SettingsHeader("Разработка", info: "Скопируй установку и выполни её в Терминале, потом запускай задачи так:\n\nnotchisland-cli run --category build -- swift build\n\nОстров покажет таймер, затем «готово» или ошибку. Он только показывает события и ничего не выполняет; сетевого сервера нет. Формат событий для своих скриптов — docs/developer-mode.md в репозитории.")
        }
    }
}

private struct BeatmakerSettings: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        SettingsSection {
            Toggle("Инструменты для битов", isOn: $settings.beatmaker)
            if settings.beatmaker {
                HStack {
                    Text("Записи лежат в «Музыка/NotchIsland»").foregroundStyle(.secondary)
                    Spacer()
                    Button("Показать") {
                        try? FileManager.default.createDirectory(at: IdeaRecorder.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(IdeaRecorder.folder)
                    }
                }
            }
        } header: {
            SettingsHeader("Музыка на полке", info: "Темп и тональность звуков на полке, запись напетой мелодии и её ноты в MIDI.\n\nНапой или насвисти по одной ноте: аккорды не распознаются. С метрономом сначала идёт такт счёта, а ноты встают на сетку. Во время записи щелчки слышно только в наушниках, иначе их услышит микрофон.\n\nМикрофон включается только на время записи, всё считается на этом Mac.")
        }
    }
}

private struct MicSettings: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        SettingsSection {
            Toggle("Микрофон у выреза", isOn: $settings.micSwitch)
            if settings.micSwitch { Toggle("Выключать по ⌃⌥M", isOn: $settings.micHotKey) }
        } header: {
            SettingsHeader("Микрофон", info: "Когда приложение слушает микрофон, у выреза появляется значок. Клик по нему выключает микрофон сразу для всех программ, а не только для звонка.\n\nСам звук остров не слышит, только видит, кто включил микрофон. Микрофон iPhone так выключить нельзя: у него нет выключателя.\n\nПри выходе из NotchIsland микрофон включается обратно.")
        }
    }
}

private struct CleaningSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var mediaKeysBlocked = CleaningMode.shared.blocksMediaKeys

    var body: some View {
        SettingsSection {
            SettingsPicker("Длительность", selection: $settings.cleaningDuration) {
                ForEach(CleaningMode.durations, id: \.self) { d in
                    Text(d < 60 ? "\(Int(d)) с" : "\(Int(d / 60)) мин").tag(d)
                }
            }
            if !mediaKeysBlocked {
                HStack {
                    Text("Клавиши яркости и громкости работают").foregroundStyle(.secondary)
                    Spacer()
                    Button("Блокировать и их…") { CleaningMode.requestMediaKeyBlocking() }
                }
            }
        } header: { SettingsHeader("Чистка") }
        // Re-check after the user comes back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mediaKeysBlocked = CleaningMode.shared.blocksMediaKeys
        }
    }
}

private struct AboutSettings: View {
    let model: IslandModel

    var body: some View {
        SettingsPage {
            SettingsSection {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NotchIsland").font(.system(size: 15, weight: .semibold))
                        Link("Страница на GitHub", destination: URL(string: "https://github.com/mindsetblind/NotchIsland")!)
                            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button("Знакомство") { IntroWindow.shared.show(model: model) }
                    Button("Лог", action: openLog)
                }
            }
            UpdateSettings()
            UsageSettings()
        }
    }

    private func openLog() {
        let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
        let log = logs.appendingPathComponent("NotchIsland.log")
        if FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(logs)
        }
    }
}

/// Looks of the cat as tiles with a live preview (each tile shows its own skin).
struct CatSkinPicker: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 12) {
            ForEach(CatSkin.all) { skin in
                Button { selection = skin.id } label: {
                    VStack(spacing: 6) {
                        CatSkinPreview(skinID: skin.id)
                            .frame(width: 96, height: 64)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selection == skin.id ? Color.white : .clear, lineWidth: 2))
                        Text(skin.title).font(.callout)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Вид кота: \(skin.title)")
                .accessibilityAddTraits(selection == skin.id ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

/// A still cat in a given skin (the island's own cat follows the setting).
private struct CatSkinPreview: View {
    let skinID: String

    var body: some View {
        Image(nsImage: CatNSView.still(mood: .idle, pointsPerCSSPixel: 1.25, skin: CatSkin.named(skinID)))
    }
}

/// Everything about the pet: its look and its behaviour.
private struct PetSettings: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        SettingsPage {
            SettingsSection {
                SettingsPicker("Вид", selection: $settings.petStyle) {
                    ForEach(PetStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                if settings.petStyle == PetStyle.cat.rawValue {
                    CatSkinPicker(selection: $settings.catSkin)
                }
                if settings.petStyle != PetStyle.eyes.rawValue {
                    Toggle(settings.petStyle == PetStyle.cat.rawValue ? "Аксессуары по ситуации" : "Сезонные эффекты и скан при сборках",
                           isOn: $settings.petAccessories)
                }
                Toggle("Всегда виден справа от выреза", isOn: $settings.petAlwaysVisible)
                Toggle("Засыпает ночью (с 1 до 6)", isOn: $settings.petSleepsAtNight)
                    .disabled(!settings.petAlwaysVisible)
                Toggle("Виджет на рабочем столе", isOn: $settings.deskWidget)
            } header: {
                SettingsHeader("Вид", info: "Pet следит за курсором, танцует под музыку и засыпает, если долго не трогать Mac. Пока работает Claude или Codex, «Глаза» превращаются в его знак, а когда агент ждёт ответа, pet смотрит на тебя.")
            }
        }
    }
}

private struct HomeSettings: View {
    @ObservedObject var home: SmartHomeController
    @State private var clientID = ""
    @State private var code = ""

    var body: some View {
        SettingsPage {
            SettingsSection {
                if home.loggedIn {
                    HStack {
                        DoneLabel("Вход выполнен")
                        Spacer()
                        Button("Выйти") { home.logout() }
                    }
                } else {
                    SettingsField(title: "ClientID", text: $clientID, prompt: "из oauth.yandex.ru")
                        .onSubmit { home.setClientID(clientID) }
                    HStack {
                        Spacer()
                        Button("Получить код") {
                            home.setClientID(clientID)
                            home.startCodeLogin()
                        }
                        .help("Для приложения, у которого Callback URL — страница Яндекса для отладки")
                        Button("Войти через Яндекс") {
                            home.setClientID(clientID)
                            home.login()
                        }
                        .help("Для приложения с Callback URL \(YandexSmartHome.redirectURI)")
                    }
                    .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                    if home.awaitingCode {
                        HStack {
                            SettingsField(title: "Код", text: $code, prompt: "код со страницы Яндекса")
                                .onSubmit { home.finishCodeLogin(code) }
                            Button("Войти") { home.finishCodeLogin(code) }
                                .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                if let error = home.error {
                    Text(error).font(.caption).foregroundStyle(IslandColor.red)
                }
            } header: {
                SettingsHeader("Умный дом Яндекса", info: "1. На oauth.yandex.ru создай приложение «Для доступа к API или отладки».\n2. Доступы: «Умный дом Яндекса» — просмотр и управление (iot:view, iot:control).\n3. Скопируй ClientID сюда. Если Callback URL приложения — \(YandexSmartHome.codePageURI), нажми «Получить код», разреши доступ и вставь код со страницы. Если \(YandexSmartHome.redirectURI) — «Войти через Яндекс».\n\nКлюч хранится в Связке ключей. Лампы берутся из приложения «Дом с Алисой».")
            }
            SpeakerSettings(home: home)
        }
        .onAppear { clientID = home.yandex.clientID ?? "" }
    }
}

private struct SpeakerSettings: View {
    @ObservedObject var home: SmartHomeController
    @ObservedObject private var link = SpeakerLink.shared

    var body: some View {
        SettingsSection {
            SettingsPicker("Колонка", selection: Binding(get: { link.device?.addressString ?? "" },
                                                 set: { link.savedAddress = $0.isEmpty ? nil : $0 })) {
                if link.device == nil { Text("Не выбрана").tag("") }
                ForEach(link.paired, id: \.address) { d in Text(d.name).tag(d.address) }
            }
            SettingsPicker("Сценарий «включи блютуз»", selection: Binding(
                get: { SpeakerMatch.scenario(in: home.snapshot.scenarios, savedID: link.savedScenarioID)?.id ?? "" },
                set: { link.savedScenarioID = $0.isEmpty ? nil : $0 })) {
                Text("Не запускать").tag("")
                ForEach(home.snapshot.scenarios) { s in Text(s.name).tag(s.id) }
            }
            .disabled(!home.loggedIn)
        } header: {
            SettingsHeader("Звук на Станцию", info: "Кнопка с колонкой в плеере и в «Доме»: запускает сценарий (в нём действие «Выполнить команду на устройстве: включи блютуз»), подключает Mac к Станции и переключает на неё звук. Повторное нажатие возвращает звук.\n\nСтанцию нужно один раз сопрячь с Mac в Настройках → Bluetooth.")
        }
        .onAppear {
            link.reloadPaired()
            if home.snapshot.scenarios.isEmpty { home.refresh() }
        }
    }
}
