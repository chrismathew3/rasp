import Foundation
import PillCore
import Synchronization
import Testing
@testable import Engines

private let secret = "made-up-key-123"

enum Service: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case claude = "Claude", openAI = "OpenAI", gemini = "Gemini", local = "Ollama"
    var testDescription: String { rawValue }

    func writer(_ stub: Stub, key: String? = secret) -> any Writer {
        switch self {
        case .claude: Claude(key: { key }, base: stub.url, session: stub.session)
        case .openAI: OpenAI(key: { key }, base: stub.url, session: stub.session)
        case .gemini: Gemini(key: { key }, base: stub.url, session: stub.session)
        case .local: LocalServer(id: "ollama", name: "Ollama", base: stub.url, model: "small", key: { key }, session: stub.session)
        }
    }

    func says(_ text: String) -> String {
        switch self {
        case .claude: #"event: content_block_delta\#ndata: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"\#(text)"}}\#n\#n"#
        case .openAI: #"data: {"type":"response.output_text.delta","delta":"\#(text)"}\#n\#n"#
        case .gemini: #"data: {"event_type":"step.delta","index":0,"delta":{"type":"text","text":"\#(text)"}}\#n\#n"#
        case .local: #"data: {"choices":[{"index":0,"delta":{"content":"\#(text)"},"finish_reason":null}]}\#n\#n"#
        }
    }

    var ends: String {
        switch self {
        case .claude: "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n"
        case .openAI: "data: {\"type\":\"response.completed\",\"response\":{\"status\":\"completed\"}}\n\n"
        case .gemini: "data: {\"event_type\":\"interaction.completed\",\"interaction\":{\"status\":\"completed\"}}\n\ndata: [DONE]\n\n"
        case .local: "data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
        }
    }

    var runsOut: String {
        switch self {
        case .claude: "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"max_tokens\"}}\n\n"
        case .openAI: "data: {\"type\":\"response.incomplete\",\"response\":{\"incomplete_details\":{\"reason\":\"max_output_tokens\"}}}\n\n"
        case .gemini: "data: {\"event_type\":\"interaction.completed\",\"interaction\":{\"status\":\"incomplete\"}}\n\n"
        case .local: "data: {\"choices\":[{\"index\":0,\"delta\":{},\"finish_reason\":\"length\"}]}\n\n"
        }
    }

    /// What each one sends back for a bad key. OpenAI's repeats part of the key.
    var badKey: String {
        switch self {
        case .claude: #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        case .openAI, .local: #"{"error":{"message":"Incorrect API key provided: \#(secret).","type":"invalid_request_error","code":"invalid_api_key"}}"#
        case .gemini: #"{"error":{"code":"authentication","message":"API key not valid: \#(secret)"}}"#
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct ServiceTests {
    private let request = WritingRequest(purpose: .notes, instructions: "Be brief.", input: "Some words.")

    @Test(arguments: Service.allCases) func `words arrive in order, even when events are split anywhere`(_ service: Service) async throws {
        let whole = service.says("One\u{2028} ") + service.says("two — ") + service.says("three.") + service.ends
        let stub = Stub(whole.chunked(11))
        var heard: [String] = []
        for try await words in service.writer(stub).write(request) { heard.append(words) }
        #expect(heard == ["One\u{2028} ", "two — ", "three."])
    }

    @Test(arguments: Service.allCases) func `a bad key says so and never shows the key`(_ service: Service) async {
        let stub = Stub(status: 401, [service.badKey])
        let said = await message { try await service.writer(stub).whole(request) }
        #expect(said == "\(service.rawValue) didn’t accept your API key. Check it in Settings.")
    }

    @Test(arguments: Service.allCases) func `too many requests asks for patience`(_ service: Service) async {
        let stub = Stub(status: 429, [#"{"error":{"type":"rate_limit_error","code":"rate_limit_exceeded","message":"slow down"}}"#])
        #expect(await message { try await service.writer(stub).whole(request) }?.contains("Wait a minute") == true)
    }

    @Test(arguments: Service.allCases) func `a stream that stops early is an error, not a short answer`(_ service: Service) async {
        for ending in [Stub.Ending.close, .drop] {
            let stub = Stub([service.says("Half a sent")], ending)
            #expect(await message { try await service.writer(stub).whole(request) } == "The connection to \(service.rawValue) dropped before it finished. Try again.")
        }
    }

    @Test(arguments: Service.allCases) func `running out of room is an error`(_ service: Service) async {
        let stub = Stub([service.says("Half"), service.runsOut])
        #expect(await message { try await service.writer(stub).whole(request) }?.contains("ran out of room") == true)
    }

    @Test(arguments: Service.allCases) func `cancelling closes the connection`(_ service: Service) async throws {
        let stub = Stub([service.says("Hello")], .hang), writer = service.writer(stub), heard = Mutex("")
        let time = try await timeToStop({ [request] in
            for try await words in writer.write(request) { heard.withLock { $0 += words } }
            try Task.checkCancellation()
        }, when: { heard.withLock { $0 == "Hello" } })
        #expect(time < .seconds(1))
        #expect(await eventually { stub.stopped })
    }

    @Test(arguments: [Service.claude, .openAI, .gemini]) func `no key means no request`(_ service: Service) async {
        let stub = Stub([])
        #expect(await message { try await service.writer(stub, key: nil).whole(request) } == "Add your \(service.rawValue) API key in Settings.")
        #expect(stub.requests.isEmpty)
        #expect(await service.writer(stub, key: nil).readiness() != .ready)
        #expect(await service.writer(stub).readiness() == .ready)
    }

    @Test func `claude gets the right request for each job`() async throws {
        let stub = Stub([Service.claude.ends])
        _ = try await Service.claude.writer(stub).whole(request)
        _ = try await Service.claude.writer(stub).whole(WritingRequest(purpose: .cleanup, instructions: "Tidy.", input: "um hi", longest: 300))

        #expect(stub.requests[0].url?.path() == "/v1/messages")
        #expect(stub.requests[0].value(forHTTPHeaderField: "x-api-key") == secret)
        #expect(stub.requests[0].value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        let notes = stub.body(0), cleanup = stub.body(1)
        #expect(notes["model"] as? String == "claude-sonnet-5-6")
        #expect(notes["system"] as? String == "Be brief.")
        #expect((notes["messages"] as? [JSON])?.first?["content"] as? String == "Some words.")
        #expect(notes["output_config", "effort"] as? String == "medium")
        #expect(notes["thinking"] == nil)
        #expect(cleanup["model"] as? String == "claude-haiku-5-5")
        #expect(cleanup["thinking", "type"] as? String == "disabled")
        #expect(cleanup["max_tokens"] as? Int == 300)
        // Haiku rejects fallbacks.
        #expect(cleanup["fallbacks"] == nil)
        #expect(stub.requests[1].value(forHTTPHeaderField: "anthropic-beta") == nil)
    }

    @Test(arguments: [Service.openAI, .gemini]) func `openai and google are told not to keep the words`(_ service: Service) async throws {
        let stub = Stub([service.ends])
        _ = try await service.writer(stub).whole(request)
        #expect(stub.body()["store"] as? Bool == false)
        #expect(stub.body()["input"] as? String == "Some words.")
        #expect(stub.requests[0].url?.absoluteString.contains(secret) == false)
    }

    @Test func `errors that arrive mid-stream are understood`() async {
        let stub = Stub([Service.claude.says("Hi"), "data: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}\n\n"])
        #expect(await message { try await Service.claude.writer(stub).whole(request) } == "Claude is having trouble right now. Try again in a moment.")
    }

    @Test(arguments: [
        (400, "invalid_request_error", "Your credit balance is too low", Trouble.noCredit), (429, "credit_balance_exhausted", "", .noCredit),
        (400, "invalid_request_error", "prompt is too long: 9 tokens > 8", .tooLong), (404, "not_found_error", "", .noModel),
        (529, "overloaded_error", "", .busy), (403, "permission_error", "", .badKey), (400, "invalid_request_error", "effort", .refused(400)),
    ]) func `each error becomes the right advice`(status: Int, code: String, text: String, trouble: Trouble) {
        #expect(Trouble(status: status, code: code, message: text) == trouble)
    }

    @Test func `a local server lists its models and skips cloud ones`() async throws {
        let list = Stub.Reply(chunks: [#"{"data":[{"id":"big:120b-cloud"},{"id":"nomic-embed-text"},{"id":"small:4b"}]}"#])
        let stub = Stub(list, list, Stub.Reply(chunks: [Service.local.says("Hi"), Service.local.ends]))
        let server = LocalServer(id: "x", name: "Ollama", base: stub.url, model: nil, session: stub.session)
        #expect(try await server.models() == ["big:120b-cloud", "nomic-embed-text", "small:4b"])
        #expect(try await server.whole(request) == "Hi")
        #expect(stub.body(2)["model"] as? String == "small:4b")
    }

    @Test func `a local server only claims to be local when it is`() {
        func local(_ url: String, _ model: String? = nil) -> Bool { LocalServer(id: "x", name: "X", base: URL(string: url)!, model: model).info.isLocal }
        #expect(local("http://127.0.0.1:11434"))
        #expect(local("http://localhost:1234", "small"))
        #expect(!local("http://127.0.0.1:11434", "big:120b-cloud"))
        #expect(!local("http://192.168.1.9:11434"))
    }

    @Test func `a server that is off says to open it`() async {
        let server = LocalServer(id: "x", name: "Ollama", base: URL(string: "http://127.0.0.1:9")!)
        #expect(await server.readiness() == .needs("Ollama isn’t running. Open it, then try again."))
    }
}

extension String {
    func chunked(_ size: Int) -> [String] {
        stride(from: 0, to: unicodeScalars.count, by: size).map { String(String.UnicodeScalarView(unicodeScalars.dropFirst($0).prefix(size))) }
    }
}
