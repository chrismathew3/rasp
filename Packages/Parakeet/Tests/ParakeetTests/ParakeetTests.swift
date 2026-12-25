import Foundation
import PillCore
import Testing
@testable import Parakeet

@Suite(.serialized, .timeLimit(.minutes(5))) struct ParakeetTests {
    private static func empty() -> URL { URL.temporaryDirectory.appending(path: "parakeet-\(UUID())") }

    /// A folder that says it holds one small file, and does.
    private static func made(at folder: URL, size: Int = 3) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: folder.appending(path: "part.bin"))
        try Data(#"{"files": [{"path": "part.bin", "size": \#(size)}]}"#.utf8).write(to: folder.appending(path: "manifest.json"))
    }

    @Test func `without a model it asks for one and never fetches it`() async {
        let nowhere = Self.empty()
        let engine = ParakeetSpeech(models: nowhere, neighbour: nowhere.appending(path: "other"))
        #expect(await engine.readiness() == .needs("Download the Parakeet model"))
        await #expect(throws: Plain("Download the Parakeet model in Settings first.")) { try await engine.transcribe(URL(filePath: "/a.wav"), hints: []) }
        #expect(!FileManager.default.fileExists(atPath: nowhere.path))
    }

    @Test func `a model another app has is copied, and stays when that app goes`() async throws {
        let models = Self.empty(), other = Self.empty()
        defer { for folder in [models, other] { try? FileManager.default.removeItem(at: folder) } }
        try Self.made(at: other)
        #expect(await ParakeetSpeech(models: models, neighbour: other).readiness() == .ready)
        #expect(FileManager.default.fileExists(atPath: other.appending(path: "part.bin").path))
        try FileManager.default.removeItem(at: other)
        #expect(await ParakeetSpeech(models: models, neighbour: other).readiness() == .ready)
        #expect(try FileManager.default.contentsOfDirectory(atPath: models.path) == [ProModel.name])
    }

    @Test func `half a model doesn't count, here or there`() async throws {
        let models = Self.empty(), other = Self.empty()
        defer { for folder in [models, other] { try? FileManager.default.removeItem(at: folder) } }
        try Self.made(at: other, size: 4)
        try Self.made(at: models.appending(path: ProModel.name), size: 4)
        #expect(await ParakeetSpeech(models: models, neighbour: other).readiness() != .ready)
        try Self.made(at: other)
        #expect(await ParakeetSpeech(models: models, neighbour: other).readiness() == .ready)
    }

    /// The model Rasp has on this Mac, reading speech made with `say -o`, which never plays it: PILL_LIVE=1 swift test
    /// It needs one that's been downloaded in the app. It never downloads or copies one.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PILL_LIVE"] != nil))
    func `it listens, keeps its turns, and lets go of the model`() async throws {
        let engine = ParakeetSpeech(models: Home.folder.appending(path: "Models"), neighbour: Self.empty(), keep: .milliseconds(500))
        try #require(await engine.readiness() == .ready)
        let said = ["Can you ask Zaviora Quenby to send the Trellisk contract to Oswin Tharn before the call with Mirelda Voss?",
                    "So I think we should move it to Thursday at three. Actually, no, Friday at three thirty. It costs about eighteen hundred dollars."]
        let files = try said.map { words in
            let file = URL.temporaryDirectory.appending(path: "parakeet-\(UUID()).wav")
            let say = try Process.run(URL(filePath: "/usr/bin/say"), arguments: ["-v", "Samantha", "-o", file.path, "--file-format=WAVE", "--data-format=LEI16@16000", words])
            say.waitUntilExit()
            return file
        }
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        func timed(_ name: String, _ work: () async throws -> String) async throws {
            let start = ContinuousClock.now, words = try await work()
            print("PROBE", name, start.duration(to: .now), "|", words)
        }
        try await timed("load") { await engine.warmUp(); return "" }
        let names = ["Zaviora Quenby", "Trellisk", "Oswin Tharn", "Mirelda Voss"]
        for hints in [[], names] { for file in files { for _ in 0 ..< 2 { try await timed("hints \(hints.count)") { try await engine.transcribe(file, hints: hints) } } } }
        async let first = engine.transcribe(files[0], hints: names), second = engine.transcribe(files[1], hints: [])
        let both = try await (first, second)
        #expect(both.0.contains("contract") && both.1.contains("Friday"))
        #expect(await engine.isLoaded)
        for _ in 0 ..< 200 where await engine.isLoaded { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await !engine.isLoaded)
        try await timed("load again") { await engine.warmUp(); return "" }
    }
}
