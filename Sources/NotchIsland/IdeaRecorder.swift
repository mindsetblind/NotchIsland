import AVFoundation
import CoreAudio
import NotchIslandCore
import SwiftUI

/// Hum a tune into the island: the take and its notes land on the shelf.
@MainActor
final class IdeaRecorder: ObservableObject {
    static let shared = IdeaRecorder()

    enum Phase: Equatable { case idle, asking, recording, working }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var problem: String?
    @Published private(set) var noAccess = false

    /// The new files, sound first.
    var onTake: (([URL]) -> Void)?
    /// Pauses the music and lets it go on afterwards.
    var onStart: (() -> Void)?
    var onStop: (() -> Void)?

    /// Host time of the first beat after the count-in, or of the start without a metronome.
    private(set) var origin: TimeInterval = 0
    private(set) var tempo = 140.0
    private(set) var counted = false
    private(set) var key: AudioAnalysis.Key?
    private var take: Take?

    /// The island stays open meanwhile.
    var isBusy: Bool { phase != .idle }
    nonisolated static let longest = 180.0
    nonisolated static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/NotchIsland", isDirectory: true)

    /// Seconds since the first beat; negative during the count-in.
    var time: Double { CACurrentMediaTime() - origin }
    var level: Float { take?.level ?? 0 }

    func start() {
        guard phase == .idle else { return }
        problem = nil
        noAccess = false
        phase = .asking
        Task {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                phase = .idle
                noAccess = true
                return
            }
            guard phase == .asking else { return }
            onStart?()
            let settings = AppSettings.shared
            tempo = Double(settings.ideaTempo)
            counted = settings.ideaMetronome
            key = settings.ideaKey
            let new = Take()
            do {
                origin = try await new.start(tempo: counted ? tempo : nil)
            } catch {
                debugLog("idea: can't record: \(error)")
                phase = .idle
                problem = "Микрофон не отвечает"
                onStop?()
                return
            }
            // Closed while the microphone was waking up.
            guard phase == .asking else { new.stop(); onStop?(); return }
            new.onBreak = { Task { @MainActor in self.finish() } }
            take = new
            phase = .recording
            Task {
                try? await Task.sleep(for: .seconds(Self.longest + 10))
                if take === new { finish() }
            }
        }
    }

    func cancel() {
        guard phase == .asking || phase == .recording else { return }
        // While asking, `start` sees the change and cleans up itself.
        let wasRecording = phase == .recording
        take?.stop()
        take = nil
        phase = .idle
        if wasRecording { onStop?() }
    }

    func finish() {
        guard phase == .recording, let take else { return cancel() }
        phase = .working
        self.take = nil
        let tempo = tempo, counted = counted, key = key
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[URL], Error> in
                let (samples, rate) = take.stop()
                return Result { try Self.save(samples, rate: rate, tempo: tempo, counted: counted, key: key) }
            }.value
            phase = .idle
            onStop?()
            switch result {
            case .success(let files):
                if files.count == 1 { problem = "Нот не услышал, звук на полке" }
                onTake?(files)
            case .failure(let error):
                debugLog("idea: \(error)")
                problem = (error as? Failure)?.text ?? "Не получилось сохранить"
            }
        }
    }

    func fillForSnapshots(_ phase: Phase, counted: Bool = true, at time: Double = 0) {
        self.phase = phase
        self.counted = counted
        origin = CACurrentMediaTime() - time
    }

    enum Failure: Error {
        case empty, noMicrophone, silent
        var text: String {
            switch self {
            case .empty: "Слишком коротко"
            case .noMicrophone: "Микрофон не найден"
            case .silent: "Тишина: проверь микрофон"
            }
        }
    }

    nonisolated static func save(_ samples: [Float], rate: Double, tempo: Double, counted: Bool, key: AudioAnalysis.Key? = nil, in folder: URL = folder) throws -> [URL] {
        guard Double(samples.count) > rate * 0.4 else { throw Failure.empty }
        let peak = samples.reduce(0) { max($0, abs($1)) }
        guard peak > 0.0005 else { throw Failure.silent }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var n = 1
        let taken = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        while taken.contains(where: { $0.hasPrefix("Идея \(n) ") || $0.hasPrefix("Идея \(n).") }) { n += 1 }
        let name = "Идея \(n)" + (counted ? " \(Int(tempo)) BPM" : "") + (key.map { " " + $0.name } ?? "")
        let sound = folder.appendingPathComponent(name + ".wav")
        // Laptop microphones are quiet.
        let gain = min(12, 0.89 / peak)
        try write(samples.map { $0 * gain }, rate: rate, to: sound)
        guard let midi = notes(samples, rate: rate, tempo: tempo, onGrid: counted, key: key) else { return [sound] }
        let file = folder.appendingPathComponent(name + ".mid")
        try midi.data.write(to: file)
        return [sound, file]
    }

    private nonisolated static func write(_ samples: [Float], rate: Double, to url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)), let to = buffer.floatChannelData else {
            throw CocoaError(.fileWriteUnknown)
        }
        samples.withUnsafeBufferPointer { to[0].update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
    }

    /// nil = nothing like a melody in there.
    nonisolated static func notes(_ samples: [Float], rate: Double, tempo: Double, onGrid: Bool, key: AudioAnalysis.Key? = nil) -> MIDINotes? {
        // Half the usual rate is plenty for a voice and four times quicker.
        let step = max(1, Int((rate / 22050).rounded()))
        var small = samples
        if step > 1 {
            small = stride(from: 0, to: samples.count - step, by: step).map { i in
                var sum: Float = 0
                for j in i..<i + step { sum += samples[j] }
                return sum / Float(step)
            }
        }
        var found = Melody.inBeats(Melody.notes(in: small, rate: rate / Double(step)), tempo: tempo)
        guard let first = found.first else { return nil }
        if let key { found = Melody.fitted(found, to: key) }
        if onGrid {
            found = Melody.onGrid(found, fromFirst: false)
        } else {
            for i in found.indices { found[i].start -= first.start }
        }
        return MIDINotes(tempo: tempo, notes: found)
    }
}

/// One recording. Everything about it happens on its own queue: waking a microphone up takes a while.
final class Take: @unchecked Sendable {
    private let queue = DispatchQueue(label: "notchisland.take")
    private let input = AVAudioEngine(), clicks = AVAudioEngine(), player = AVAudioPlayerNode()
    private var observer: NSObjectProtocol?

    private let lock = NSLock()
    private var samples: [Float] = []
    private var loudness: Float = 0
    /// Host time from which the sound counts.
    private var from = Double.infinity
    private var done = false
    private var rate = 48000.0
    /// The microphone went away or changed.
    var onBreak: (@Sendable () -> Void)?

    var level: Float { lock.withLock { loudness } }

    /// The host time of the first beat. With a tempo, a bar is counted in before it.
    func start(tempo: Double?) async throws -> TimeInterval {
        try await withCheckedThrowingContinuation { go in
            queue.async { go.resume(with: Result { try self.begin(tempo) }) }
        }
    }

    private func begin(_ tempo: Double?) throws -> TimeInterval {
        let node = input.inputNode
        // AirPods would switch everything to phone quality, so the Mac listens itself.
        if let current = AudioDevice.standard(input: true), AudioDevice.isBluetooth(current), var mac = AudioDevice.builtInMicrophone, let unit = node.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &mac, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = node.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw IdeaRecorder.Failure.noMicrophone }
        rate = format.sampleRate
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in self?.heard(buffer, time) }
        input.prepare()
        try input.start()

        var origin = CACurrentMediaTime(), late = 0.0
        if let tempo {
            do {
                (origin, late) = try count(tempo)
            } catch {
                input.stop()
                node.removeTap(onBus: 0)
                throw error
            }
        }
        // What is sung to a click comes back later by the way out and the way in.
        lock.withLock { from = origin + late + (tempo == nil ? 0 : node.presentationLatency) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: input, queue: nil) { [weak self] _ in
            guard let self, !self.input.isRunning else { return }
            self.onBreak?()
        }
        return origin
    }

    /// Four clicks, then on through the take — in headphones only, or the microphone would hear them.
    private func count(_ tempo: Double) throws -> (origin: TimeInterval, late: TimeInterval) {
        let rate = 48000.0, beat = 60 / tempo
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let frames = AVAudioFrameCount((4 * beat * rate).rounded())
        guard let bar = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let out = bar.floatChannelData?[0] else { throw CocoaError(.featureUnsupported) }
        bar.frameLength = frames
        for i in 0..<Int(frames) { out[i] = 0 }
        for b in 0..<4 {
            let at = Int(Double(b) * beat * rate), pitch = b == 0 ? 1760.0 : 1175
            for i in 0..<Int(0.03 * rate) where at + i < Int(frames) {
                let t = Double(i) / rate
                out[at + i] = Float(0.3 * sin(2 * .pi * pitch * t) * exp(-t * 130))
            }
        }
        clicks.attach(player)
        clicks.connect(player, to: clicks.mainMixerNode, format: format)
        clicks.prepare()
        try clicks.start()
        let start = CACurrentMediaTime() + 0.25
        player.scheduleBuffer(bar, at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: start)), options: AudioDevice.isSpeaker ? [] : .loops)
        player.play()
        return (start + 4 * beat, clicks.outputNode.presentationLatency)
    }

    private func heard(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let n = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        var mono = [Float](repeating: 0, count: n)
        for c in 0..<channels { for i in 0..<n { mono[i] += data[c][i] / Float(channels) } }
        let peak = mono.reduce(0) { max($0, abs($1)) }
        let now = time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : CACurrentMediaTime()
        lock.withLock {
            loudness = max(peak, loudness * 0.8)
            guard !done, Double(samples.count) < IdeaRecorder.longest * rate else { return }
            if samples.isEmpty {
                let skip = Int(((from - now) * rate).rounded(.up).clamped(to: 0...Double(n)))
                samples.append(contentsOf: mono[skip...])
            } else { samples.append(contentsOf: mono) }
        }
    }

    @discardableResult func stop() -> ([Float], Double) {
        queue.sync {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            if input.isRunning || clicks.isRunning {
                input.inputNode.removeTap(onBus: 0)
                input.stop()
                player.stop()
                clicks.stop()
            }
            return lock.withLock { done = true; return (samples, rate) }
        }
    }
}

private extension Double {
    func clamped(to r: ClosedRange<Double>) -> Double { isFinite ? Swift.min(r.upperBound, Swift.max(r.lowerBound, self)) : r.upperBound }
}

/// The little Core Audio has to be asked about devices.
enum AudioDevice {
    private static func value<T: FixedWidthInteger>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ start: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var out = start, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &out) == noErr ? out : nil
    }

    static func standard(input: Bool) -> AudioDeviceID? {
        value(AudioObjectID(kAudioObjectSystemObject), input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, AudioDeviceID(0))
    }

    private static func transport(_ id: AudioDeviceID) -> UInt32 { value(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? 0 }

    static func isBluetooth(_ id: AudioDeviceID) -> Bool {
        [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(id))
    }

    /// Sound goes into the room. Unknown outputs (monitors, interfaces) count as speakers too.
    static var isSpeaker: Bool {
        guard let out = standard(input: false) else { return true }
        if isBluetooth(out) { return false }
        // 'hdpn': the headphone jack.
        return value(out, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput, UInt32(0)) != 0x6864706E
    }

    static var builtInMicrophone: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { id in
            guard transport(id) == kAudioDeviceTransportTypeBuiltIn else { return false }
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var bytes = UInt32(0)
            return AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr && bytes > 0
        }
    }
}

// MARK: - On the shelf

/// Sing here: tempo and metronome, then the running take.
struct IdeaCard: View {
    @ObservedObject var recorder = IdeaRecorder.shared
    @ObservedObject var sampler = MacSampler.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(spacing: 8) {
            switch recorder.phase {
            case _ where sampler.isRecording: sampling
            case .recording: running
            case .working:
                SpinnerView(color: .white).frame(width: 22, height: 22)
                Text("Слушаю ноты").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            case .idle, .asking: ready
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .islandCard()
    }

    @ViewBuilder private var ready: some View {
        HStack(spacing: 6) {
            big("mic.fill", "Напеть") { recorder.start() }
                .disabled(recorder.phase == .asking)
                .opacity(recorder.phase == .asking ? 0.5 : 1)
                .help("Напой или насвисти мелодию, на полку лягут запись и MIDI")
            if MacSampler.isAvailable {
                big("speaker.wave.2.fill", "Звук Mac") { sampler.start() }
                    .disabled(recorder.phase != .idle)
                    .help("Записать то, что играет на Mac: Spotify, браузер, что угодно. Ляжет на полку сэмплом")
            }
        }
        if sampler.noAccess {
            Button("Разрешить запись звука") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(IslandColor.yellow)
            .help("Если ничего не играло, просто запиши ещё раз")
        } else if let problem = sampler.problem {
            Text(problem).font(.system(size: 11)).foregroundStyle(IslandColor.yellow)
        }
        if recorder.noAccess {
            Button("Разрешить микрофон") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(IslandColor.yellow)
        } else if let problem = recorder.problem {
            Text(problem).font(.system(size: 11)).foregroundStyle(IslandColor.yellow).multilineTextAlignment(.center)
        }
        keyRow
        HStack(spacing: 0) {
            IconButton(systemName: "metronome.fill", size: 12) { settings.ideaMetronome.toggle() }
                .opacity(settings.ideaMetronome ? 1 : 0.35)
                .help(settings.ideaMetronome ? "Метроном включён: такт счёта, ноты встанут на сетку" : "Без метронома: ноты лягут как спел")
                .accessibilityLabel("Метроном")
                .accessibilityValue(settings.ideaMetronome ? "включён" : "выключен")
            Spacer(minLength: 0)
            step("minus", -1)
            Text("\(settings.ideaTempo)").font(.system(size: 12.5, weight: .medium).monospacedDigit()).frame(width: 28)
                .accessibilityLabel("Темп \(settings.ideaTempo)")
            step("plus", 1)
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    private func big(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17))
                    .frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle())
                Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 14))
    }

    /// What the Mac plays, going onto the shelf.
    private var sampling: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            VStack(spacing: 10) {
                Circle().fill(IslandColor.red).frame(width: 14, height: 14)
                    .scaleEffect(1 + min(2.4, CGFloat(sampler.level) * 3))
                    .frame(height: 52)
                Text(AudioFacts.clock(sampler.time)).font(.system(size: 12.5, weight: .medium).monospacedDigit())
                Text("Звук Mac").font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                HStack(spacing: 10) {
                    IconButton(systemName: "xmark", size: 12) { sampler.cancel() }.help("Не сохранять").accessibilityLabel("Не сохранять")
                    IconButton(systemName: "stop.fill", size: 15) { sampler.finish() }.help("Готово").accessibilityLabel("Готово")
                }
            }
        }
    }

    /// ‹ Am ›: arrows walk the tonic (past B comes "as sung"), a click on the name swaps minor and major.
    private var keyRow: some View {
        HStack(spacing: 0) {
            keyStep("chevron.left", -1)
            Button { if settings.ideaKey != nil { settings.ideaKeyMinor.toggle() } } label: {
                Text(settings.ideaKey?.name ?? "Как спою")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(settings.ideaKey == nil ? 0.5 : 0.95))
                    .frame(maxWidth: .infinity, minHeight: 22).contentShape(Rectangle())
            }
            .buttonStyle(SoftButtonStyle(corner: 8))
            .help(settings.ideaKey == nil ? "Ноты лягут как спел. Стрелки выбирают тональность"
                                          : "Ноты встанут в \(settings.ideaKey!.name). Нажми: \(settings.ideaKeyMinor ? "мажор" : "минор")")
            .accessibilityLabel("Тональность")
            .accessibilityValue(settings.ideaKey?.name ?? "как спою")
            keyStep("chevron.right", 1)
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    private func keyStep(_ icon: String, _ by: Int) -> some View {
        // 13 places: C…B and "as sung" (-1) between B and C.
        Button { settings.ideaKeyTonic = (settings.ideaKeyTonic + 1 + by + 13) % 13 - 1 } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 8))
        .accessibilityLabel(by > 0 ? "Следующая тональность" : "Предыдущая тональность")
    }

    private func step(_ icon: String, _ by: Int) -> some View {
        Button { settings.ideaTempo = min(220, max(50, settings.ideaTempo + by)) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle(corner: 8))
        .buttonRepeatBehavior(.enabled)
        .help("Держи, чтобы менять быстрее")
        .accessibilityLabel(by > 0 ? "Быстрее" : "Медленнее")
    }

    private var running: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let time = recorder.time, beat = Int(floor(time * recorder.tempo / 60))
            VStack(spacing: 10) {
                if time < 0 {
                    Text("\(min(4, max(1, beat + 5)))").font(.system(size: 34, weight: .semibold).monospacedDigit()).frame(height: 52)
                } else {
                    Circle().fill(IslandColor.red).frame(width: 14, height: 14)
                        .scaleEffect(1 + min(2.4, CGFloat(recorder.level) * 9))
                        .frame(height: 52)
                }
                Text(AudioFacts.clock(max(0, time))).font(.system(size: 12.5, weight: .medium).monospacedDigit()).opacity(time < 0 ? 0 : 1)
                if recorder.counted {
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { i in
                            Circle().fill(.white.opacity(((beat % 4) + 4) % 4 == i ? 1 : 0.25)).frame(width: 6, height: 6)
                        }
                    }
                }
                HStack(spacing: 10) {
                    IconButton(systemName: "xmark", size: 12) { recorder.cancel() }.help("Не сохранять").accessibilityLabel("Не сохранять")
                    IconButton(systemName: "stop.fill", size: 15) { recorder.finish() }.help("Готово").accessibilityLabel("Готово")
                }
            }
        }
    }
}

/// The notes as in a piano roll; a click plays them from there.
struct NotesPreview: View {
    let url: URL
    let midi: MIDINotes
    let hover: Bool
    @ObservedObject private var player = ShelfPlayer.shared

    var body: some View {
        let playing = player.url == url
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !playing)) { _ in
                let done = playing ? player.progress * midi.beats : 0
                Canvas { context, size in
                    let low = midi.notes.map(\.pitch).min() ?? 60, high = midi.notes.map(\.pitch).max() ?? 60
                    // At least an octave, or two neighbours would look like a leap.
                    let rows = max(12, high - low + 1), bottom = low - (rows - (high - low + 1)) / 2
                    let row = size.height / CGFloat(rows), beats = max(1, midi.beats)
                    for n in midi.notes {
                        let box = CGRect(x: size.width * n.start / beats, y: size.height - CGFloat(n.pitch - bottom + 1) * row,
                                         width: max(2, size.width * n.length / beats - 1), height: max(2.5, row - 0.5))
                        let lit = playing ? (n.start <= done ? 1 : 0.35) : hover ? 0.9 : 0.65
                        context.fill(Path(roundedRect: box, cornerRadius: min(2, box.height / 2)), with: .color(.white.opacity(lit)))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                if playing { player.stop() } else {
                    let share = point.x / max(1, geo.size.width)
                    player.play(url, from: share < 0.15 ? 0 : min(0.98, share))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(playing ? "Остановить" : "Послушать ноты")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.toggle(url) }
    }
}

extension ShelfAudio {
    static func isMIDI(_ url: URL) -> Bool { ["mid", "midi"].contains(url.pathExtension.lowercased()) }

    nonisolated static func midi(_ url: URL) -> MIDINotes? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count < 5_000_000, let midi = MIDINotes(data: data), !midi.notes.isEmpty else { return nil }
        return midi
    }

    /// The melody of any sound on the shelf, as a MIDI file beside it.
    static func notes(of url: URL, tempo: Double) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard let (samples, rate) = samples(url, around: 22050, upTo: IdeaRecorder.longest) else { throw ShelfTool.Failure.unreadable }
            let known = AudioHints(name: url.deletingPathExtension().lastPathComponent).tempo
            guard let midi = IdeaRecorder.notes(samples, rate: rate, tempo: known ?? tempo, onGrid: known != nil) else { throw ShelfTool.Failure.noNotes }
            let base = url.deletingPathExtension()
            return try await ShelfConverter.deliver(beside: url, as: base, "mid") { try midi.data.write(to: $0) }
        }.value
    }
}

/// What the card says about a melody.
struct MelodyFacts: Equatable {
    var midi: MIDINotes
    var key: AudioAnalysis.Key?
    /// Notes outside the key, if it looks like they could be slips.
    var strays: Int

    init(_ midi: MIDINotes) {
        self.midi = midi
        key = Melody.key(of: midi.notes)
        strays = key.map { k in zip(Melody.inKey(midi.notes, k), midi.notes).filter { $0.pitch != $1.pitch }.count } ?? 0
    }

    var line: String {
        (["\(Int(midi.tempo.rounded())) BPM"] + (key.map { [$0.name + "?"] } ?? [])).joined(separator: " · ")
    }
}
