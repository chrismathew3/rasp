import Foundation
import PillCore

/// The person's own database, where the meetings they keep also go. Any server that speaks the same small language will do: one address to
/// add a meeting or replace it, one to remove it, and a key that can do only that. docs/HUB.md has all of it.
public struct LifeHub: Sendable {
    public let address: URL
    public let key: String
    private let session: URLSession

    public enum Problem: Error, Hashable, Sendable {
        /// The key was revoked, or was never right.
        case badKey
        /// It won't have this meeting. Others may be fine.
        case declined
        /// Too much at once. It may say how many seconds to wait.
        case tooMany(Double?)
        case unreachable
    }

    public init(address: URL, key: String, session: URLSession? = nil) {
        self.address = address; self.key = key; self.session = session ?? Wire.session
    }

    /// Reads the one line the database shows: its address with the key after the #. A key only travels encrypted, or to this Mac itself.
    public init?(line: String, session: URLSession? = nil) {
        guard let parts = URLComponents(string: line.trimmingCharacters(in: .whitespacesAndNewlines)), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.scheme == "https" || parts.scheme == "http" && ["localhost", "127.0.0.1"].contains(host),
              let key = parts.fragment, key.wholeMatch(of: /hos_[A-Za-z0-9_\-]{20,200}/) != nil else { return nil }
        var only = URLComponents()
        (only.scheme, only.host, only.port) = (parts.scheme, host, parts.port)
        guard let address = only.url else { return nil }
        self.init(address: address, key: key, session: session)
    }

    /// Asks whether the key works, and nothing else.
    public func check() async throws { _ = try await ask("GET", "meetings") }

    /// Adds the meeting, or replaces it if it's there. `notes` and `jotted` go as they are, so take out anything that's only for this app first.
    public func send(_ meeting: Meeting, _ lines: [Line], isPhone: Bool, stamp: Date) async throws {
        let batch = Batch(meetings: [Record(meeting, lines, isPhone: isPhone, stamp: stamp)])
        _ = try await ask("POST", "meetings", try JSONEncoder().encode(batch))
    }

    /// Fine if it was never there.
    public func remove(_ id: UUID) async throws { _ = try await ask("DELETE", "meetings/\(id.uuidString.lowercased())") }

    private func ask(_ method: String, _ path: String, _ body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: address.appending(path: "api/ingest").appending(path: path), timeoutInterval: 60)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: StayPut()) }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch is URLError { throw Problem.unreachable }
        guard let response = response as? HTTPURLResponse else { throw Problem.unreachable }
        switch response.statusCode {
        case 200:
            // A sign-in page or a café's Wi-Fi can also answer 200. Only the right one says this.
            guard (try? JSONDecoder().decode(Answer.self, from: data))?.ok == true else { throw Problem.unreachable }
            return data
        case 401, 403: throw Problem.badKey
        case 400, 413, 422: throw Problem.declined
        case 429: throw Problem.tooMany(response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
        default: throw Problem.unreachable
        }
    }

    private struct Answer: Decodable { var ok: Bool }

    /// The key and the words go to the address that was pasted and nowhere it points to.
    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest) async -> URLRequest? { nil }
    }
}

/// How a meeting is written down for the hub, limits included. "fluid-pill" is this app's first name. It stays, or meetings that were sent
/// before would no longer match.
private struct Batch: Encodable {
    var version = 1, device = "fluid-pill"
    var meetings: [Record]
}

private struct Record: Encodable {
    struct Who: Encodable { var name: String, email: String? }
    struct Said: Encodable {
        var me: Bool, name: String? = nil, voice: Int? = nil
        var start: Double, end: Double, text: String
    }
    var id: String, kind: String, origin: String, title: String, startedAt: String, endedAt: String?, people: [Who]
    var notes: String?, writer: String?, jotted: String, transcript: [Said], changedAt: String

    init(_ meeting: Meeting, _ lines: [Line], isPhone: Bool, stamp: Date) {
        id = meeting.id.uuidString.lowercased()
        kind = isPhone ? "phone" : "meeting"
        origin = switch meeting.origin { case .here: "fluid-pill"; case .wispr: "wispr-flow"; case .granola: "granola" }
        title = meeting.title.cut(500)
        startedAt = Self.moment(meeting.start)
        endedAt = meeting.end.map(Self.moment)
        people = meeting.people.prefix(500).map { Who(name: $0.name.cut(200), email: $0.email?.cut(320)) }
        notes = meeting.notes?.cut(200_000)
        writer = meeting.writer?.cut(100)
        jotted = meeting.jotted.cut(200_000)
        transcript = lines.prefix(20_000).map { line in
            var said = Said(me: true, start: Self.seconds(line.start), end: Self.seconds(line.end), text: line.text.cut(20_000))
            if case .other(let number, let name) = line.voice { (said.me, said.voice, said.name) = (false, number.map { min(max($0, 0), 999) }, name?.cut(200)) }
            return said
        }
        changedAt = Self.moment(stamp)
    }

    private static func moment(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    /// To a hundredth, which is finer than anyone speaks.
    private static func seconds(_ value: Double) -> Double { value.isFinite ? (min(max(value, 0), 7 * 86_400) * 100).rounded() / 100 : 0 }
}

private extension String {
    /// Counted the way JavaScript counts, since that's who checks it.
    func cut(_ most: Int) -> String {
        guard utf16.count > most else { return self }
        var end = utf16.index(startIndex, offsetBy: most)
        while end.samePosition(in: self) == nil { end = utf16.index(before: end) }
        return String(self[..<end])
    }
}
