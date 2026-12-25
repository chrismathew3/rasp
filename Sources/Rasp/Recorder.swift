import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import IOKit
import PillCore
import Synchronization

/// Recent loudness, newest last. Written by the microphone, read by the pill's bars.
nonisolated final class Meter: Sendable {
    private static let size = 64
    private let ring = Mutex<(values: [Float], next: Int)>((Array(repeating: 0, count: Meter.size), 0))

    func push(_ level: Float) {
        ring.withLock { $0.values[$0.next] = level; $0.next = ($0.next + 1) % Self.size }
    }

    func level(stepsAgo steps: Int) -> Float {
        ring.withLock { $0.values[($0.next - 1 - min(steps, Self.size - 1) + 2 * Self.size) % Self.size] }
    }

    func clear() { ring.withLock { $0 = (Array(repeating: 0, count: Self.size), 0) } }
}

/// One recording, written straight to a private temporary file so a crash can't lose it.
nonisolated struct Take: Sendable, Equatable {
    let url: URL
    let seconds: Double
    let peak: Float
    /// A dead or muted microphone. A whisper is well above this.
    var wasSilent: Bool { peak < 0.0005 }
    func delete() { try? FileManager.default.removeItem(at: url) }
}

nonisolated final class Recorder: Sendable {
    enum Failure: Error { case noMicrophone, wouldNotStart }

    let meter = Meter()
    /// Starts and stops happen here, in order. The microphone's own queue must never wait on them.
    private let control = DispatchQueue(label: "pill.mic.control", qos: .userInteractive)
    private let session = Mutex<Session?>(nil)

    static let folder: URL = {
        let url = Home.takes
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()

    /// The newest recording a crash or a restart cut off, if it's from today. Older ones are deleted.
    static func leftover() -> Take? {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [])
            .compactMap { url -> (url: URL, date: Date, bytes: Int)? in
                guard url.pathExtension == "wav", let facts = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
                return (url, facts.contentModificationDate ?? .distantPast, facts.fileSize ?? 0)
            }
            .sorted { $0.date > $1.date }
        let newest = files.first { $0.date.timeIntervalSinceNow > -86_400 && $0.bytes > 64_000 }
        for file in files where file.url != newest?.url { try? FileManager.default.removeItem(at: file.url) }
        return newest.map { Take(url: $0.url, seconds: Double($0.bytes) / 32_000, peak: 1) }
    }

    func start(_ done: @escaping @Sendable (Failure?) -> Void) {
        control.async { [self] in
            session.withLock { $0?.close(); $0 = nil }
            meter.clear()
            guard let device = Microphone.preferred() else { return done(.noMicrophone) }
            guard let new = Session(device: device, meter: meter) else { return done(.wouldNotStart) }
            session.withLock { $0 = new }
            done(nil)
        }
    }

    func stop(_ done: @escaping @Sendable (Take?) -> Void) {
        control.async { [self] in
            // People let go of the key on the last syllable. Catch the end of it.
            Thread.sleep(forTimeInterval: 0.12)
            let take = session.withLock { current in
                defer { current = nil }
                return current?.close()
            }
            done(take ?? nil)
        }
    }

    func abandon() {
        control.async { [self] in
            session.withLock { $0?.close()?.delete(); $0 = nil }
        }
    }

    private final class Session: @unchecked Sendable {
        private let device: AudioDeviceID
        private let url: URL
        private let rate: Double
        private let io = DispatchQueue(label: "pill.mic.io", qos: .userInteractive)
        private let disk = DispatchQueue(label: "pill.mic.disk", qos: .userInitiated)
        private var proc: AudioDeviceIOProcID?
        private var file: ExtAudioFileRef?
        private var frames = 0
        private var peak: Float = 0

        init?(device: AudioDeviceID, meter: Meter) {
            self.device = device
            url = Recorder.folder.appending(path: UUID().uuidString + ".wav")
            guard let format = Microphone.format(of: device), format.mSampleRate > 0,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else { return nil }
            rate = format.mSampleRate

            var onDisk = AudioStreamBasicDescription(
                mSampleRate: 16000, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
            )
            var incoming = AudioStreamBasicDescription(
                mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
            )
            guard ExtAudioFileCreateWithURL(url as CFURL, kAudioFileWAVEType, &onDisk, nil, AudioFileFlags.eraseFile.rawValue, &file) == noErr,
                  let file, ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &incoming) == noErr
            else { return nil }

            let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, io) { [weak self] _, input, _, _, _ in
                self?.receive(input, meter)
            }
            guard status == noErr, AudioDeviceStart(device, proc) == noErr else {
                close()?.delete()
                return nil
            }
        }

        private func receive(_ input: UnsafePointer<AudioBufferList>, _ meter: Meter) {
            let buffer = input.pointee.mBuffers
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0, let data = buffer.mData else { return }
            let count = Int(buffer.mDataByteSize) / 4 / channels
            guard count > 0 else { return }
            let samples = data.assumingMemoryBound(to: Float.self)
            var mono = [Float](repeating: 0, count: count)
            var energy: Float = 0
            for i in 0 ..< count {
                var sum: Float = 0
                for channel in 0 ..< channels { sum += samples[i * channels + channel] }
                mono[i] = sum / Float(channels)
                energy += mono[i] * mono[i]
            }
            let rms = (energy / Float(count)).squareRoot()
            // Quiet room at the bottom, a close voice near the top.
            meter.push(max(0, min(1, (20 * log10(max(rms, 1e-6)) + 52) / 36)))

            let heard = mono
            disk.async { [self] in
                guard let file else { return }
                var heard = heard
                peak = max(peak, rms)
                frames += count
                heard.withUnsafeMutableBytes { bytes in
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                        mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
                    ))
                    ExtAudioFileWrite(file, UInt32(count), &list)
                }
            }
        }

        @discardableResult func close() -> Take? {
            if let proc {
                AudioDeviceStop(device, proc)
                AudioDeviceDestroyIOProcID(device, proc)
            }
            proc = nil
            io.sync {}
            return disk.sync {
                guard let open = file else { return nil }
                ExtAudioFileDispose(open)
                file = nil
                return Take(url: url, seconds: Double(frames) / rate, peak: peak)
            }
        }
    }
}

nonisolated enum Microphone {
    struct Choice: Hashable, Identifiable { var id: String, name: String }

    static let setting = "Microphone"
    static var all: [Choice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.map { Choice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The one they picked, while it's there and can hear. Otherwise the one macOS uses.
    static func preferred() -> AudioDeviceID? {
        if let chosen = UserDefaults.standard.string(forKey: setting), let device = device(uid: chosen), format(of: device) != nil, !(lidIsClosed && isBuiltIn(device)) {
            return device
        }
        return systemDefault()
    }

    static func format(of device: AudioDeviceID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
                                                 mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &format) == noErr else { return nil }
        return format
    }

    private static func device(uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func systemDefault() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func isBuiltIn(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &type) == noErr && type == kAudioDeviceTransportTypeBuiltIn
    }

    /// The built-in microphone is cut off in hardware when the lid is shut.
    private static var lidIsClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false
    }
}
