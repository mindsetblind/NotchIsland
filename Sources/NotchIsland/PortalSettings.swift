import AppKit
import SwiftUI

/// Settings → Portal: receiving files from an iPhone.
struct PortalSettings: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject var portal: PortalService
    @State private var showToken = false

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Принимать файлы с iPhone", isOn: $settings.portalEnabled)
                HStack {
                    SettingsPicker("Эффект у края экрана", selection: $settings.portalEffect) {
                        ForEach(PortalEffect.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    Button("Показать") { PortalEffectController.shared.preview() }
                }
                HStack {
                    Text("Сохранять в")
                    Spacer()
                    Text(PortalService.folder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Выбрать…") { chooseFolder() }
                    if !settings.portalFolder.isEmpty {
                        Button("Сбросить") { settings.portalFolder = "" }
                    }
                }
            } header: {
                SettingsHeader("Файлы с iPhone", info: "Смахни фото вправо в приложении PortalCompanion на iPhone — оно прилетит на этот Mac, а у правого края экрана сыграет эффект. Mac виден для iPhone как «\(portal.macName)». При первом включении macOS спросит доступ к локальной сети.")
            }
            SettingsSection {
                if portal.connected.isEmpty && portal.trusted.isEmpty {
                    Text(settings.portalEnabled ? "Пока никого. Открой PortalCompanion на iPhone рядом." : "Portal выключен")
                        .foregroundStyle(.secondary)
                }
                ForEach(portal.trusted) { device in
                    let online = portal.connected.contains(device.id)
                    HStack {
                        Circle().fill(online ? IslandColor.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)
                        Text(device.name)
                        Text(online ? "подключено" : "сопряжено")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Забыть") { portal.forget(device.id) }
                    }
                }
                if let error = portal.lastError {
                    Text("Последняя ошибка: \(error)").font(.caption).foregroundStyle(IslandColor.red)
                }
            } header: {
                SettingsHeader("Устройства", info: "Новый iPhone сначала сопрягается: на обоих экранах появится один и тот же код, его нужно сверить. Потом каждое подключение проверяется ключом, имя телефона ничего не решает. «Забыть» отзывает ключ сразу.")
            }
            SettingsSection {
                Toggle("Принимать из «Быстрых команд» (HTTP)", isOn: $settings.portalHTTPEnabled)
                if settings.portalHTTPEnabled {
                    HStack {
                        Text("Порт")
                        Spacer()
                        TextField("", value: $settings.portalHTTPPort, format: .number.grouping(.never))
                            .frame(width: 80).multilineTextAlignment(.trailing)
                    }
                    if !portal.httpStatus.isEmpty {
                        Text(portal.httpStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(portal.uploadURLs, id: \.self) { url in
                        HStack {
                            Text(url).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button { copy(url) } label: { Image(systemName: "doc.on.doc") }
                                .help("Скопировать")
                        }
                    }
                    HStack {
                        Text("Токен")
                        Spacer()
                        Text(showToken ? AppSettings.portalToken : String(repeating: "•", count: 16))
                            .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        Button { showToken.toggle() } label: { Image(systemName: showToken ? "eye.slash" : "eye") }
                            
                        Button { copy(AppSettings.portalToken) } label: { Image(systemName: "doc.on.doc") }
                            .help("Скопировать токен")
                        Button("Новый") { settings.regeneratePortalToken() }
                            .help("Старые команды перестанут работать, пока не вставишь новый токен")
                    }
                }
            } header: {
                SettingsHeader("Без приложения: «Быстрые команды»", info: "Команда «Отправить в NotchIsland» в меню «Поделиться» на iPhone делает POST на адрес выше с заголовком Authorization: Bearer <токен>. Пошаговая инструкция — docs/portal.md. iPhone и Mac должны быть в одной сети Wi-Fi.")
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Выбрать"
        panel.message = "Куда сохранять файлы, прилетевшие с iPhone"
        panel.directoryURL = PortalService.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.portalFolder = url.path
    }
}
