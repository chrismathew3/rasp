import AVFoundation
import CoreAudio
import PillCore

/// A short stretch of one side's sound, as it came from the hardware.
struct Chunk: Sendable {
    var side: Side
    var samples: [Float]
    var rate: Double
    /// When its first sample was heard, in seconds on the Mac's own clock. Both sides share it.
    var time: Double

    /// Exactly nothing. A quiet room always has some noise in it; a dead track has none.
    var isDigitalSilence: Bool { samples.allSatisfy { $0 == 0 } }
    var end: Double { time + Double(samples.count) / rate }
}

protocol Capture: Sendable {
    func stop() async
}

/// Where sound comes from. The real one is CoreAudio; tests hand in their own.
protocol Ears: Sendable {
    func now() -> Double
    func askForMicrophone() async
    /// What a side would record from right now. When the answer changes, the running capture is out of date.
    func source(of side: Side, microphoneUID: String?) -> String?
    /// `attempt` goes up each time a side has to be rebuilt, so a different way of listening can be tried.
    func open(_ side: Side, microphoneUID: String?, attempt: Int, deliver: @escaping @Sendable (Chunk) -> Void) async throws -> any Capture
    /// Whether any app but this one is playing audio.
    func othersArePlaying() -> Bool
}

struct MacEars: Ears {
    /// One queue a side, because CoreAudio can block for seconds and one stuck side must not take the other with it.
    private let queues: [Side: DispatchQueue] = [.me: DispatchQueue(label: "meetings.me"), .them: DispatchQueue(label: "meetings.them")]

    func now() -> Double { Self.seconds(AudioGetCurrentHostTime()) }
    static func seconds(_ hostTime: UInt64) -> Double { Double(AudioConvertHostTimeToNanos(hostTime)) / 1e9 }

    func askForMicrophone() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
    }

    func source(of side: Side, microphoneUID: String?) -> String? {
        guard let device = side == .me ? microphone(microphoneUID) : AudioHardware.defaultDevice(input: false) else { return nil }
        return "\(AudioHardware.text(device, kAudioDevicePropertyDeviceUID) ?? "\(device)") \(AudioHardware.rate(of: device))"
    }

    func othersArePlaying() -> Bool {
        AudioHardware.processes().contains { AudioHardware.isOn($0, kAudioProcessPropertyIsRunningOutput) && AudioHardware.pid(of: $0) != getpid() }
    }

    func open(_ side: Side, microphoneUID: String?, attempt: Int, deliver: @escaping @Sendable (Chunk) -> Void) async throws -> any Capture {
        let queue = queues[side]!
        return try await withCheckedThrowingContinuation { done in
            queue.async {
                done.resume(with: Result {
                    side == .me ? try openMicrophone(microphoneUID, queue, deliver) : try openSystemSound(attempt, queue, deliver)
                })
            }
        }
    }

    /// The chosen microphone while it's plugged in, otherwise the Mac's current one.
    private func microphone(_ uid: String?) -> AudioDeviceID? {
        if let uid, let chosen = AudioHardware.device(uid: uid), AudioHardware.inputFormat(of: chosen) != nil { return chosen }
        return AudioHardware.defaultDevice(input: true)
    }

    private func openMicrophone(_ uid: String?, _ queue: DispatchQueue, _ deliver: @escaping @Sendable (Chunk) -> Void) throws -> DeviceCapture {
        guard let device = microphone(uid), let format = AudioHardware.inputFormat(of: device),
              format.mSampleRate > 0, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            throw Plain("No microphone is connected, so your side isn't being recorded. It starts by itself when you connect one.")
        }
        return try DeviceCapture(.me, device: device, rate: format.mSampleRate, queue: queue, deliver: deliver)
    }

    private func openSystemSound(_ attempt: Int, _ queue: DispatchQueue, _ deliver: @escaping @Sendable (Chunk) -> Void) throws -> DeviceCapture {
        let failure = Plain("The other side of the call can't be recorded. Check that this app is allowed under System Settings > Privacy & Security > Screen & System Audio Recording.")
        let ours = AudioHardware.processes().filter { AudioHardware.pid(of: $0) == getpid() }
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: ours)
        description.name = "Meeting sound"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { throw failure }

        // Timed by the speakers or headphones in use. If that stays silent, the next attempt lets the tap keep its own time.
        let output = attempt.isMultiple(of: 2) ? AudioHardware.defaultDevice(input: false).flatMap { AudioHardware.text($0, kAudioDevicePropertyDeviceUID) } : nil
        var parts: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Meeting sound",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]],
        ]
        if let output {
            parts[kAudioAggregateDeviceMainSubDeviceKey] = output
            parts[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output]]
        }
        var aggregate = AudioDeviceID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(parts as CFDictionary, &aggregate) == noErr else {
            AudioHardwareDestroyProcessTap(tap)
            throw failure
        }
        let tapRate = AudioHardware.value(tap, kAudioTapPropertyFormat, or: AudioStreamBasicDescription())?.mSampleRate ?? 48_000
        let rate = AudioHardware.rate(of: aggregate)
        do {
            return try DeviceCapture(.them, device: aggregate, rate: rate > 0 ? rate : tapRate, queue: queue, deliver: deliver) { [tap, aggregate] in
                AudioHardwareDestroyAggregateDevice(aggregate)
                AudioHardwareDestroyProcessTap(tap)
            }
        } catch { throw failure }
    }
}

/// One running device. Hands its sound over in mono, 50 ms at a time.
private final class DeviceCapture: Capture, @unchecked Sendable {
    private let side: Side
    private let device: AudioDeviceID
    private let rate: Double
    private let queue: DispatchQueue
    private let deliver: @Sendable (Chunk) -> Void
    private let cleanUp: @Sendable () -> Void
    private var proc: AudioDeviceIOProcID?
    /// Stopping a device waits for this queue, so it's never the one that starts and stops things.
    private let io = DispatchQueue(label: "meetings.io", qos: .userInteractive)
    // Touched only on `io`.
    private var gathered: [Float] = []
    private var gatheredFrom = 0.0

    init(_ side: Side, device: AudioDeviceID, rate: Double, queue: DispatchQueue, deliver: @escaping @Sendable (Chunk) -> Void,
         cleanUp: @escaping @Sendable () -> Void = {}) throws {
        self.side = side; self.device = device; self.rate = rate; self.queue = queue; self.deliver = deliver; self.cleanUp = cleanUp
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, io) { [weak self] _, input, time, _, _ in self?.receive(input, time) }
        guard status == noErr, AudioDeviceStart(device, proc) == noErr else {
            close()
            throw Plain("The microphone wouldn't start, so your side isn't being recorded. Still trying.")
        }
    }

    func stop() async {
        await withCheckedContinuation { done in
            queue.async { self.close(); done.resume() }
        }
    }

    private func close() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
        io.sync { hand(over: 1) }
        cleanUp()
    }

    private func receive(_ input: UnsafePointer<AudioBufferList>, _ time: UnsafePointer<AudioTimeStamp>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // When the output device brings a microphone of its own, the tap comes after it.
        guard let buffer = side == .me ? buffers.first : buffers.last, buffer.mNumberChannels > 0, let data = buffer.mData else { return }
        let channels = Int(buffer.mNumberChannels), count = Int(buffer.mDataByteSize) / 4 / channels
        let samples = data.assumingMemoryBound(to: Float.self)
        if gathered.isEmpty {
            let stamped = time.pointee.mFlags.contains(.hostTimeValid)
            gatheredFrom = stamped ? MacEars.seconds(time.pointee.mHostTime) : MacEars.seconds(AudioGetCurrentHostTime()) - Double(count) / rate
        }
        for frame in 0 ..< count {
            var sum: Float = 0
            for channel in 0 ..< channels { sum += samples[frame * channels + channel] }
            gathered.append(sum / Float(channels))
        }
        hand(over: Int(rate / 20))
    }

    private func hand(over enough: Int) {
        guard gathered.count >= enough else { return }
        deliver(Chunk(side: side, samples: gathered, rate: rate, time: gatheredFrom))
        gathered.removeAll(keepingCapacity: true)
    }
}
