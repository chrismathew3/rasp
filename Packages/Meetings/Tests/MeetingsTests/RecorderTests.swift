import Foundation
import PillCore
import Testing
@testable import Meetings

@Suite struct HealthTests {
    let scratch = try! Scratch()

    @Test func `a dead call track raises the alarm within ten seconds, is rebuilt once, and recovers`() async throws {
        let rig = try await Rig(scratch.url)
        rig.ears.state.withLock { $0.playing = true }
        await rig.pass(5, them: .voice)
        await rig.pass(10, them: .zeros)
        #expect(rig.opened(.them) == 2)
        #expect(rig.opened(.me) == 1)
        await rig.pass(15, them: .zeros)
        #expect(rig.opened(.them) == 2)
        await rig.pass(5, them: .voice)
        #expect(try await rig.stop().events.alarms == ["trouble them", "recovered them"])
    }

    @Test func `a call track that stops sending anything is treated the same as a silent one`() async throws {
        let rig = try await Rig(scratch.url)
        rig.ears.state.withLock { $0.playing = true }
        await rig.pass(10, them: .nothing)
        await rig.pass(1, them: .voice)
        #expect(try await rig.stop().events.alarms == ["trouble them", "recovered them"])
    }

    @Test func `silence from the other side is fine while no app is playing`() async throws {
        let rig = try await Rig(scratch.url)
        await rig.pass(60, them: .zeros)
        #expect(try await rig.stop().events.alarms == [])
        #expect(rig.opened(.them) == 1)
    }

    @Test func `the alarm waits for an app that has only just started playing`() async throws {
        let rig = try await Rig(scratch.url)
        await rig.pass(60, them: .zeros)
        rig.ears.state.withLock { $0.playing = true }
        await rig.pass(4, them: .zeros)
        await rig.pass(2, them: .voice)
        #expect(try await rig.stop().events.alarms == [])
    }

    @Test func `a dead microphone raises the alarm within ten seconds, but a silent room never does`() async throws {
        let dead = try await Rig(scratch.url), quiet = try await Rig(scratch.url)
        await dead.pass(10, me: .zeros)
        await quiet.pass(60, me: .room)
        #expect(dead.opened(.me) == 2)
        #expect(try await dead.stop().events.alarms == ["trouble me"])
        #expect(try await quiet.stop().events.alarms == [])
        #expect(quiet.opened(.me) == 1)
    }

    @Test func `room noise too faint for the file still counts as sound`() async throws {
        let rig = try await Rig(scratch.url)
        rig.ears.state.withLock { $0.playing = true }
        await rig.pass(20, me: .room, them: .room)
        let (recording, events) = try await rig.stop()
        #expect(events.alarms == [])
        #expect(try samples(recording.them).allSatisfy { $0 == 0 })
    }
}

@Suite struct RecorderTests {
    let scratch = try! Scratch()

    @Test func `both tracks hold the whole meeting, even when a side sends nothing`() async throws {
        let rig = try await Rig(scratch.url)
        await rig.pass(20, me: .voice, them: .nothing)
        let recording = try await rig.stop().recording
        #expect(recording.seconds == 20)
        #expect(try samples(recording.me).count == 320_000)
        #expect(try samples(recording.them).count == 320_000)
        #expect(!recording.wasCutOff)
    }

    @Test func `changing devices mid-call keeps going and keeps the tracks together`() async throws {
        let rig = try await Rig(scratch.url)
        // Headphones go in at 60 s and out at 120 s. Their clock runs 0.1% fast, twenty times worse than real ones.
        await rig.pass(60)
        rig.ears.state.withLock { $0.sources = [.me: "headset mic", .them: "headset"] }
        await rig.pass(60, rate: 48_048)
        rig.ears.state.withLock { $0.sources = [.me: "built-in", .them: "speakers"] }
        await rig.pass(59)
        // One clap, heard by both sides at the same moment.
        let clap = rig.ears.now()
        await rig.recorder.take(.sound(Rig.chunk(.me, .voice, at: clap, rate: 48_000)))
        await rig.recorder.take(.sound(Rig.chunk(.them, .voice, at: clap, rate: 48_000)))
        rig.ears.state.withLock { $0.now += 1 }
        let (recording, events) = try await rig.stop()
        #expect(events.alarms == [])
        #expect(rig.opened(.me) == 3 && rig.opened(.them) == 3)
        #expect(rig.ears.state.withLock { $0.running } == [.me: 0, .them: 0])
        for side in [recording.me, recording.them] {
            let start = Double(try #require(try samples(side).firstIndex { abs($0) > 1000 })) / 16_000
            #expect(abs(start - 179) < 0.05)
        }
    }

    @Test func `sound is placed by when it was heard, so slow devices don't drift`() throws {
        let track = Track(try WaveFile(scratch.url.appending(path: "a.wav")))
        // Each "second" from this device holds 0.2% too few samples.
        for second in 0 ..< 100 { _ = track.add(Rig.chunk(.me, .voice, at: 0, seconds: 0.998, rate: 24_000), at: Double(second)) }
        #expect(abs(Double(track.file.frames) / 16_000 - 100) < 0.05)
    }

    /// Bluetooth headsets drop to 8, 16 or 24 kHz during a call.
    @Test(arguments: [8000, 16_000, 24_000, 44_100, 48_000, 96_000], [20, 2])
    func `every kind of device lands on the right sample`(rate: Int, chunksASecond: Int) throws {
        let url = scratch.url.appending(path: "a.wav"), track = Track(try WaveFile(url)), size = rate / chunksASecond
        // One click in the middle of each second.
        for chunk in 0 ..< 4 * chunksASecond {
            var samples = [Float](repeating: 0, count: size)
            if chunk % chunksASecond == chunksASecond / 2 { samples[0] = 0.9 }
            _ = track.add(Chunk(side: .me, samples: samples, rate: Double(rate), time: 0), at: Double(chunk) / Double(chunksASecond))
        }
        try track.file.close()
        let saved = try samples(url)
        for second in 0 ..< 4 {
            let clicked = saved[second * 16_000 ..< min(saved.count, (second + 1) * 16_000)]
            #expect(clicked.indices.max { clicked[$0] < clicked[$1] } == second * 16_000 + 8000)
        }
    }

    @Test func `a pause isn't in the recording`() async throws {
        let rig = try await Rig(scratch.url)
        await rig.pass(10, me: .voice)
        await rig.recorder.pause()
        #expect(rig.ears.state.withLock { $0.running } == [.me: 0, .them: 0])
        rig.ears.state.withLock { $0.now += 600 }
        await rig.recorder.resume()
        await rig.recorder.openings()
        await rig.pass(10, me: .voice)
        let (recording, events) = try await rig.stop()
        #expect(recording.seconds == 20)
        #expect(events.alarms == [])
        #expect(try samples(recording.me).suffix(16_000 * 9).contains { $0 > 1000 })
    }

    @Test func `one side failing to start says so and never stops the other`() async throws {
        let rig = try await Rig(scratch.url, failing: [.them])
        await rig.pass(10, me: .voice, them: .nothing)
        rig.ears.state.withLock { $0.failing = [] }
        await rig.pass(3, me: .voice, them: .nothing)
        await rig.pass(2, me: .voice, them: .voice)
        let (recording, events) = try await rig.stop()
        #expect(events.contains(.trouble(.them, "No device for them.")))
        #expect(events.alarms == ["trouble them", "recovered them"])
        #expect(recording.seconds == 15)
        #expect(try samples(recording.them).suffix(16_000).contains { $0 > 1000 })
    }

    @Test func `says when the other side has been quiet for whole minutes`() async throws {
        let rig = try await Rig(scratch.url)
        await rig.pass(130)
        await rig.pass(1, them: .voice)
        await rig.pass(65)
        let quiet = try await rig.stop().events.filter { if case .quiet = $0 { true } else { false } }
        #expect(quiet == [.quiet(minutes: 1), .quiet(minutes: 2), .quiet(minutes: 1)])
    }

    @Test func `starting the same meeting again carries on the recording`() async throws {
        let first = try await Rig(scratch.url)
        await first.pass(5, me: .voice)
        _ = try await first.stop()
        let again = try await Rig(scratch.url, id: first.id)
        await again.pass(5, me: .voice)
        let recording = try await again.stop().recording
        #expect(recording.seconds == 10)
        #expect(Recordings(folder: scratch.url).all() == [recording])
    }

    @Test func `a real stream of sound arrives through the capture`() async throws {
        let rig = try await Rig(scratch.url)
        let deliver = try #require(rig.ears.state.withLock { $0.deliver[.me] })
        for step in 0 ..< 40 { deliver(Rig.chunk(.me, .voice, at: rig.began + Double(step) * 0.05, seconds: 0.05)) }
        rig.ears.state.withLock { $0.now += 2 }
        let (recording, events) = try await rig.stop()
        #expect(recording.seconds == 2)
        #expect(events.contains { if case .level(.me, let level) = $0 { level > 0.5 } else { false } })
    }

    /// Some Macs in a data centre have nothing to play sound with.
    @Test(.enabled(if: AudioHardware.defaultDevice(input: false) != nil))
    func `listing the Mac's audio devices and apps needs no permission`() {
        let ears = MacEars()
        #expect(ears.source(of: .them, microphoneUID: nil) != nil)
        _ = ears.othersArePlaying()
        #expect(AudioHardware.processes().contains { AudioHardware.pid(of: $0) == getpid() })
    }
}
