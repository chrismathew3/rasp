import Foundation
import PillCore
import Testing
@testable import Meetings

@Suite struct CrashTests {
    let scratch = try! Scratch()

    @Test func `a killed recorder loses at most five seconds of either side`() async throws {
        let path = scratch.url.path, id = UUID()
        await #expect(processExitsWith: .signal(SIGKILL)) { [path = path as String, id = id as UUID] in
            let rig = try await Rig(URL(filePath: path), id: id)
            await rig.pass(61.5, me: .voice, them: .voice)
            kill(getpid(), SIGKILL)
            // On a busy Mac we can get to the end, and leave normally, before the signal lands.
            while true { sleep(1) }
        }
        let recordings = Recordings(folder: scratch.url)
        #expect(recordings.all().map(\.wasCutOff) == [true])

        let saved = try #require(recordings.recoverUnfinished().first)
        #expect(saved.meetingID == id && saved.wasCutOff)
        #expect(saved.seconds > 56.5 && saved.seconds <= 61.5)
        for side in [saved.me, saved.them] {
            let sound = try samples(side)
            #expect(Double(sound.count) / 16_000 == saved.seconds)
            #expect(sound.suffix(16_000).contains { $0 > 1000 })
            // The header has to be right too, or other apps and engines read an empty file.
            #expect(try Data(contentsOf: side)[40 ..< 44].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } == UInt32(sound.count * 2))
        }
        #expect(recordings.recoverUnfinished().isEmpty)
        #expect(recordings.all().map(\.wasCutOff) == [false])
    }

    @Test func `at every moment all but the last five seconds is on the disk itself`() throws {
        let url = scratch.url.appending(path: "a.wav"), file = try WaveFile(url)
        var worst = 0
        for _ in 0 ..< 400 {
            file.append([Int16](repeating: 7, count: 800))
            worst = max(worst, file.frames - file.safeFrames)
        }
        #expect(worst <= 5 * 16_000)

        // What a power cut leaves: the file as it last reached the disk, then half a sample.
        let cut = scratch.url.appending(path: "b.wav")
        try (Data(contentsOf: url).prefix(44 + file.safeFrames * 2) + [1]).write(to: cut)
        let saved = try WaveFile(cut)
        #expect(saved.frames == file.safeFrames)
        #expect(Double(400 * 800 - saved.frames) / 16_000 <= 5)
    }

    @Test func `sound waiting for room is counted, and saved during a pause as soon as there is some`() async throws {
        let path = scratch.url.path
        await #expect(processExitsWith: .success) { [path = path as String] in
            let rig = try await Rig(URL(filePath: path))
            signal(SIGXFSZ, SIG_IGN)
            var limit = rlimit()
            getrlimit(RLIMIT_FSIZE, &limit)
            let normal = limit.rlim_cur
            limit.rlim_cur = 200_000
            setrlimit(RLIMIT_FSIZE, &limit)
            await rig.pass(20, me: .voice, them: .voice)
            await rig.recorder.pause()
            #expect(await rig.recorder.unsavedSeconds > 10)
            limit.rlim_cur = normal
            setrlimit(RLIMIT_FSIZE, &limit)
            await rig.recorder.take(.tick(rig.ears.now()))
            #expect(await rig.recorder.unsavedSeconds == 0)
            let (recording, events) = try await rig.stop()
            #expect(events.alarms == ["trouble both", "recovered both"])
            #expect(recording.seconds == 20)
        }
    }

    /// One side used to say all was well while the other still had sound waiting, and then the warning came again.
    @Test func `the warning is over when both sides have caught up`() async throws {
        let path = scratch.url.path
        await #expect(processExitsWith: .success) { [path = path as String] in
            let rig = try await Rig(URL(filePath: path))
            signal(SIGXFSZ, SIG_IGN)
            var limit = rlimit()
            getrlimit(RLIMIT_FSIZE, &limit)
            let normal = limit.rlim_cur
            limit.rlim_cur = 200_000
            setrlimit(RLIMIT_FSIZE, &limit)
            await rig.pass(20, me: .voice, them: .voice)
            limit.rlim_cur = normal
            setrlimit(RLIMIT_FSIZE, &limit)
            // Only one side is heard after there's room again.
            await rig.pass(1, me: .voice, them: .nothing)
            #expect(await rig.recorder.unsavedSeconds == 0)
            #expect(try await rig.stop().1.alarms == ["trouble both", "recovered both"])
        }
    }

    @Test func `a full disk says so once, and recording carries on when there's room`() async throws {
        let path = scratch.url.path
        await #expect(processExitsWith: .success) { [path = path as String] in
            let rig = try await Rig(URL(filePath: path))
            signal(SIGXFSZ, SIG_IGN)
            var limit = rlimit()
            getrlimit(RLIMIT_FSIZE, &limit)
            let normal = limit.rlim_cur
            limit.rlim_cur = 200_000
            setrlimit(RLIMIT_FSIZE, &limit)
            await rig.pass(20, me: .voice, them: .voice)
            limit.rlim_cur = normal
            setrlimit(RLIMIT_FSIZE, &limit)
            await rig.pass(10, me: .voice, them: .voice)
            let (recording, events) = try await rig.stop()
            #expect(events.alarms == ["trouble both", "recovered both"])
            #expect(recording.seconds == 30)
            // Nothing said while the disk was full is missing.
            let sound = try samples(recording.me)
            #expect(stride(from: 0, to: sound.count, by: 1600).allSatisfy { sound[$0 ..< $0 + 1600].contains { $0 > 1000 } })
        }
    }
}

@Suite struct RecordingsTests {
    let scratch = try! Scratch()

    private func record(_ seconds: Int = 1, daysAgo: Double = 0) throws -> UUID {
        let id = UUID(), recordings = Recordings(folder: scratch.url)
        let files = try recordings.begin(id)
        for file in [files.me, files.them] { file.append([Int16](repeating: 1, count: seconds * 16_000)); try file.close() }
        let recording = try #require(recordings.end(id))
        let then = Date.now.addingTimeInterval(-daysAgo * 86_400)
        for url in [recording.me, recording.them] {
            try FileManager.default.setAttributes([.creationDate: then, .modificationDate: then], ofItemAtPath: url.path)
        }
        return id
    }

    @Test func `lists newest first, deletes one, and removes only old ones`() throws {
        let recordings = Recordings(folder: scratch.url)
        let old = try record(daysAgo: 8), recent = try record(daysAgo: 6), new = try record(3)
        #expect(recordings.all().map(\.meetingID) == [new, recent, old])
        #expect(recordings.all().first?.seconds == 3)
        #expect(recordings.removeOld() == [old])
        #expect(recordings.removeOld(olderThan: 5 * 86_400) == [recent])
        try recordings.delete(new)
        #expect(recordings.all().isEmpty)
    }

    @Test func `never touches a recording in progress or one that still needs recovering`() async throws {
        let recordings = Recordings(folder: scratch.url)
        let rig = try await Rig(scratch.url)
        await rig.pass(2, me: .voice)
        #expect(recordings.all().isEmpty)
        #expect(throws: Plain.self) { try recordings.delete(rig.id) }
        #expect(recordings.recoverUnfinished().isEmpty)
        _ = try await rig.stop()

        let cut = try record(daysAgo: 30)
        try Data().write(to: scratch.url.appending(path: cut.uuidString).appending(path: "unfinished"))
        #expect(recordings.removeOld() == [])
        #expect(recordings.recoverUnfinished().map(\.meetingID) == [cut])
        // Recovering it starts its week again.
        #expect(recordings.removeOld() == [])
    }

    @Test func `looking at the list never gets in the way of a recording starting`() async throws {
        let recordings = Recordings(folder: scratch.url), id = UUID()
        let looking = Task.detached { while !Task.isCancelled { _ = recordings.all() } }
        for _ in 0 ..< 200 {
            let files = try recordings.begin(id)
            #expect(throws: Plain.self) { try recordings.delete(id) }
            try files.me.close()
            try files.them.close()
        }
        looking.cancel()
        await looking.value
    }

    @Test func `recordings are private`() throws {
        let id = try record(), folder = scratch.url.appending(path: id.uuidString)
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        #expect(try mode(folder) == 0o700)
        #expect(try mode(folder.appending(path: "me.wav")) == 0o600)
    }
}
