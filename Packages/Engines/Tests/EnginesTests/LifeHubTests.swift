import Foundation
@testable import Engines
import PillCore
import Testing

struct LifeHubTests {
    static let key = "hos_" + String(repeating: "a", count: 43)
    static let yes = #"{"ok":true,"written":1}"#

    private func hub(_ stub: Stub) -> LifeHub { LifeHub(address: stub.url, key: Self.key, session: stub.session) }
    private func problem(_ work: () async throws -> Void) async -> LifeHub.Problem? {
        do { try await work(); return nil } catch { return error as? LifeHub.Problem }
    }

    @Test func `the pasted line becomes an address and a key`() throws {
        let hub = try #require(LifeHub(line: "  https://life.example/#\(Self.key)\n"))
        #expect(hub.address.absoluteString == "https://life.example" && hub.key == Self.key)
        #expect(LifeHub(line: "http://127.0.0.1:3107/#\(Self.key)")?.address.port == 3107)
        #expect(LifeHub(line: "https://life.example/settings?x=1#\(Self.key)")?.address.absoluteString == "https://life.example")
    }

    @Test(arguments: ["", "hello", key, "https://life.example", "https://life.example/#", "https://life.example/#hos_short", "http://life.example/#\(key)",
                      "ftp://life.example/#\(key)", "https://me:secret@life.example/#\(key)", "https://life.example/#\(key) and more"])
    func `anything else isn't taken`(_ line: String) { #expect(LifeHub(line: line) == nil) }

    @Test func `a meeting goes whole, in the shape a hub reads`() async throws {
        let stub = Stub([Self.yes]), start = Date(timeIntervalSince1970: 1_790_000_000.5)
        let meeting = Meeting(title: "Garden plans", start: start, end: start.addingTimeInterval(60), people: [Person(name: "Rosa", email: "rosa@garden.example")],
                              jotted: "- fig", notes: "## Decided", writer: "Claude", origin: .wispr)
        let lines = [Line(meetingID: meeting.id, voice: .me, start: 0, end: 1.23456, text: "Where?"),
                     Line(meetingID: meeting.id, voice: .other(number: 1, name: "Rosa"), start: -3, end: .infinity, text: "South wall.")]
        try await hub(stub).send(meeting, lines, isPhone: false, stamp: start.addingTimeInterval(90))

        let request = try #require(stub.requests.first), body = stub.body()
        #expect(request.httpMethod == "POST" && request.url?.path() == "/api/ingest/meetings")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.key)")
        #expect(body["version"] as? Int == 1 && body["device"] as? String == "fluid-pill")
        let sent = try #require((body["meetings"] as? [JSON])?.first)
        #expect(sent["id"] as? String == meeting.id.uuidString.lowercased())
        #expect(sent["kind"] as? String == "meeting" && sent["origin"] as? String == "wispr-flow" && sent["writer"] as? String == "Claude")
        #expect(sent["startedAt"] as? String == "2026-09-21T14:13:20.500Z")
        #expect(sent["changedAt"] as? String == "2026-09-21T14:14:50.500Z")
        let said = try #require(sent["transcript"] as? [JSON])
        #expect(said[0]["me"] as? Bool == true && said[0]["end"] as? Double == 1.23 && said[0]["name"] == nil)
        #expect(said[1]["voice"] as? Int == 1 && said[1]["name"] as? String == "Rosa" && said[1]["start"] as? Double == 0 && said[1]["end"] as? Double == 0)
    }

    @Test func `what's too long is cut to fit, never through a character`() async throws {
        let stub = Stub([Self.yes])
        // Each of these counts as two in JavaScript, and the first letter puts them out of step.
        let meeting = Meeting(title: "a" + String(repeating: "🌿", count: 400), end: .now)
        try await hub(stub).send(meeting, [], isPhone: true, stamp: .now)
        let sent = try #require((stub.body()["meetings"] as? [JSON])?.first), title = try #require(sent["title"] as? String)
        #expect(title.utf16.count == 499 && title.last == "🌿" && sent["kind"] as? String == "phone")
    }

    @Test func `checking and removing ask for one thing each`() async throws {
        let stub = Stub([Self.yes]), id = UUID()
        try await hub(stub).check()
        try await hub(stub).remove(id)
        #expect(stub.requests.map(\.httpMethod) == ["GET", "DELETE"])
        #expect(stub.requests[1].url?.path() == "/api/ingest/meetings/\(id.uuidString.lowercased())")
    }

    @Test(arguments: [(401, LifeHub.Problem.badKey), (403, .badKey), (400, .declined), (413, .declined), (429, .tooMany(nil)), (302, .unreachable), (404, .unreachable), (500, .unreachable)])
    func `each refusal says what kind it is`(_ status: Int, _ expected: LifeHub.Problem) async {
        let stub = Stub(status: status, ["{}"])
        #expect(await problem { try await hub(stub).check() } == expected)
    }

    @Test func `a page that isn't a hub doesn't count as a yes`() async {
        let page = Stub(["<html>Sign in to the Wi-Fi</html>"]), cut = Stub([Self.yes], .drop)
        #expect(await problem { try await hub(page).check() } == .unreachable)
        #expect(await problem { try await hub(cut).check() } == .unreachable)
    }
}
