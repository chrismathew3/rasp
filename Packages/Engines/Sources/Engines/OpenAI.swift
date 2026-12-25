import Foundation
import PillCore

/// OpenAI, over its Responses API, with your own key.
public struct OpenAI: Writer {
    public static let models = Models(cleanup: "gpt-6-luna", notes: "gpt-6.2-sol")

    public let info = EngineInfo(id: "openai", name: "OpenAI", detail: "Sends your words to OpenAI with your own API key.", isLocal: false)
    private let models: Models
    private let key: KeyLookup
    private let base: URL
    private let session: URLSession

    public init(models: Models = OpenAI.models, key: @escaping KeyLookup) {
        self.init(models: models, key: key, base: URL(string: "https://api.openai.com")!)
    }

    init(models: Models = OpenAI.models, key: @escaping KeyLookup, base: URL, session: URLSession = Wire.session) {
        self.models = models; self.key = key; self.base = base; self.session = session
    }

    public func readiness() async -> Readiness { Wire.readiness(key, for: info.name) }

    public func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error> {
        let model = models.pick(for: request.purpose), wire = Wire(name: info.name, model: model, session: session)
        return streaming { [key, base] yield in
            let quick = request.purpose == .cleanup
            var body: JSON = [
                "model": model, "instructions": request.instructions, "input": request.input, "stream": true,
                // Without this OpenAI keeps the words for at least 30 days.
                "store": false,
                "max_output_tokens": request.longest + (quick ? 0 : 8000),
            ]
            if model.hasPrefix("gpt-6") { body["reasoning"] = ["effort": !quick ? "medium" : model == Self.models.cleanup ? "none" : "low"] }
            let headers = ["Authorization": "Bearer " + (try Wire.required(key, for: wire.name))]
            try await wire.send(Wire.post(base.appending(path: "v1/responses"), headers, body), to: yield) { event in
                switch event["type"] as? String {
                case "response.output_text.delta": return .words(event["delta"] as? String ?? "")
                case "response.refusal.delta": throw Trouble.declined
                case "response.incomplete":
                    throw event["response", "incomplete_details", "reason"] as? String == "content_filter" ? Trouble.declined : .outOfRoom
                case "response.failed": throw Wire.trouble(in: event["response"] as? JSON ?? [:])
                case "error": throw Wire.trouble(in: event)
                case "response.completed": return .done
                default: return .nothing
                }
            }
        }
    }
}
