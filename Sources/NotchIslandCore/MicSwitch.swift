import Foundation

/// An input device as the microphone switch sees it.
public struct MicDevice: Equatable, Sendable {
    public var uid: String
    public var isDefault = false
    /// An app is taking sound from it right now.
    public var inUse = false
    /// Made by software (loopbacks, noise removers): their sound comes from a real microphone.
    public var isVirtual = false
    public var canMute = false
    public var canSetVolume = false
    public var muted = false
    public var volume: Float = 1

    public init(uid: String, isDefault: Bool = false, inUse: Bool = false, isVirtual: Bool = false,
                canMute: Bool = false, canSetVolume: Bool = false, muted: Bool = false, volume: Float = 1) {
        self.uid = uid
        self.isDefault = isDefault
        self.inUse = inUse
        self.isVirtual = isVirtual
        self.canMute = canMute
        self.canSetVolume = canSetVolume
        self.muted = muted
        self.volume = volume
    }

    public var isSilent: Bool { (canMute && muted) || (canSetVolume && volume <= 0.001) }
    public var canBeSilenced: Bool { canMute || canSetVolume }
    /// Somebody hears it, or would the moment they start listening.
    var matters: Bool { isDefault || inUse }
}

/// What to do so that no app hears the user, and how to undo exactly that.
public enum MicSwitch {
    /// What was changed on a device. `volume` nil = its mute was switched on.
    public struct Change: Codable, Equatable, Sendable {
        public var uid: String
        public var volume: Float?

        public init(uid: String, volume: Float? = nil) {
            self.uid = uid
            self.volume = volume
        }
    }

    /// Nobody can hear the user.
    public static func isSilent(_ devices: [MicDevice]) -> Bool {
        let heard = devices.filter(\.matters)
        return !heard.isEmpty && heard.allSatisfy(\.isSilent)
    }

    /// Every real microphone, not only the default one: apps may have picked their own. Virtual ones only if they are heard.
    public static func silence(_ devices: [MicDevice]) -> [Change] {
        devices.filter { !$0.isSilent && $0.canBeSilenced && ($0.matters || !$0.isVirtual) }
            .map { Change(uid: $0.uid, volume: $0.canMute ? nil : $0.volume) }
    }

    /// Microphones in the way: no mute and no volume.
    public static func stubborn(_ devices: [MicDevice]) -> [MicDevice] {
        devices.filter { $0.matters && !$0.isSilent && !$0.canBeSilenced }
    }

    public enum Step: Equatable, Sendable {
        case nothing
        /// A microphone turned up since (headphones were connected): silence it too.
        case silence([Change])
        /// Somebody else switched a silenced microphone back on, or a new one can't be silenced: say so, don't pretend.
        case heardAgain
    }

    /// While the microphone is meant to be off: what the devices look like now.
    public static func check(_ devices: [MicDevice], changed: [Change]) -> Step {
        let ours = Set(changed.map(\.uid))
        if devices.contains(where: { ours.contains($0.uid) && $0.matters && !$0.isSilent }) { return .heardAgain }
        if !stubborn(devices).isEmpty { return .heardAgain }
        let more = silence(devices).filter { !ours.contains($0.uid) }
        return more.isEmpty ? .nothing : .silence(more)
    }

    // MARK: Who listens

    /// macOS itself keeps the microphone open for "Hey Siri": that is not an app hearing the user.
    public static func isSystemListener(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return ["com.apple.corespeech", "com.apple.siri", "com.apple.assistant", "com.apple.voicetrigger", "com.apple.controlcenter"]
            .contains { id.hasPrefix($0) }
    }

    /// The app a helper process belongs to: ".../Discord.app/Contents/Frameworks/Discord Helper.app/..." → ".../Discord.app".
    public static func outerApp(_ path: String) -> String? {
        let parts = path.components(separatedBy: "/")
        guard let i = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return parts[...i].joined(separator: "/")
    }

    /// "Discord", "Discord и Zoom", "Discord, Zoom и ещё 1"
    public static func list(_ names: [String]) -> String? {
        var seen = Set<String>()
        let names = names.filter { seen.insert($0).inserted }
        switch names.count {
        case 0: return nil
        case 1: return names[0]
        case 2: return "\(names[0]) и \(names[1])"
        default: return "\(names[0]), \(names[1]) и ещё \(names.count - 2)"
        }
    }
}
