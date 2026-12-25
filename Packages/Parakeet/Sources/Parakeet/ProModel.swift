import CoreML
import FluidAudio
import Foundation

/// Fluid Parakeet Pro: Parakeet TDT 0.6B v3 with one more block, tuned by the makers of FluidVoice. CC-BY-4.0.
/// FluidAudio can run it but has no loader for it, because its last part goes by an older name.
enum ProModel {
    static let name = "fluid-parakeet-pro-coreml"

    private struct Manifest: Decodable {
        struct File: Decodable { var path: String, size: Int }
        var files: [File]
    }

    /// The folder says what should be in it, so a copy or a download that was cut off never counts.
    static func isWhole(at folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appending(path: "manifest.json")), let manifest = try? JSONDecoder().decode(Manifest.self, from: data), !manifest.files.isEmpty else { return false }
        return manifest.files.allSatisfy { (try? FileManager.default.attributesOfItem(atPath: folder.appending(path: $0.path).path)[.size] as? Int) == $0.size }
    }

    /// Appears all at once or not at all.
    static func copy(from: URL, to: URL) throws {
        let files = FileManager.default, half = to.deletingLastPathComponent().appending(path: ".\(UUID())")
        try files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: half) }
        try files.copyItem(at: from, to: half)
        if files.fileExists(atPath: to.path) { try files.removeItem(at: to) }
        try files.moveItem(at: half, to: to)
    }

    static func load(from folder: URL) throws -> AsrModels {
        func part(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
            let settings = MLModelConfiguration()
            settings.computeUnits = units
            return try MLModel(contentsOf: folder.appending(path: "\(name).mlmodelc"), configuration: settings)
        }
        let words = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: "parakeet_vocab.json")))
        return AsrModels(
            encoder: try part("Encoder", .cpuAndNeuralEngine), preprocessor: try part("Preprocessor", .cpuOnly),
            decoder: try part("Decoder", .cpuAndNeuralEngine), joint: try part("JointDecision", .cpuAndNeuralEngine),
            configuration: AsrModels.defaultConfiguration(), vocabulary: Dictionary(uniqueKeysWithValues: words.compactMap { key, word in Int(key).map { ($0, word) } }),
            version: .ultra)
    }
}
