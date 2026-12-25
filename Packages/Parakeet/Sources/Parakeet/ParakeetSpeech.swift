import FluidAudio
import Foundation
import PillCore

/// NVIDIA's Parakeet speech model, run on this Mac by FluidAudio.
///
/// Two kinds work. V3 is the one that gets downloaded. Fluid Parakeet Pro is a finer tuning of it that comes with another
/// app, FluidVoice. Someone moving over from that app may have it already, and then there's nothing to download. Both are CC-BY-4.0.
public actor ParakeetSpeech: Transcriber {
    static let mostHints = 100

    public nonisolated let info = EngineInfo(id: "parakeet", name: "Parakeet", detail: "Quick and accurate. Nothing leaves this Mac.", isLocal: true)
    private let v3: URL, pro: URL, neighbour: URL
    private let keep: Duration
    private var manager: AsrManager?
    private var loading: Task<AsrManager, any Error>?
    private var release: Task<Void, any Error>?
    private var line: Task<Void, Never>?

    /// The models live in this app's own folder, so other apps can come and go. Most Macs never had the neighbour's.
    public init() {
        self.init(models: Home.folder.appending(path: "Models"), neighbour: .applicationSupportDirectory.appending(path: "FluidAudio/Models/\(ProModel.name)"))
    }

    /// Loading takes a few seconds and a loaded model costs under 100 MB, so it's let go only after `keep` without use.
    init(models: URL, neighbour: URL, keep: Duration = .seconds(3600)) {
        v3 = models.appending(path: AsrModels.defaultCacheDirectory(for: .v3).lastPathComponent)
        pro = models.appending(path: ProModel.name)
        self.neighbour = neighbour; self.keep = keep
    }

    /// Whether there's a model to use, without copying anything.
    public var isHere: Bool { hasModel || ProModel.isWhole(at: neighbour) }
    private var hasModel: Bool { ProModel.isWhole(at: pro) || AsrModels.modelsExist(at: v3, version: .v3) }

    public func readiness() async -> Readiness {
        if hasModel { return .ready }
        // A copy on the same disk shares its space with the original and takes no time.
        if ProModel.isWhole(at: neighbour), (try? ProModel.copy(from: neighbour, to: pro)) != nil { return .ready }
        return .needs("Download the Parakeet model")
    }

    /// Fetches the model from Hugging Face, a few hundred MB. Only call this when the person presses a button that says so.
    public func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        do { try await AsrModels.download(to: v3, version: .v3) { progress($0.fractionCompleted) } }
        catch is CancellationError { throw CancellationError() }
        catch { throw Plain("The Parakeet model didn’t finish downloading. Check your connection and free space, then try again.") }
    }

    /// Call this when the app opens, and again while the person is still talking.
    public func warmUp() async {
        release?.cancel()
        _ = try? await ready()
        releaseLater()
    }

    /// The very first time, macOS prepares the model for this Mac, which can take a minute. False when that's still going on.
    public func isLoaded(within patience: Duration) async -> Bool {
        let end = ContinuousClock.now + patience
        while manager == nil, .now < end { try? await Task.sleep(for: .milliseconds(40)) }
        return manager != nil
    }

    /// One at a time and in order. The model has one list of hints, and a dictation can come in while a meeting is being read.
    public func transcribe(_ recording: URL, hints: [String]) async throws -> String {
        let ahead = line
        let turn = Task {
            await ahead?.value
            try Task.checkCancellation()
            return try await hear(recording, hints: hints)
        }
        line = Task { _ = await turn.result }
        return try await withTaskCancellationHandler { try await turn.value } onCancel: { turn.cancel() }
    }

    private func hear(_ recording: URL, hints: [String]) async throws -> String {
        release?.cancel()
        defer { releaseLater() }
        let manager = try await ready()
        // Leans towards these words while it listens. Needs no extra model.
        await manager.setCustomVocabulary(hints.prefix(Self.mostHints).map { CustomVocabularyTerm(text: $0) })
        do {
            var state = try TdtDecoderState()
            let heard = try await manager.transcribe(recording, decoderState: &state).text
            try Task.checkCancellation()
            return heard.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch ASRError.invalidAudioData {
            // Too short to hold a word.
            return ""
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Plain("Parakeet couldn’t read the recording.")
        }
    }

    /// Loads off to the side, so asking whether it's loaded never waits for it.
    private func ready() async throws -> AsrManager {
        if let manager { return manager }
        let task = loading ?? Task.detached(priority: .userInitiated) { [pro, v3] in
            // `loadLocal` only reads the folder. FluidAudio's other ways to load can start a download by themselves.
            AsrManager(models: try ProModel.isWhole(at: pro) ? ProModel.load(from: pro) : AsrModels.loadLocal(from: v3, version: .v3))
        }
        loading = task
        defer { loading = nil }
        do {
            let fresh = try await task.value
            manager = fresh
            return fresh
        } catch { throw Plain("Download the Parakeet model in Settings first.") }
    }

    private func releaseLater() {
        release = Task {
            try await Task.sleep(for: keep)
            manager = nil
        }
    }

    var isLoaded: Bool { manager != nil }
}
