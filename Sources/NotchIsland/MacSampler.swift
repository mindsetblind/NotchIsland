import AVFoundation
import CoreAudio
import SwiftUI

/// Records what the Mac plays (Spotify, a browser, anything but the island itself) onto the shelf as a sample.
/// Only between start and stop: nothing listens otherwise.
@MainActor
final class MacSampler: ObservableObject {
    static let shared = MacSampler()

    @Published private(set) var isRecording = false
    @Published private(set) var problem: String?
    @Published private(set) var noAccess = false
    private(set) var started = Date()
    var level: Float { if #available(macOS 14.2, *) { live?.level ?? 0 } else { 0 } }
    var time: Double { Date().timeIntervalSince(started) }

    /// The new file.
    var onTake: ((URL) -> Void)?
    nonisolated static let longest = 300.0
    static var isAvailable: Bool { if #available(macOS 14.2, *) { true } else { false } }

    /// A SystemCapture: typed loosely, since that only exists from macOS 14.2.
    private var capture: AnyObject?
    @available(macOS 14.2, *) private var live: SystemCapture? { capture as? SystemCapture }
    private var limit: Task<Void, Never>?

    func start() {
        guard !isRecording, #available(macOS 14.2, *) else { return }
        problem = nil
        noAccess = false
        do {
            let file = try Self.nextFile()
            capture = try SystemCapture(to: file)
        } catch {
            debugLog("sample: can't start: \(error)")
            problem = "Звук Mac не записывается"
            return
        }
        started = Date()
        isRecording = true
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.longest))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    func cancel() {
        guard isRecording, #available(macOS 14.2, *), let capture = live else { return }
        let file = capture.stop()
        try? FileManager.default.removeItem(at: file.url)
        end()
    }

    func finish() {
        guard isRecording, #available(macOS 14.2, *), let capture = live else { return }
        let file = capture.stop(), heard = capture.heard
        end()
        if file.seconds < 0.3 {
            try? FileManager.default.removeItem(at: file.url)
            problem = "Слишком коротко"
        } else if !heard {
            // macOS hands silence to an app it hasn't allowed to listen.
            try? FileManager.default.removeItem(at: file.url)
            problem = "Тишина"
            noAccess = true
        } else {
            onTake?(file.url)
        }
    }

    private func end() {
        limit?.cancel()
        capture = nil
        isRecording = false
    }

    func fillForSnapshots(recording: Bool, at time: Double = 0) {
        isRecording = recording
        started = Date().addingTimeInterval(-time)
    }

    private static func nextFile() throws -> URL {
        let folder = IdeaRecorder.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let taken = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var n = 1
        while taken.contains(where: { $0.hasPrefix("Сэмпл \(n).") || $0.hasPrefix("Сэмпл \(n) ") }) { n += 1 }
        return folder.appendingPathComponent("Сэмпл \(n).wav")
    }
}

/// A Core Audio tap on everything the Mac plays but this app, written to a WAV as it comes.
@available(macOS 14.2, *)
final class SystemCapture: @unchecked Sendable {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "sample.write")
    private let file: AVAudioFile
    private let format: AVAudioFormat
    private let lock = NSLock()
    private var _level: Float = 0, _heard = false, frames: AVAudioFramePosition = 0

    var level: Float { lock.withLock { _level } }
    var heard: Bool { lock.withLock { _heard } }

    enum Failure: Error { case tap(OSStatus), device(OSStatus), format }

    init(to url: URL) throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcess.map { [$0] } ?? [])
        description.uuid = UUID()
        description.name = "NotchIsland"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { throw Failure.tap(status) }

        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        status = AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &asbd)
        guard status == noErr, let format = AVAudioFormat(streamDescription: &asbd) else { AudioHardwareDestroyProcessTap(tap); throw Failure.format }
        self.format = format
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false]
        do {
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        } catch { AudioHardwareDestroyProcessTap(tap); throw error }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NotchIsland Sample",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard status == noErr else { AudioHardwareDestroyProcessTap(tap); throw Failure.device(status) }

        status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { [weak self] _, input, _, _, _ in
            self?.take(input)
        }
        if status == noErr { status = AudioDeviceStart(device, proc) }
        guard status == noErr else { teardown(); throw Failure.device(status) }
    }

    /// On Core Audio's thread: copy, measure, and hand to the writer.
    private func take(_ input: UnsafePointer<AudioBufferList>) {
        guard let borrowed = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
              borrowed.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: borrowed.frameLength) else { return }
        copy.frameLength = borrowed.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        var peak: Float = 0
        for (from, to) in zip(source, target) {
            guard let f = from.mData, let t = to.mData else { continue }
            memcpy(t, f, Int(min(from.mDataByteSize, to.mDataByteSize)))
            if format.commonFormat == .pcmFormatFloat32 {
                let samples = f.assumingMemoryBound(to: Float.self)
                for i in stride(from: 0, to: Int(from.mDataByteSize) / 4, by: 8) { peak = max(peak, abs(samples[i])) }
            }
        }
        lock.withLock {
            _level = peak
            if peak > 0.0005 { _heard = true }
        }
        queue.async { [file] in
            try? file.write(from: copy)
            self.lock.withLock { self.frames += AVAudioFramePosition(copy.frameLength) }
        }
    }

    /// Ends the recording; the file is complete when this returns.
    func stop() -> (url: URL, seconds: Double) {
        teardown()
        queue.sync {}
        return (file.url, Double(lock.withLock { frames }) / format.sampleRate)
    }

    private func teardown() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device); device = kAudioObjectUnknown }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap); tap = kAudioObjectUnknown }
    }

    deinit { teardown() }

    /// The island plays previews of the shelf: those stay out of the sample.
    private static var ownProcess: AudioObjectID? {
        var pid = getpid(), object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
