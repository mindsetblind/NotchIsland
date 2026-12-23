import AppKit
import CoreAudio
import NotchIslandCore
import SwiftUI

/// Who listens to the microphone, and one switch for all of them. Reads only the state of the audio
/// devices, never the sound, so it needs no permission. Core Audio reports the changes: no polling.
@MainActor
final class Microphone: ObservableObject {
    static let shared = Microphone()

    /// Apps listening right now ("" = one we can't name).
    @Published private(set) var listeners: [String] = []
    /// Switched off from the island.
    @Published private(set) var off = false

    enum Event { case off, on, heardAgain, cannot }
    var onEvent: ((Event) -> Void)?

    private var running = false
    private var watched: [Watch: AudioObjectPropertyListenerBlock] = [:]
    private var pending: DispatchWorkItem?
    /// Devices need a moment to report what we've just set.
    private var settledAt = Date.distantPast
    /// Silenced devices that were disconnected since: back with the sound on, they are silenced again.
    private var away: Set<String> = []
    private struct Watch: Hashable { let object: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope }

    /// Kept on disk: after a crash the microphone must not stay off for a reason nobody remembers.
    private var changed: [MicSwitch.Change] = [] {
        didSet { UserDefaults.standard.set(changed.isEmpty ? nil : try? JSONEncoder().encode(changed), forKey: "micChanged") }
    }

    var names: String? { MicSwitch.list(listeners.filter { !$0.isEmpty }) }

    func setEnabled(_ on: Bool) {
        guard on != running else { return }
        running = on
        if on {
            if let data = UserDefaults.standard.data(forKey: "micChanged"),
               let left = try? JSONDecoder().decode([MicSwitch.Change].self, from: data) {
                changed = left
                restore()
            }
            refresh()
        } else {
            restore()
            for (w, block) in watched { Self.unlisten(w.object, w.selector, w.scope, block) }
            watched = [:]
            listeners = []
        }
    }

    func toggle() {
        guard running else { return }
        let devices = Self.devices().map(\.1)
        if off || MicSwitch.isSilent(devices) {
            // Off because of somebody else's switch: ours turns it on all the same.
            if !off {
                changed = devices.filter { $0.isSilent && ($0.isDefault || $0.inUse) }
                    .map { MicSwitch.Change(uid: $0.uid, volume: $0.canMute && $0.muted ? nil : 0.7) }
            }
            restore()
            onEvent?(.on)
        } else {
            let plan = MicSwitch.silence(devices)
            guard MicSwitch.stubborn(devices).isEmpty, !plan.isEmpty else { onEvent?(.cannot); return }
            apply(plan)
            off = true
            onEvent?(.off)
        }
        scheduleRefresh(after: 1.6)
    }

    /// Quitting: leaves the microphone as it was.
    func restore() {
        let ids = Dictionary(Self.devices().map { ($0.1.uid, $0.0) }, uniquingKeysWith: { a, _ in a })
        // A device that is gone keeps its line: it is switched back on when it returns.
        changed = changed.filter { change in
            guard let id = ids[change.uid] else { return true }
            if let volume = change.volume { Self.set(id, kAudioDevicePropertyVolumeScalar, volume) }
            else { Self.set(id, kAudioDevicePropertyMute, UInt32(0)) }
            return false
        }
        off = false
        away = []
        settledAt = Date().addingTimeInterval(1.5)
    }

    private func apply(_ plan: [MicSwitch.Change]) {
        let ids = Dictionary(Self.devices().map { ($0.1.uid, $0.0) }, uniquingKeysWith: { a, _ in a })
        // Written down before it is done, so a crash in between can be undone.
        changed = changed.filter { old in !plan.contains { $0.uid == old.uid } } + plan
        for change in plan {
            away.remove(change.uid)
            guard let id = ids[change.uid] else { continue }
            if change.volume != nil { Self.set(id, kAudioDevicePropertyVolumeScalar, Float32(0)) }
            else { Self.set(id, kAudioDevicePropertyMute, UInt32(1)) }
        }
        settledAt = Date().addingTimeInterval(1.5)
    }

    // MARK: Watching

    private func scheduleRefresh(after delay: TimeInterval = 0.15) {
        // Changes come in bursts; a later look (after a switch) must not be cancelled by an earlier one.
        pending?.cancel()
        let delay = max(delay, off ? settledAt.timeIntervalSinceNow : 0)
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func refresh() {
        guard running else { return }
        let devices = Self.devices(), processes = Self.objects(kAudioHardwarePropertyProcessObjectList)
        watch(devices: devices.map(\.0), processes: processes)

        let now = processes.compactMap(Self.listener).sorted()
        if now != listeners { withAnimation(IslandModel.spring) { listeners = now } }

        if off {
            let present = Set(devices.map(\.1.uid)), silent = Set(devices.map(\.1).filter(\.isSilent).map(\.uid))
            away = away.union(changed.map(\.uid).filter { !present.contains($0) }).subtracting(silent)
            switch MicSwitch.check(devices.map(\.1), changed: changed.filter { !away.contains($0.uid) }) {
            case .nothing: break
            case .silence(let more):
                apply(more)
                scheduleRefresh(after: 1.6)
            case .heardAgain:
                withAnimation(IslandModel.spring) { restore() }
                onEvent?(.heardAgain)
            }
        } else if !changed.isEmpty {
            restore()   // a device that was away while the microphone was switched back on
        }
    }

    private func watch(devices: [AudioObjectID], processes: [AudioObjectID]) {
        let system = AudioObjectID(kAudioObjectSystemObject), global = kAudioObjectPropertyScopeGlobal, input = kAudioObjectPropertyScopeInput
        var wanted: Set<Watch> = [Watch(object: system, selector: kAudioHardwarePropertyDevices, scope: global),
                                  Watch(object: system, selector: kAudioHardwarePropertyDefaultInputDevice, scope: global),
                                  Watch(object: system, selector: kAudioHardwarePropertyProcessObjectList, scope: global)]
        for d in devices {
            wanted.insert(Watch(object: d, selector: kAudioDevicePropertyDeviceIsRunningSomewhere, scope: global))
            wanted.insert(Watch(object: d, selector: kAudioDevicePropertyMute, scope: input))
            wanted.insert(Watch(object: d, selector: kAudioDevicePropertyVolumeScalar, scope: input))
        }
        for p in processes { wanted.insert(Watch(object: p, selector: kAudioProcessPropertyIsRunningInput, scope: global)) }
        for (w, block) in watched where !wanted.contains(w) {
            Self.unlisten(w.object, w.selector, w.scope, block)
            watched[w] = nil
        }
        for w in wanted where watched[w] == nil {
            var address = AudioObjectPropertyAddress(mSelector: w.selector, mScope: w.scope, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectHasProperty(w.object, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.scheduleRefresh() } }
            if AudioObjectAddPropertyListenerBlock(w.object, &address, .main, block) == noErr { watched[w] = block }
        }
    }

    private static func unlisten(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                 _ block: @escaping AudioObjectPropertyListenerBlock) {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
    }

    // MARK: Core Audio

    private static func get<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: T,
                               _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value = start
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        get(object, selector, Unmanaged<CFString>?.none).flatMap { $0 }?.takeRetainedValue() as String?
    }

    private static func objects(_ selector: AudioObjectPropertySelector, of object: AudioObjectID = AudioObjectID(kAudioObjectSystemObject),
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectHasProperty(object, &address), AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func settable(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var can = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &address) && AudioObjectIsPropertySettable(object, &address, &can) == noErr && can.boolValue
    }

    @discardableResult
    private static func set<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var value = value
        let status = AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
        if status != noErr { debugLog("mic: can't set \(selector) on \(object): \(status)") }
        return status == noErr
    }

    private static func devices() -> [(AudioObjectID, MicDevice)] {
        let main = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0))
        var used = Set<AudioObjectID>()
        for p in objects(kAudioHardwarePropertyProcessObjectList) where listener(p) != nil {
            used.formUnion(objects(kAudioProcessPropertyDevices, of: p, kAudioObjectPropertyScopeInput))
        }
        return objects(kAudioHardwarePropertyDevices).compactMap { id -> (AudioObjectID, MicDevice)? in
            guard !objects(kAudioDevicePropertyStreams, of: id, kAudioObjectPropertyScopeInput).isEmpty,
                  let uid = text(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let transport = get(id, kAudioDevicePropertyTransportType, UInt32(0))
            let input = kAudioObjectPropertyScopeInput
            return (id, MicDevice(uid: uid, isDefault: id == main, inUse: used.contains(id),
                                  isVirtual: transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate
                                      || transport == kAudioDeviceTransportTypeAutoAggregate,
                                  canMute: settable(id, kAudioDevicePropertyMute), canSetVolume: settable(id, kAudioDevicePropertyVolumeScalar),
                                  muted: get(id, kAudioDevicePropertyMute, UInt32(0), input) == 1,
                                  volume: get(id, kAudioDevicePropertyVolumeScalar, Float32(1), input) ?? 1))
        }
    }

    /// The name of the app behind a Core Audio process that takes sound in; nil = it doesn't, or it's macOS or us.
    private static func listener(_ process: AudioObjectID) -> String? {
        guard get(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1,
              let pid = get(process, kAudioProcessPropertyPID, pid_t(0)), pid != getpid() else { return nil }
        let bundle = text(process, kAudioProcessPropertyBundleID) ?? ""
        guard !MicSwitch.isSystemListener(bundle) else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, let app = MicSwitch.outerApp(String(cString: buffer)) {
            let name = FileManager.default.displayName(atPath: app)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        if bundle.hasPrefix("com.apple.WebKit") { return "Safari" }
        if bundle == "com.apple.avconferenced" { return "FaceTime" }
        return ""
    }

    // MARK: Checks

    func fillForSnapshots(_ listeners: [String], off: Bool) {
        self.listeners = listeners
        self.off = off
    }

    /// `--mic-check`: what the switch sees; `--mic-check --switch` also turns it off and on again.
    static func checkIfRequested() {
        let args = CommandLine.arguments
        guard args.contains("--mic-check") else { return }
        func show(_ title: String) { print(title, devices().map { "\($0.1)" }.joined(separator: "\n  "), separator: "\n  ") }
        let names = objects(kAudioHardwarePropertyProcessObjectList).compactMap(listener)
        print("listening:", names)
        show("devices")
        if args.contains("--switch") {
            guard names.isEmpty else { print("somebody listens: not touching it"); exit(1) }
            let plan = MicSwitch.silence(devices().map(\.1))
            let ids = Dictionary(devices().map { ($0.1.uid, $0.0) }, uniquingKeysWith: { a, _ in a })
            for c in plan { _ = c.volume == nil ? set(ids[c.uid]!, kAudioDevicePropertyMute, UInt32(1)) : set(ids[c.uid]!, kAudioDevicePropertyVolumeScalar, Float32(0)) }
            usleep(200_000)
            show("off, silent = \(MicSwitch.isSilent(devices().map(\.1)))")
            for c in plan { _ = c.volume == nil ? set(ids[c.uid]!, kAudioDevicePropertyMute, UInt32(0)) : set(ids[c.uid]!, kAudioDevicePropertyVolumeScalar, c.volume!) }
            usleep(200_000)
            show("on again")
        }
        exit(0)
    }
}

/// The microphone beside the notch: somebody listens, or it is switched off. A click switches it.
struct MicEar: View {
    static let width: CGFloat = 28
    @ObservedObject var model: IslandModel
    @ObservedObject private var mic = Microphone.shared

    var body: some View {
        Image(systemName: mic.off ? "mic.slash.fill" : "mic.fill")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(mic.off ? Color(nsColor: .systemRed) : .white.opacity(model.overMic ? 1 : 0.8))
            .contentTransition(.symbolEffect(.replace))
            .scaleEffect(model.overMic ? 1.12 : 1)
            // Leaning towards the pet: the island's rounded edge is on the other side.
            .padding(.trailing, 8)
            .frame(width: Self.width, height: model.notchSize.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Микрофон")
            .accessibilityValue(mic.off ? "Выключен" : "Включён")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { mic.toggle() }
    }
}
