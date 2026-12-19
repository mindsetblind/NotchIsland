import NotchIslandCore
import SwiftUI

/// The settings' and the introduction's controls, in the island's look.

/// White when on, like the lamp switches in the island.
struct IslandSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule().fill(.white.opacity(isOn ? 0.92 : 0.16)).frame(width: 36, height: 20)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle().fill(isOn ? .black : .white).frame(width: 16, height: 16).padding(2)
            }
            .animation(.easeOut(duration: 0.18), value: isOn)
    }
}

struct IslandToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                IslandSwitch(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct SettingsButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(primary ? Color.black : configuration.role == .destructive ? IslandColor.red : .white)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: primary ? 32 : 26)
            .background(.white.opacity(primary ? 0.92 : 0.1), in: Capsule())
            .modifier(SoftHover(corner: 16, scale: 1.02))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

/// A settings page: a scrolling column of cards on black.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .font(.system(size: 13))
        .toggleStyle(IslandToggleStyle())
        .buttonStyle(SettingsButtonStyle())
        .textFieldStyle(.plain)
        .tint(.white)
    }
}

/// A card with a title above it. `SwiftUI.Section` can't take the island's card colour.
struct SettingsSection<Content: View, Header: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let header: Header

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header.padding(.leading, 16)
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .islandCard()
        }
    }
}

extension SettingsSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }) }
}

/// Title on the left, the choice on the right.
struct SettingsPicker<Value: Hashable, Options: View>: View {
    let title: String
    let selection: Binding<Value>
    let options: Options

    init(_ title: String, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.selection = selection
        self.options = options()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 0)
            Picker(title, selection: selection) { options }.labelsHidden().fixedSize()
        }
    }
}

/// Title on the left, a text field filling the rest.
struct SettingsField: View {
    let title: String
    @Binding var text: String
    var prompt = ""
    var secure = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title).accessibilityHidden(true)
            Group {
                if secure {
                    SecureField(title, text: $text, prompt: Text(prompt))
                } else {
                    TextField(title, text: $text, prompt: Text(prompt))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

/// Section title; the long explanation waits behind ⓘ.
struct SettingsHeader: View {
    let title: String
    var info: String?

    init(_ title: String, info: String? = nil) {
        self.title = title
        self.info = info
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if let info { InfoButton(text: info, about: title) }
        }
    }
}

struct InfoButton: View {
    let text: String
    let about: String
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Подробнее: \(about)")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Text(text).font(.system(size: 12)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading).padding(14)
        }
    }
}

/// "Подключено", "Вход выполнен".
struct DoneLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(IslandColor.green)
    }
}
