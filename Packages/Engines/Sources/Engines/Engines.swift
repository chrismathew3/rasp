import Foundation
import PillCore

/// Every engine the app can offer, best first.
public struct Engines: Sendable {
    /// What listens.
    public var transcribers: [any Transcriber]
    /// What tidies dictation. Quick and local first.
    public var cleaners: [any Writer]
    /// What writes notes and answers questions. No key needed first.
    public var writers: [any Writer]

    /// `models` overrides the usual models, by writer id. `more` adds speech engines from other packages, such as Parakeet.
    public init(keys: KeyStore = KeyStore(), models: [String: Models] = [:], locale: Locale = Locale(identifier: "en-US"),
                servers: [LocalServer] = Engines.usualServers, more: [any Transcriber] = []) {
        let cloud: [any Writer] = [
            ClaudeCode(models: models["claude-code"] ?? ClaudeCode.models),
            Claude(models: models["claude"] ?? Claude.models) { try keys.key(for: "claude") },
            OpenAI(models: models["openai"] ?? OpenAI.models) { try keys.key(for: "openai") },
            Gemini(models: models["gemini"] ?? Gemini.models) { try keys.key(for: "gemini") },
        ]
        transcribers = more + [AppleSpeech(locale: locale)]
        // Starting the `claude` command takes too long for something you're waiting to paste.
        cleaners = [AppleIntelligence()] + servers + cloud.dropFirst()
        writers = [cloud[0], AppleIntelligence()] + cloud.dropFirst() + servers
    }

    public static let usualServers = [
        LocalServer(id: "ollama", name: "Ollama", base: LocalServer.ollama),
        LocalServer(id: "lm-studio", name: "LM Studio", base: LocalServer.lmStudio),
    ]
}
