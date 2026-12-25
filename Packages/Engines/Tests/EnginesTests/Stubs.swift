import Foundation
import PillCore
import Synchronization
import Testing
@testable import Engines

/// A pretend server. Each test gets its own host, so tests can run side by side.
struct Stub: Sendable {
    enum Ending: Sendable { case close, drop, hang }
    struct Reply: Sendable {
        var status = 200
        var chunks: [String] = []
        var ending = Ending.close
    }

    let url: URL
    var session: URLSession { StubProtocol.session }

    /// Later requests get the last reply again.
    init(_ replies: Reply...) {
        let host = "\(UUID().uuidString.lowercased()).test"
        url = URL(string: "http://\(host)")!
        StubProtocol.hosts.withLock { $0[host] = (replies, []) }
    }

    init(status: Int = 200, _ chunks: [String], _ ending: Ending = .close) { self.init(Reply(status: status, chunks: chunks, ending: ending)) }

    var requests: [URLRequest] { StubProtocol.hosts.withLock { $0[url.host()!]!.requests } }
    var stopped: Bool { StubProtocol.stopped.withLock { $0.contains(url.host()!) } }
    func body(_ number: Int = 0) -> JSON { (try? JSONSerialization.jsonObject(with: requests[number].httpBody ?? Data()) as? JSON) ?? [:] }
}

final class StubProtocol: URLProtocol {
    static let hosts = Mutex<[String: (replies: [Stub.Reply], requests: [URLRequest])]>([:])
    static let stopped = Mutex<Set<String>>([])
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        // A test that waits for something that never comes should fail soon, not sit out the usual minute.
        configuration.timeoutIntervalForRequest = 5
        return URLSession(configuration: configuration)
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var request = request
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
            request.httpBody = data
        }
        let reply = Self.hosts.withLock { hosts -> Stub.Reply? in
            guard var host = hosts[request.url?.host() ?? ""] else { return nil }
            host.requests.append(request)
            let reply = host.replies.count > 1 ? host.replies.removeFirst() : host.replies.first
            hosts[request.url?.host() ?? ""] = host
            return reply
        }
        guard let reply else { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        // Without a content type, URLSession holds back the first 512 bytes while it guesses.
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        for chunk in reply.chunks { client?.urlProtocol(self, didLoad: Data(chunk.utf8)) }
        switch reply.ending {
        case .close: client?.urlProtocolDidFinishLoading(self)
        case .drop: client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .hang: break
        }
    }

    override func stopLoading() { Self.stopped.withLock { _ = $0.insert(request.url?.host() ?? "") } }
}

/// A pretend AI. Remembers what it was asked.
final class FakeWriter: Writer {
    let info: EngineInfo
    private let reply: @Sendable (WritingRequest) async throws -> String
    private let step: Int
    private let asked = Mutex<[WritingRequest]>([])
    var requests: [WritingRequest] { asked.withLock(\.self) }

    /// Sends its reply `step` characters at a time.
    init(isLocal: Bool = true, step: Int = 7, _ reply: @escaping @Sendable (WritingRequest) async throws -> String) {
        info = EngineInfo(id: "fake", name: "Fake", detail: "", isLocal: isLocal)
        self.reply = reply; self.step = step
    }

    func readiness() async -> Readiness { .ready }
    func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error> {
        asked.withLock { $0.append(request) }
        return streaming { [reply, step] yield in
            var rest = try await reply(request)[...]
            while !rest.isEmpty { yield(String(rest.prefix(step))); rest = rest.dropFirst(step) }
        }
    }
}

func message(_ work: () async throws -> some Any) async -> String? {
    do { _ = try await work(); return nil } catch { return (error as? Plain)?.message ?? "not plain: \(error)" }
}

/// Starts `work`, cancels it once `ready`, and returns how long it took to stop.
func timeToStop(_ work: @escaping @Sendable () async throws -> Void, when ready: () -> Bool) async throws -> Duration {
    let task = Task(operation: work)
    try #require(await eventually(ready), "it never got going")
    let start = ContinuousClock.now
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    return start.duration(to: .now)
}

func eventually(_ check: () -> Bool) async -> Bool {
    for _ in 0 ..< 200 where !check() { try? await Task.sleep(for: .milliseconds(10)) }
    return check()
}
