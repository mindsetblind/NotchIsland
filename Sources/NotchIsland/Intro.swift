import AppKit
import NotchIslandCore
import SwiftUI

/// The short introduction on the first launch; later it opens from Settings → О программе.
@MainActor
final class IntroWindow: NSObject, NSWindowDelegate {
    static let shared = IntroWindow()
    private static let seenKey = "introSeen"
    private var window: NSWindow?

    /// Call before anything saves a setting.
    static func markFirstRun() {
        let d = UserDefaults.standard
        let saved = Bundle.main.bundleIdentifier.flatMap { d.persistentDomain(forName: $0) } ?? [:]
        d.set(!FirstRun.shouldGreet(seen: d.object(forKey: seenKey) as? Bool, hasSettings: !saved.isEmpty), forKey: seenKey)
    }

    func showIfFirstRun(model: IslandModel) {
        if !UserDefaults.standard.bool(forKey: Self.seenKey) { show(model: model) }
    }

    func show(model: IslandModel) {
        window?.close()
        let w = EditableWindow(contentViewController: NSHostingController(rootView: IntroView(model: model) { [weak self] in
            self?.window?.close()
        }))
        w.title = "Знакомство с NotchIsland"
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.useIslandLook()
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setContentSize(IntroView.size)
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        window = nil
    }
}

struct IntroView: View {
    static let size = NSSize(width: 520, height: 530)

    let model: IslandModel
    var page = 0
    let close: () -> Void
    @State private var current: Int?

    private var index: Int { current ?? page }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch index {
                case 0: IntroPage(mood: .happy, title: "Привет, я pet", text: "Живу у выреза. Вот как со мной обращаться") { Basics() }
                case 1: IntroPage(mood: .thinking, title: "Claude и Codex", text: "Покажу, чем они заняты и сколько осталось лимита") { Agents() }
                default: IntroPage(mood: .attention, title: "Разрешения", text: "macOS спросит их сама, когда понадобятся. Всё можно отклонить") { Permissions() }
                }
            }
            .frame(maxHeight: .infinity)
            .id(index)
            .transition(.opacity)
            HStack {
                Button("Назад") { go(-1) }
                    .buttonStyle(SettingsButtonStyle()).opacity(index > 0 ? 1 : 0).disabled(index == 0)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in Circle().fill(.white.opacity(i == index ? 0.9 : 0.25)).frame(width: 6, height: 6) }
                }
                .accessibilityElement()
                .accessibilityLabel("Шаг \(index + 1) из 3")
                Spacer()
                Button(index < 2 ? "Дальше" : "Готово") { if index < 2 { go(1) } else { close() } }
                    .buttonStyle(SettingsButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(24)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .background(.black)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .toggleStyle(IslandToggleStyle())
    }

    private func go(_ step: Int) { withAnimation(.easeOut(duration: 0.2)) { current = min(max(index + step, 0), 2) } }
}

private struct IntroPage<Content: View>: View {
    let mood: PetMood
    let title: String
    let text: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            EyesView(mood: mood).frame(width: 90, height: 56).padding(.top, 44)
            Text(title).font(.system(size: 22, weight: .semibold)).padding(.top, 12)
            Text(text).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).padding(.top, 4)
            VStack(spacing: 0) { content }
                .padding(.horizontal, 16).padding(.vertical, 6)
                .islandCard()
                .padding(.top, 20)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
    }
}

/// Icon, title, a line of explanation and maybe a button.
private struct IntroRow<Trailing: View>: View {
    let icon: String
    let title: String
    let text: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.8)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 8)
        .buttonStyle(SettingsButtonStyle())
    }
}

private struct Basics: View {
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        IntroRow(icon: "cursorarrow.click", title: "Нажми на вырез или ⌥Space", text: "Откроется остров: музыка, полка, буфер, агенты, инструменты") {}
        IntroRow(icon: "eyes", title: "⌥⇧Space — позвать pet", text: "Найдёт и разложит файлы, включит музыку. Чем ему думать, выбери в Настройках → Pet") {}
        IntroRow(icon: "tray.and.arrow.down", title: "Тащи файл к вырезу", text: "Подержу на полке или отправлю по AirDrop") {}
        IntroRow(icon: "gearshape", title: "Правый клик по острову", text: "Там настройки и выход") {}
        Toggle("Запускать при входе в систему", isOn: $launchAtLogin)
            .onChange(of: launchAtLogin) { _, on in LoginItem.setEnabled(on) }
            .padding(.vertical, 10)
    }
}

private struct Agents: View {
    @ObservedObject private var store = AgentHistoryStore.shared
    @State private var copied = false
    private static let command = "claude auth login"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Статус у выреза").fontWeight(.semibold)
            ForEach(CodingAgent.allCases) { AgentHookRow(agent: $0) }
            Divider()
            Text("Лимиты").fontWeight(.semibold)
            limit(.claude)
            if store.limits[.claude] == nil {
                if AgentHistoryStore.hasClaude {
                    Text("Один раз войди в Claude через Терминал: вставь команду и нажми Enter.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(Self.command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        Spacer()
                        Button(copied ? "Скопировано" : "Скопировать") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.command, forType: .string)
                            copied = true
                        }
                        Button(store.isAskingClaude ? "Проверяю…" : "Проверить") { store.retry() }.disabled(store.isAskingClaude)
                    }
                } else {
                    HStack {
                        Text("Нужен Claude Code для Терминала").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        Button("Как установить") { NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs")!) }
                    }
                }
            }
            limit(.codex)
        }
        .padding(.vertical, 10)
        .buttonStyle(SettingsButtonStyle())
        .onAppear { store.refresh() }
    }

    private func limit(_ agent: CodingAgent) -> some View {
        HStack(spacing: 10) {
            AgentIcon(agent: agent, size: 18)
            Text(agent == .claude ? "Claude" : "Codex")
            Spacer()
            if let limit = store.limits[agent] {
                DoneLabel("Вижу: занято \(limit.usedPercent)%")
            } else {
                Text(agent == .claude ? "Пока не вижу" : "Возьму из приложения ChatGPT").foregroundStyle(.white.opacity(0.6))
            }
        }
    }
}

private struct Permissions: View {
    @State private var hasAccess = MenuBarWatcher.shared.hasAccess

    var body: some View {
        IntroRow(icon: "music.note", title: "Spotify и Музыка", text: "Показать трек, поставить на паузу, перемотать") {}
        IntroRow(icon: "airpodspro", title: "Bluetooth", text: "Заметить, что подключились AirPods") {}
        IntroRow(icon: "mic", title: "Микрофон и распознавание речи", text: "Только пока держишь ⌥⇧Space и говоришь с pet") {}
        IntroRow(icon: "menubar.rectangle", title: "Универсальный доступ", text: "Видеть, где кончается меню приложения, и не закрывать его. Можно пропустить") {
            if hasAccess { DoneLabel("Есть") } else { Button("Разрешить…") { MenuBarWatcher.shared.askForAccess() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasAccess = MenuBarWatcher.shared.hasAccess
        }
    }
}
