import AppKit
import NotchIslandCore
import SwiftUI

/// Regular titled window hosting the settings (the island itself can't take keyboard input).
/// Laid out like System Settings: a sidebar of sections with colored icons, the section on the right.
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(model: IslandModel) {
        if window == nil {
            let w = EditableWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "Настройки NotchIsland"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 820, height: 600))
            w.contentMinSize = NSSize(width: 700, height: 460)
            w.setFrameAutosaveName("NotchIslandSettings")
            if !w.setFrameUsingName("NotchIslandSettings") { w.center() }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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
    case general, peeks, pet, music, clipboard, tools, agents, developer, portal, home, usage, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:   "Основные"
        case .peeks:     "Уведомления"
        case .pet:       "Pet"
        case .music:     "Музыка"
        case .clipboard: "Буфер обмена"
        case .tools:     "Инструменты"
        case .agents:    "Агенты"
        case .developer: "Разработка"
        case .portal:    "Portal"
        case .home:      "Дом"
        case .usage:     "Статистика"
        case .about:     "О программе"
        }
    }

    var icon: String {
        switch self {
        case .general:   "gearshape.fill"
        case .peeks:     "bell.badge.fill"
        case .pet:       "pawprint.fill"
        case .music:     "music.note"
        case .clipboard: "doc.on.clipboard.fill"
        case .tools:     "wrench.and.screwdriver.fill"
        case .agents:    "eyes"
        case .developer: "hammer.fill"
        case .portal:    "sparkles"
        case .home:      "house.fill"
        case .usage:     "chart.bar.fill"
        case .about:     "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general:   .gray
        case .peeks:     .red
        case .pet:       .cyan
        case .music:     .pink
        case .clipboard: .blue
        case .tools:     .brown
        case .agents:    .purple
        case .developer: .indigo
        case .portal:    .teal
        case .home:      .yellow
        case .usage:     .green
        case .about:     .gray
        }
    }

    /// Sidebar groups, separated by a gap like in System Settings.
    static let groups: [[SettingsPane]] = [
        [.general, .peeks],
        [.pet, .music, .clipboard, .tools],
        [.agents, .developer, .portal, .home],
        [.usage, .about],
    ]
}

/// The rounded colored square with a white symbol, as in System Settings.
struct SettingsIcon: View {
    let pane: SettingsPane
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(pane.tint.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: pane.icon)
                .font(.system(size: size * 0.52, weight: .semibold))
                .foregroundStyle(.white))
            .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
    }
}

struct SettingsView: View {
    @ObservedObject var model: IslandModel
    @AppStorage("settingsPane") private var pane: SettingsPane = .general

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) {
                ForEach(Array(SettingsPane.groups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { p in
                            Label { Text(p.title) } icon: { SettingsIcon(pane: p) }
                                .tag(p)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(minWidth: 215)
            .navigationSplitViewColumnWidth(215)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    SettingsIcon(pane: pane, size: 28)
                    Text(pane.title).font(.title2.weight(.semibold))
                    Spacer()
                }
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 2)
                detail(pane)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .id(pane)
        }
        .frame(minWidth: 700, minHeight: 460)
    }

    @ViewBuilder private func detail(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general:   GeneralSettings()
        case .peeks:     PeekSettings(calendar: model.calendar)
        case .pet:       PetSettings()
        case .music:     MusicSettings(model: model)
        case .clipboard: ClipboardSettings(history: model.clipboard)
        case .tools:     ToolSettings(model: model)
        case .agents:    ClaudeSettings()
        case .developer: DeveloperSettings()
        case .portal:    PortalSettings(portal: PortalService.shared)
        case .home:      HomeSettings(home: SmartHomeController.shared)
        case .usage:     UsageSettings()
        case .about:     AboutSettings()
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        Form {
            Section {
                Toggle("Запускать при входе в систему", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in LoginItem.setEnabled(on) }
            }
            UpdateSettings()
            Section("Остров") {
                Picker("Раскрывать", selection: $settings.openMode) {
                    ForEach(AppSettings.OpenMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(settings.openMode == .click
                     ? "При наведении остров слегка приподнимается, раскрывается по клику."
                     : "Остров раскрывается сам, когда задерживаешь на нём курсор.")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("Экран", selection: $settings.islandScreen) {
                    ForEach(IslandScreenChoice.allCases, id: \.self) { Text(AppSettings.title($0)).tag($0) }
                }
                Text("На экране без выреза остров — небольшая «пилюля» высотой со строку меню по центру верхнего края.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Строка меню") {
                Toggle("Уступать место длинному меню приложений", isOn: $settings.freeMenuBar)
                    .onChange(of: settings.freeMenuBar) { _, _ in MenuBarWatcher.shared.check() }
                if settings.freeMenuBar {
                    if MenuBarWatcher.shared.hasAccess {
                        Text("Когда меню активного приложения доходит до острова (Xcode, Photoshop…), остров сужается слева, а если места нет совсем, уходит вправо от выреза.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Text("Без доступа работает по списку известных приложений. С «Универсальным доступом» NotchIsland сам видит, где кончается меню любого приложения (только позиции пунктов меню).")
                                .font(.callout).foregroundStyle(.secondary)
                            Button("Разрешить…") { MenuBarWatcher.shared.askForAccess() }
                        }
                    }
                }
            }
            Section("Клавиатура") {
                Toggle("⌥Space открывает и закрывает остров", isOn: $settings.hotKeyEnabled)
            }
        }
        .formStyle(.grouped)
    }
}

struct PeekSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject var calendar: CalendarMonitor

    var body: some View {
        Form {
            Section("Пока остров свёрнут") {
                Toggle("Обложка и эквалайзер, когда играет музыка", isOn: $settings.showCompactMusic)
            }
            Section("Музыка и видео") {
                Toggle("Играет что-то одно: Spotify ставит видео на паузу и наоборот", isOn: $settings.onePlayerAtATime)
            }
            Section("Короткие уведомления у выреза") {
                Toggle("Подключение зарядки", isOn: $settings.showChargingPeek)
                Toggle("Bluetooth-устройства (AirPods, клавиатуры…)", isOn: $settings.showBluetoothPeek)
                Toggle("Флешки и внешние диски", isOn: $settings.showDrivePeek)
                ForEach(AlertToggle.all, id: \.kind) { item in
                    Toggle(item.title, isOn: Binding(get: { settings.isActivityEnabled(item.kind) },
                                                     set: { settings.setActivity(item.kind, enabled: $0) }))
                }
            }
            Section {
                Toggle("Завершённые загрузки в папке «Загрузки»", isOn: $settings.downloadsWatchEnabled)
                Toggle("Ближайшие события календаря", isOn: $settings.calendarEnabled)
                if settings.calendarEnabled {
                    Picker("Напоминать за", selection: $settings.calendarLeadMinutes) {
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
                Text("С разрешением macOS")
            } footer: {
                Text("macOS спросит доступ к папке «Загрузки» или к календарю при включении. Данные читаются только на этом Mac. Индикаторы камеры, микрофона и записи экрана остров не дублирует: их надёжно показывает сама macOS в строке меню, а для записи экрана публичного API нет.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(Array(settings.liveActivityOrder.enumerated()), id: \.element) { index, kind in
                    HStack {
                        Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(Self.title(kind))
                        Spacer()
                        Button { settings.moveLiveActivity(kind, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless).disabled(index == 0)
                            .accessibilityLabel("Выше")
                        Button { settings.moveLiveActivity(kind, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless).disabled(index == settings.liveActivityOrder.count - 1)
                            .accessibilityLabel("Ниже")
                    }
                }
            } header: {
                Text("Что показывать, если идёт несколько дел сразу")
            } footer: {
                Text("Свёрнутый остров показывает верхнее из идущих сейчас. Короткие уведомления появляются поверх на несколько секунд, по очереди, и остров возвращается к нему.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Alert kinds with a plain on/off switch (the older ones above have their own settings keys).
struct AlertToggle {
    let kind: ActivityKind
    let title: String
    static let all = [
        AlertToggle(kind: .battery, title: "Низкий заряд аккумулятора"),
        AlertToggle(kind: .disk, title: "Мало места на диске (меньше 10 и 5 ГБ)"),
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
        Form {
            Section {
                Toggle("Вести историю буфера обмена", isOn: $settings.clipboardEnabled)
                Toggle("Пауза — временно ничего не записывать", isOn: $settings.clipboardPaused)
                    .disabled(!settings.clipboardEnabled)
                Toggle("⌃⌥V открывает поиск по истории", isOn: $settings.clipboardHotKey)
                    .disabled(!settings.clipboardEnabled)
            } footer: {
                Text("Сохраняются только текст и ссылки — не файлы и не картинки. Всё хранится только на этом Mac, никуда не отправляется.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Хранение") {
                Picker("Сколько записей", selection: $settings.clipboardMaxItems) {
                    ForEach([20, 50, 100, 200], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Как долго", selection: $settings.clipboardMaxAgeDays) {
                    Text("1 день").tag(1)
                    Text("7 дней").tag(7)
                    Text("30 дней").tag(30)
                    Text("Без срока").tag(0)
                }
                Toggle("Хранить между перезапусками", isOn: $settings.clipboardPersist)
                LabeledContent("Сейчас в истории", value: "\(history.store.items.count) (закреплено \(history.store.items.filter(\.pinned).count))")
                HStack {
                    Spacer()
                    Button("Очистить, кроме закреплённых") { history.store.clearUnpinned() }
                        .disabled(history.store.items.isEmpty)
                    Button("Удалить всю историю…", role: .destructive) { history.confirmClearAll() }
                        .disabled(history.store.items.isEmpty)
                }
            }
            Section {
                Toggle("Пропускать вероятные пароли и токены", isOn: $settings.clipboardSkipSecrets)
                if history.skippedSecrets > 0 {
                    LabeledContent("Пропущено с момента запуска", value: "\(history.skippedSecrets)")
                }
            } header: {
                Text("Безопасность")
            } footer: {
                Text("Всегда пропускается то, что менеджеры паролей помечают как скрытое (1Password, Bitwarden, KeePassXC и другие), и всё, что скопировано, пока они на переднем плане. Дополнительно эвристика узнаёт частые форматы ключей (GitHub, Slack, AWS, OpenAI…), JWT, «password=…», ссылки с паролем и случайные строки — но не любой секрет. Закреплённые записи не удаляются по сроку. Файл: ~/Library/Application Support/NotchIsland/clipboard-history.json, доступен только твоей учётной записи.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct MusicSettings: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var settings = AppSettings.shared
    @State private var clientID = ""

    var body: some View {
        Form {
            Section {
                TextField("Client ID", text: $clientID, prompt: Text("из developer.spotify.com"))
                    .onSubmit { model.setSpotifyClientID(clientID) }
                HStack {
                    if model.spotifyLoggedIn {
                        Label("Вход выполнен", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Spacer()
                        Button("Выйти") { model.spotifyLogout() }
                    } else {
                        Text(model.spotifyHasClientID ? "Не выполнен вход" : "Сначала укажи Client ID")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Войти в Spotify") {
                            model.setSpotifyClientID(clientID)
                            model.spotifyLogin()
                        }
                        .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            } header: {
                Text("Spotify")
            } footer: {
                Text("Нужен для списка треков плейлиста и кнопки «Нравится». Redirect URI в настройках приложения Spotify: \(SpotifyWeb.redirectURI)")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Цвет обложки вокруг выреза", isOn: $settings.coverGlow)
                if settings.coverGlow {
                    Picker("Яркость", selection: $settings.coverGlowBright) {
                        Text("Мягкая").tag(false)
                        Text("Яркая").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Беречь батарею: без зарядки цвет не движется", isOn: $settings.coverGlowSavesBattery)
                }
            } header: {
                Text("Свёрнутый остров")
            } footer: {
                Text("На паузе, на заблокированном экране и в режиме энергосбережения цвет всегда неподвижен.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Показывать строку песни", isOn: $settings.showLyrics)
            } header: {
                Text("Текст песни")
            } footer: {
                Text("Слова берутся с lrclib.net: туда уходят название, исполнитель, альбом и длительность трека. Есть не для всех песен.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Заглушка вместо обложки") {
                HStack(spacing: 14) {
                    Group {
                        if let picture = settings.placeholderPicture {
                            Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                                .overlay(Image(systemName: "music.note").foregroundStyle(.white))
                        }
                    }
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Button("Выбрать картинку…") { settings.choosePlaceholder() }
                        if settings.hasCustomPlaceholder {
                            Button("Сбросить") { settings.resetPlaceholder() }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { clientID = model.spotify.clientID ?? "" }
    }
}

private struct ClaudeSettings: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            ForEach(CodingAgent.allCases) { AgentHookSection(agent: $0) }
            Section {
                Toggle("Спрашивать разрешения в острове", isOn: $settings.claudePermissionsInIsland)
            } footer: {
                Text("Если выключить разрешения, агент будет спрашивать их у себя, а остров — только показывать статус.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Предупреждать, когда занято 90% лимита", isOn: $settings.agentLimitAlert)
                Toggle("Звуки агентов", isOn: $settings.claudeSounds)
                SoundPicker(title: "Сессия закончила работу", selection: $settings.agentDoneSound)
                    .disabled(!settings.claudeSounds)
                SoundPicker(title: "Агент просит разрешение", selection: $settings.agentAskSound)
                    .disabled(!settings.claudeSounds)
                SoundVolumeSlider(volume: $settings.agentSoundVolume, preview: settings.agentDoneSound)
                    .disabled(!settings.claudeSounds)
            } header: {
                Text("Звуки")
            } footer: {
                Text("«Перезвон», «Колокольчик», «Капля» и «Аккорд» — собственные звуки NotchIsland. Звук играет при выборе, кнопка ▶︎ повторяет его. Громкость — доля от общей громкости Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Picks a NotificationSound and plays it on change; ▶︎ plays it again.
struct SoundPicker: View {
    let title: String
    @Binding var selection: String

    var body: some View {
        HStack {
            Picker(title, selection: $selection) {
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
                .buttonStyle(.borderless)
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
        LabeledContent("Громкость") {
            HStack(spacing: 8) {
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
}

private struct AgentHookSection: View {
    let agent: CodingAgent
    @State private var installed = false

    var body: some View {
        Section {
            HStack {
                if installed {
                    Label("Подключено", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Spacer()
                    Button("Отключить…") { AgentHooks.uninstall(agent); installed = AgentHooks.isInstalled(agent) }
                } else {
                    Text("Не подключено").foregroundStyle(.secondary)
                    Spacer()
                    Button("Подключить…") { AgentHooks.install(agent); installed = AgentHooks.isInstalled(agent) }
                }
            }
        } header: {
            Text(agent.name)
        } footer: {
            Text("Добавляет хуки в \(AgentHooks.settingsURL(agent).path) (с резервной копией). Остров показывает сессии и их действия, «готово» и «ждёт ответа». Если остров не запущен, \(agent.name) работает как обычно.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { installed = AgentHooks.isInstalled(agent) }
    }
}

private struct DeveloperSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var copied = false

    private var linkCommand: String { "ln -sf '\(DeveloperMonitor.cliPath)' /usr/local/bin/notchisland-cli" }

    var body: some View {
        Form {
            Section {
                Toggle("Developer Mode — показывать сборки, тесты и скрипты", isOn: $settings.developerModeEnabled)
                Toggle("Звук при ошибке", isOn: $settings.developerSounds)
                    .disabled(!settings.developerModeEnabled)
                Picker("Предупредить, если задача идёт дольше", selection: $settings.developerLongTaskMinutes) {
                    Text("5 мин").tag(5)
                    Text("10 мин").tag(10)
                    Text("30 мин").tag(30)
                    Text("Не предупреждать").tag(0)
                }
                .disabled(!settings.developerModeEnabled)
            } footer: {
                Text("Пока идёт задача, свёрнутый остров показывает её с таймером; по завершении — «готово» или ошибку. Серверы показываются только при запуске и остановке.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Команда") {
                    Text(DeveloperMonitor.cliPath).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                }
                HStack {
                    Text("Чтобы вызывать как `notchisland-cli`, создай ссылку в Терминале:").font(.callout)
                    Spacer()
                    Button(copied ? "Скопировано" : "Скопировать команду") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(linkCommand, forType: .string)
                        copied = true
                    }
                }
                Text("notchisland-cli run --category build -- swift build\nnotchisland-cli start deploy --title \"Деплой\" && … && notchisland-cli finish deploy --exit-code $?")
                    .font(.caption.monospaced()).textSelection(.enabled)
            } header: {
                Text("Как сообщать о задачах")
            } footer: {
                Text("События идут через локальный Unix-сокет, доступный только твоей учётной записи; сетевого сервера нет. Остров только показывает события и никогда ничего не выполняет по ним. Если остров не запущен, команда тихо ничего не делает. Формат событий для своих скриптов — docs/developer-mode.md в репозитории.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ToolSettings: View {
    @ObservedObject var model: IslandModel
    @ObservedObject private var settings = AppSettings.shared
    @State private var mediaKeysBlocked = CleaningMode.shared.blocksMediaKeys

    var body: some View {
        Form {
            Section("Чистка") {
                Picker("Длительность по клику", selection: $settings.cleaningDuration) {
                    ForEach(CleaningMode.durations, id: \.self) { d in
                        Text(d < 60 ? "\(Int(d)) с" : "\(Int(d / 60)) мин").tag(d)
                    }
                }
                HStack {
                    if mediaKeysBlocked {
                        Label("Клавиши яркости и громкости тоже блокируются", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Text("Клавиши яркости и громкости продолжают работать")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Разрешить блокировку…") { CleaningMode.requestMediaKeyBlocking() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        // Re-check after the user comes back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            mediaKeysBlocked = CleaningMode.shared.blocksMediaKeys
        }
    }
}

private struct AboutSettings: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            Text("NotchIsland").font(.title2.weight(.semibold))
            Text("Версия \(version)").foregroundStyle(.secondary)
            Link("github.com/mindsetblind/NotchIsland", destination: URL(string: "https://github.com/mindsetblind/NotchIsland")!)
            Button("Открыть папку с логом") {
                let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")
                let log = logs.appendingPathComponent("NotchIsland.log")
                if FileManager.default.fileExists(atPath: log.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([log])
                } else {
                    NSWorkspace.shared.open(logs)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                .strokeBorder(selection == skin.id ? Color.accentColor : .clear, lineWidth: 2))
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

/// Everything about the cat: its look, its behaviour, and the assistant.
private struct PetSettings: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("Пет") {
                Picker("Вид", selection: $settings.petStyle) {
                    ForEach(PetStyle.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                if settings.petStyle == PetStyle.cat.rawValue {
                    CatSkinPicker(selection: $settings.catSkin)
                }
                if settings.petStyle != PetStyle.eyes.rawValue {
                    Toggle(settings.petStyle == PetStyle.cat.rawValue ? "Аксессуары по ситуации" : "Сезонные эффекты и скан при сборках",
                           isOn: $settings.petAccessories)
                        .help(settings.petStyle == PetStyle.cat.rawValue
                              ? "Очки во время сборок и работы Claude, колпак во сне, шапки по сезону"
                              : "Сканирующая волна во время сборок и работы Claude; снег зимой, искры на Хэллоуин и Новый год")
                }
                Toggle("Всегда виден справа от выреза", isOn: $settings.petAlwaysVisible)
                Toggle("Засыпает ночью (с 1 до 6)", isOn: $settings.petSleepsAtNight)
                    .disabled(!settings.petAlwaysVisible)
                Toggle("Виджет на рабочем столе", isOn: $settings.deskWidget)
                    .help("Карточка с петом, временем и тем, чем он занят. Перетаскивается мышью; правый клик — меню")
                Text("Следит за курсором, танцует под музыку, «думает», пока работает Claude Code, зовёт, когда он ждёт ответа, и засыпает, если долго не трогать Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Помощник") {
                Toggle("Вызывать по ⌥⇧Space", isOn: $settings.petHotKeyEnabled)
                Toggle("Голос: удерживай ⌥⇧Space и говори", isOn: $settings.petVoice)
                Toggle("Сам предлагает помощь", isOn: $settings.petSuggestions)
                if settings.petSuggestions {
                    Text("Изредка (не чаще раза в 3 часа) смотрит на Загрузки и Рабочий стол и предлагает в острове разобрать завалы. Ничего не делает без твоего подтверждения.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                PetBrainSettings()
                Text("Pet вылезает из выреза и помогает с файлами: найти, разложить по папкам, переименовать, сжать, убрать в Корзину. А ещё включает музыку в Spotify по просьбе — «включи Radiohead», «что-нибудь для работы»; через @ можно указать плейлист или альбом из медиатеки (нужен вход в Spotify во вкладке «Музыка»). Думает через выбранную модель, сам ничего не меняет — сначала показывает план, а сделанное можно отменить. Работает только в домашней папке, кроме ~/Library и скрытых файлов.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct HomeSettings: View {
    @ObservedObject var home: SmartHomeController
    @State private var clientID = ""
    @State private var code = ""

    var body: some View {
        Form {
            Section {
                TextField("ClientID", text: $clientID, prompt: Text("из oauth.yandex.ru"))
                    .onSubmit { home.setClientID(clientID) }
                HStack {
                    if home.loggedIn {
                        Label("Вход выполнен", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Spacer()
                        Button("Выйти") { home.logout() }
                    } else {
                        Text(home.hasClientID ? "Не выполнен вход" : "Сначала укажи ClientID")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Получить код") {
                            home.setClientID(clientID)
                            home.startCodeLogin()
                        }
                        .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help("Для приложения, у которого Callback URL — страница Яндекса для отладки")
                        Button("Войти через Яндекс") {
                            home.setClientID(clientID)
                            home.login()
                        }
                        .disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                        .help("Для приложения с Callback URL \(YandexSmartHome.redirectURI)")
                    }
                }
                if home.awaitingCode && !home.loggedIn {
                    HStack {
                        TextField("Код", text: $code, prompt: Text("код со страницы Яндекса"))
                            .onSubmit { home.finishCodeLogin(code) }
                        Button("Войти") { home.finishCodeLogin(code) }
                            .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let error = home.error {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text("Умный дом Яндекса")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. На oauth.yandex.ru создай приложение «Для доступа к API или отладки».")
                    Text("2. Доступы: «Умный дом Яндекса» — просмотр и управление (iot:view, iot:control).")
                    Text("3. Скопируй ClientID сюда. Если Callback URL приложения — \(YandexSmartHome.codePageURI), нажми «Получить код», разреши доступ и вставь код со страницы. Если \(YandexSmartHome.redirectURI) — «Войти через Яндекс».")
                    Text("Ключ хранится в Связке ключей.")
                    Text("Лампы и комнаты берутся из приложения «Дом с Алисой»; план открывается плиткой «Дом» во вкладке «Инструменты».")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            SpeakerSettings(home: home)
        }
        .formStyle(.grouped)
        .onAppear { clientID = home.yandex.clientID ?? "" }
    }
}

private struct SpeakerSettings: View {
    @ObservedObject var home: SmartHomeController
    @ObservedObject private var link = SpeakerLink.shared

    var body: some View {
        Section {
            Picker("Колонка", selection: Binding(get: { link.device?.addressString ?? "" },
                                                 set: { link.savedAddress = $0.isEmpty ? nil : $0 })) {
                if link.device == nil { Text("Не выбрана").tag("") }
                ForEach(link.paired, id: \.address) { d in Text(d.name).tag(d.address) }
            }
            Picker("Сценарий «включи блютуз»", selection: Binding(
                get: { SpeakerMatch.scenario(in: home.snapshot.scenarios, savedID: link.savedScenarioID)?.id ?? "" },
                set: { link.savedScenarioID = $0.isEmpty ? nil : $0 })) {
                Text("Не запускать").tag("")
                ForEach(home.snapshot.scenarios) { s in Text(s.name).tag(s.id) }
            }
            .disabled(!home.loggedIn)
        } header: {
            Text("Звук на Станцию")
        } footer: {
            Text("Кнопка с колонкой во вкладке «Музыка» и в «Доме»: запускает сценарий (в нём действие «Выполнить команду на устройстве: включи блютуз»), подключает Mac к Станции и переключает на неё звук. Повторное нажатие возвращает звук. Станцию нужно один раз сопрячь с Mac в Настройках → Bluetooth.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            link.reloadPaired()
            if home.snapshot.scenarios.isEmpty { home.refresh() }
        }
    }
}
