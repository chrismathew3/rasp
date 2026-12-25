import Foundation
import PillCore

/// Gemini, over Google's Interactions API, with your own key.
public struct Gemini: Writer {
    public static let models = Models(cleanup: "gemini-helium", notes: "gemini-helium")

    public let info = EngineInfo(id: "gemini", name: "Gemini",
                                 detail: "Sends your words to Google with your own API key. On Google’s free plan, Google may use them to improve its products.", isLocal: false)
    private let models: Models
    private let key: KeyLookup
    private let base: URL
    private let session: URLSession

    public init(models: Models = Gemini.models, key: @escaping KeyLookup) {
        self.init(models: models, key: key, base: URL(string: "https://generativelanguage.googleapis.com")!)
    }

    init(models: Models = Gemini.models, key: @escaping KeyLookup, base: URL, session: URLSession = Wire.session) {
        self.models = models; self.key = key; self.base = base; self.session = session
    }

    public func readiness() async -> Readiness { Wire.readiness(key, for: info.name) }

    public func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error> {
        let model = models.pick(for: request.purpose), wire = Wire(name: info.name, model: model, session: session)
        return streaming { [key, base] yield in
            let quick = request.purpose == .cleanup
            var settings: JSON = ["max_output_tokens": request.longest + (quick ? 1000 : 8000)]
            if model == Self.models.notes { settings["thinking_level"] = quick ? "minimal" : "medium" }
            let body: JSON = [
                "model": model, "system_instruction": request.instructions, "input": request.input, "stream": true,
                // Without this Google keeps the words for weeks.
                "store": false,
                "generation_config": settings,
            ]
            let headers = ["x-goog-api-key": try Wire.required(key, for: wire.name), "Api-Revision": "2026-05-20"]
            let url = base.appending(path: "v1beta/interactions").appending(queryItems: [URLQueryItem(name: "alt", value: "sse")])
            try await wire.send(Wire.post(url, headers, body), to: yield) { event in
                switch event["event_type"] as? String {
                case "step.delta":
                    return event["delta", "type"] as? String == "text" ? .words(event["delta", "text"] as? String ?? "") : .nothing
                case "interaction.completed":
                    switch event["interaction", "status"] as? String {
                    case "completed": return .done
                    case "incomplete": throw Trouble.outOfRoom
                    default: throw Trouble.busy
                    }
                case "error": throw Wire.trouble(in: event)
                default: return .nothing
                }
            }
        }
    }
}
