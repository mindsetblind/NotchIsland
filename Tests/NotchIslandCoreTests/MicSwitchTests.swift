import Testing
@testable import NotchIslandCore

struct MicSwitchTests {
    private let builtIn = MicDevice(uid: "mac", isDefault: true, canMute: true, canSetVolume: true, volume: 0.7)
    private let usb = MicDevice(uid: "usb", canSetVolume: true, volume: 0.4)
    private let phone = MicDevice(uid: "iphone")
    private let loopback = MicDevice(uid: "loop", isVirtual: true, canMute: true)

    @Test func silencesEveryRealMicrophoneAndRemembersTheVolume() {
        // Discord may use the USB one while the Mac's own is the default.
        #expect(MicSwitch.silence([builtIn, usb, phone, loopback]) == [.init(uid: "mac"), .init(uid: "usb", volume: 0.4)])
    }

    @Test func aVirtualMicrophoneOnlyWhenHeard() {
        var used = loopback
        used.inUse = true
        #expect(MicSwitch.silence([used]) == [.init(uid: "loop")])
    }

    @Test func leavesAloneWhatIsAlreadySilent() {
        var muted = builtIn
        muted.muted = true
        #expect(MicSwitch.silence([muted]).isEmpty)
        #expect(MicSwitch.isSilent([muted, usb]))
        #expect(!MicSwitch.isSilent([builtIn]))
        #expect(!MicSwitch.isSilent([]))
    }

    @Test func aMicrophoneInUseCountsNextToTheDefaultOne() {
        var muted = builtIn, used = usb
        muted.muted = true
        used.inUse = true
        #expect(!MicSwitch.isSilent([muted, used]))
    }

    @Test func headphonesConnectedLaterAreSilencedToo() {
        var muted = builtIn
        muted.muted = true
        muted.isDefault = false
        let airpods = MicDevice(uid: "airpods", isDefault: true, canMute: true)
        #expect(MicSwitch.check([muted, airpods], changed: [.init(uid: "mac")]) == .silence([.init(uid: "airpods")]))
        #expect(MicSwitch.check([muted], changed: [.init(uid: "mac")]) == .nothing)
    }

    @Test func noticesWhenItIsHeardAgain() {
        // An app raised the volume itself.
        #expect(MicSwitch.check([builtIn], changed: [.init(uid: "mac")]) == .heardAgain)
        // The iPhone became the microphone: it has no switch.
        var muted = builtIn, used = phone
        muted.muted = true
        used.inUse = true
        #expect(MicSwitch.check([muted, used], changed: [.init(uid: "mac")]) == .heardAgain)
        #expect(MicSwitch.stubborn([used]) == [used])
        #expect(MicSwitch.stubborn([phone]).isEmpty)
    }

    @Test func siriIsNotSomebodyListening() {
        #expect(MicSwitch.isSystemListener("com.apple.CoreSpeech"))
        #expect(!MicSwitch.isSystemListener("com.hnc.Discord.helper"))
        #expect(!MicSwitch.isSystemListener("com.apple.VoiceMemos"))
    }

    @Test func helpersAreNamedAfterTheirApp() {
        #expect(MicSwitch.outerApp("/Applications/Discord.app/Contents/Frameworks/Discord Helper.app/Contents/MacOS/Discord Helper") == "/Applications/Discord.app")
        #expect(MicSwitch.outerApp("/usr/libexec/avconferenced") == nil)
        #expect(MicSwitch.list([]) == nil)
        #expect(MicSwitch.list(["Discord", "Discord"]) == "Discord")
        #expect(MicSwitch.list(["Discord", "Zoom"]) == "Discord и Zoom")
        #expect(MicSwitch.list(["Discord", "Zoom", "Telegram"]) == "Discord, Zoom и ещё 1")
    }
}
