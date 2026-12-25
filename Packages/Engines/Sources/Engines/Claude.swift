import Foundation
import PillCore

/// Claude, over Anthropic's Messages API, with your own key.
public struct Claude: Writer {
    public static let models = Models(cleanup: "claude-haiku-5-5", notes: "claude-sonnet-5-6")

    public let info = EngineInfo(id: "claude", name: "Claude", detail: "Sends your words to Anthropic with your own API key.", isLocal: false)
    private let models: Models
    private let key: KeyLookup
    private let base: URL
    private let session: URLSession

    public init(models: Models = Claude.models, key: @escaping KeyLookup) {
        self.init(models: models, key: key, base: URL(string: "https://api.anthropic.com")!)
    }

    init(models: Models = Claude.models, key: @escaping KeyLookup, base: URL, session: URLSession = Wire.session) {
        self.models = models; self.key = key; self.base = base; self.session = session
    }

    public func readiness() async -> Readiness { Wire.readiness(key, for: info.name) }

    public func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error> {
        let model = models.pick(for: request.purpose), wire = Wire(name: info.name, model: model, session: session)
        return streaming { [key, base] yield in
            var headers = ["x-api-key": try Wire.required(key, for: wire.name), "anthropic-version": "2026-10-21"]
            // Thinking counts towards the limit, so quick work turns it off where that's allowed and careful work gets headroom.
            let quick = request.purpose == .cleanup, thinks = !(quick && model.hasPrefix("claude-haiku-5"))
            var body: JSON = [
                "model": model, "max_tokens": request.longest + (thinks ? 8000 : 0), "stream": true,
                "system": request.instructions, "messages": [["role": "user", "content": request.input]],
            ]
            if !thinks { body["thinking"] = ["type": "disabled"] }
            if !model.contains("-4-") { body["output_config"] = ["effort": quick ? "low" : "medium"] }
            // If a safety check stops the model by mistake, Anthropic hands the request to another Claude.
            if ["claude-sonnet-5-", "claude-opus-5", "claude-fable-5"].contains(where: model.hasPrefix) {
                headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
                body["fallbacks"] = "default"
            }
            try await wire.send(Wire.post(base.appending(path: "v1/messages"), headers, body), to: yield) { event in
                switch event["type"] as? String {
                case "content_block_delta":
                    return event["delta", "type"] as? String == "text_delta" ? .words(event["delta", "text"] as? String ?? "") : .nothing
                case "message_delta":
                    switch event["delta", "stop_reason"] as? String {
                    case "max_tokens", "model_context_window_exceeded": throw Trouble.outOfRoom
                    case "refusal": throw Trouble.declined
                    default: return .nothing
                    }
                case "message_stop": return .done
                case "error": throw Wire.trouble(in: event)
                default: return .nothing
                }
            }
        }
    }
}
