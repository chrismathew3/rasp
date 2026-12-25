import Foundation
import PillCore

/// Any server that speaks OpenAI's chat format, such as Ollama or LM Studio on this Mac.
public struct LocalServer: Writer {
    public static let ollama = URL(string: "http://127.0.0.1:11434")!
    public static let lmStudio = URL(string: "http://127.0.0.1:1234")!

    public let info: EngineInfo
    private let base: URL
    private let model: String?
    private let key: KeyLookup?
    private let session: URLSession
    private var onThisMac: Bool { Self.isThisMac(base) }

    /// Leave `model` out to use the first one the server has.
    public init(id: String, name: String, base: URL, model: String? = nil, key: KeyLookup? = nil) {
        self.init(id: id, name: name, base: base, model: model, key: key, session: Wire.session)
    }

    init(id: String, name: String, base: URL, model: String?, key: KeyLookup? = nil, session: URLSession) {
        self.base = base; self.model = model; self.key = key; self.session = session
        let away = model.map(Self.isElsewhere) ?? false, here = Self.isThisMac(base) && !away
        info = EngineInfo(id: id, name: name, detail: here ? "Runs a model on this Mac. Nothing leaves it."
            : away ? "“\(model ?? "")” runs in the cloud, so \(name) sends your words there."
            : "Sends your words to \(base.host() ?? "another computer").", isLocal: here)
    }

    /// The models the server has, by the names it uses.
    public func models() async throws -> [String] {
        var request = URLRequest(url: base.appending(path: "v1/models"), timeoutInterval: 3)
        if let key = try key?() { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let wire = Wire(name: info.name, model: "", session: session, onThisMac: onThisMac)
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0, body = try? JSONSerialization.jsonObject(with: data) as? JSON
            guard status == 200 else { throw wire.plain(Wire.trouble(status, in: body ?? [:])) }
            return (body?["data"] as? [JSON] ?? []).compactMap { $0["id"] as? String }
        } catch let error as URLError {
            throw error.code == .cancelled ? CancellationError() as any Error : wire.plain(Trouble(error))
        }
    }

    public func readiness() async -> Readiness {
        do {
            _ = try await chosen()
            return .ready
        } catch { return .needs(error.localizedDescription) }
    }

    private func chosen() async throws -> String {
        let all = try await models()
        if let model {
            guard all.contains(model) else { throw Plain("\(info.name) doesn’t have the model “\(model)”. Pick another in Settings.") }
            return model
        }
        // Ollama lists cloud models beside the ones on this Mac. Those are only used when someone picks one.
        guard let first = all.first(where: { !Self.isElsewhere($0) && !$0.contains("embed") }) else {
            throw Plain("\(info.name) has no model yet. Add one there, then try again.")
        }
        return first
    }

    public func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error> {
        streaming { yield in
            var model = model ?? ""
            if model.isEmpty { model = try await chosen() }
            let wire = Wire(name: info.name, model: model, session: session, onThisMac: onThisMac)
            var headers: [String: String] = [:]
            if let key = try key?() { headers["Authorization"] = "Bearer \(key)" }
            let body: JSON = [
                "model": model, "stream": true, "max_tokens": request.longest,
                "messages": [["role": "system", "content": request.instructions], ["role": "user", "content": request.input]],
            ]
            try await wire.send(Wire.post(base.appending(path: "v1/chat/completions"), headers, body), to: yield) { event in
                if event["error"] != nil { throw Wire.trouble(in: event) }
                let choice = (event["choices"] as? [JSON])?.first ?? [:]
                switch choice["finish_reason"] as? String {
                case "length": throw Trouble.outOfRoom
                case "content_filter": throw Trouble.declined
                default: return (choice["delta", "content"] as? String).map(Wire.Piece.words) ?? .nothing
                }
            }
        }
    }

    private static func isThisMac(_ url: URL) -> Bool { ["127.0.0.1", "localhost", "::1", "[::1]"].contains(url.host() ?? "") }
    /// Ollama's cloud models end in "cloud", as in `name:120b-cloud`.
    private static func isElsewhere(_ model: String) -> Bool { model.hasSuffix("cloud") }
}
