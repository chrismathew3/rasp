import Foundation
import PillCore
import Synchronization
@testable import Meetings

/// A fresh private folder that goes away with the test.
final class Scratch: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(path: "MeetingsTests-" + UUID().uuidString, directoryHint: .isDirectory)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Ears that never touch hardware: the test decides the time, the devices and every sound.
final class FakeEars: Ears {
    struct State {
        var now = 1000.0
        var sources: [Side: String] = [.me: "built-in", .them: "speakers"]
        var playing = false
        var failing: Set<Side> = []
        var opened: [Side: Int] = [:]
        var running: [Side: Int] = [:]
        var deliver: [Side: @Sendable (Chunk) -> Void] = [:]
    }
    struct Tap: Capture {
        let ears: FakeEars, side: Side
        func stop() async { ears.state.withLock { $0.running[side, default: 0] -= 1 } }
    }
    let state = Mutex(State())

    func now() -> Double { state.withLock(\.now) }
    func askForMicrophone() async {}
    func source(of side: Side, microphoneUID: String?) -> String? { state.withLock { $0.sources[side] } }
    func othersArePlaying() -> Bool { state.withLock(\.playing) }
    func open(_ side: Side, microphoneUID: String?, attempt: Int, deliver: @escaping @Sendable (Chunk) -> Void) async throws -> any Capture {
        try state.withLock {
            if $0.failing.contains(side) || $0.sources[side] == nil { throw Plain("No device for \(side.rawValue).") }
            $0.opened[side, default: 0] += 1
            $0.running[side, default: 0] += 1
            $0.deliver[side] = deliver
        }
        return Tap(ears: self, side: side)
    }
}

/// A recorder on fake ears, driven through made-up time.
struct Rig {
    enum Sound {
        /// The device sends nothing at all.
        case nothing
        /// The device sends exact zeros, as a dead track does.
        case zeros
        /// Faint noise, far below what a 16-bit file can hold, as a very quiet room makes.
        case room
        case voice
    }
    let ears = FakeEars()
    let recorder: MeetingRecorder
    let id: UUID
    let events: AsyncStream<MeetingEvent>
    let began: Double

    init(_ folder: URL, id: UUID = UUID(), failing: Set<Side> = [], live: Bool = false) async throws {
        ears.state.withLock { $0.failing = failing }
        recorder = MeetingRecorder(recordings: Recordings(folder: folder), ears: ears) { live ? LiveTranscript(meetingID: $0, from: $1) : nil }
        self.id = id
        began = ears.now()
        events = try await recorder.start(meetingID: id)
        await recorder.openings()
    }

    /// Lets time pass, half a second at a time. `rate` is the device's own idea of how many samples make a second.
    func pass(_ seconds: Double, me: Sound = .room, them: Sound = .room, rate: Double = 24_000) async {
        for _ in 0 ..< Int(seconds * 2) {
            let start = ears.now()
            for (side, sound) in [(Side.me, me), (.them, them)] where sound != .nothing {
                await recorder.take(.sound(Self.chunk(side, sound, at: start, rate: rate)))
            }
            ears.state.withLock { $0.now += 0.5 }
            await recorder.take(.tick(ears.now()))
            await recorder.openings()
        }
    }

    /// Plays two tracks into the recorder, as the hardware would send them.
    func play(_ tracks: [Side: [Int16]]) async {
        for start in stride(from: 0, to: tracks[.me]!.count, by: 8000) {
            for side in Side.allCases {
                let samples = tracks[side]!.dropFirst(start).prefix(8000).map { Float($0) / 32_768 }
                await recorder.take(.sound(Chunk(side: side, samples: samples, rate: 16_000, time: ears.now())))
            }
            ears.state.withLock { $0.now += 0.5 }
            await recorder.take(.tick(ears.now()))
        }
    }

    static func chunk(_ side: Side, _ sound: Sound, at time: Double, seconds: Double = 0.5, rate: Double = 48_000) -> Chunk {
        let samples: [Float] = (0 ..< Int(seconds * rate)).map {
            switch sound {
            case .nothing, .zeros: 0
            case .room: $0.isMultiple(of: 2) ? 0.000_01 : -0.000_01
            case .voice: 0.2 * sin(Float($0) * 0.05)
            }
        }
        return Chunk(side: side, samples: samples, rate: rate, time: time)
    }

    /// Stops, and returns the recording with every event it sent.
    func stop() async throws -> (recording: Recording, events: [MeetingEvent]) {
        let recording = await recorder.stop()
        var all: [MeetingEvent] = []
        for await event in events { all.append(event) }
        return (recording!, all)
    }

    func opened(_ side: Side) -> Int { ears.state.withLock { $0.opened[side] ?? 0 } }
}

func samples(_ url: URL) throws -> [Int16] {
    let data = try Data(contentsOf: url).dropFirst(44)
    return data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
}

extension [MeetingEvent] {
    /// Just the sides and kinds of the alarms, in order.
    var alarms: [String] {
        compactMap {
            switch $0 {
            case .trouble(let side, _): "trouble \(side?.rawValue ?? "both")"
            case .recovered(let side): "recovered \(side?.rawValue ?? "both")"
            default: nil
            }
        }
    }
}
