import Foundation
@testable import LibraryStore
import PillCore
import Testing

/// Every meeting here is made up.
struct OutboxTests {
    let folder: Folder, library: SQLiteLibrary
    init() throws { folder = try Folder(); library = try SQLiteLibrary(at: folder.file) }

    func meeting(_ title: String, start: Date = .now, ended: Bool = true) -> Meeting {
        Meeting(title: title, start: start, end: ended ? start.addingTimeInterval(60) : nil)
    }
    func line(_ text: String, in meeting: Meeting) -> Line { Line(meetingID: meeting.id, voice: .me, start: 1, end: 2, text: text) }
    /// Does everything that's due and says what it was.
    func sendAll() async throws -> [String] {
        var done: [String] = []
        while let errand = try await library.nextErrand() {
            if case .send(let meeting, let lines) = errand.job { done.append(([meeting.title] + lines.map(\.text)).joined(separator: "/")) } else { done.append("remove") }
            try await library.finished(errand)
        }
        return done
    }

    @Test func `the newest goes first, with its transcript, and only once`() async throws {
        let old = meeting("Old", start: .now.addingTimeInterval(-9000)), new = meeting("New")
        try await library.save(old)
        try await library.save(new)
        try await library.setLines([line("Hello", in: new)], of: new.id)
        #expect(try await library.errands() == (0, 2))
        #expect(try await sendAll() == ["New/Hello", "Old"])
        #expect(try await library.errands() == (2, 0))
        #expect(try await library.nextErrand() == nil)
    }

    @Test func `a meeting waits until it has ended`() async throws {
        var one = meeting("Going", ended: false)
        try await library.save(one)
        try await library.append(line("First", in: one))
        #expect(try await library.errands() == (0, 0))
        #expect(try await library.nextErrand() == nil)
        one.end = .now
        try await library.save(one)
        #expect(try await sendAll() == ["Going/First"])
        // Carried on after it was sent: it waits again.
        one.end = nil
        try await library.save(one)
        #expect(try await library.nextErrand() == nil)
    }

    @Test func `every kind of change is noticed, and saving the same thing isn't one`() async throws {
        var one = meeting("One")
        try await library.save(one)
        #expect(try await sendAll().count == 1)
        try await library.save(one)
        #expect(try await sendAll().isEmpty)
        one.title = "Two"; try await library.save(one)
        #expect(try await sendAll() == ["Two"])
        one.jotted = "typed"; try await library.save(one)
        #expect(try await sendAll().count == 1)
        one.notes = "written"; try await library.save(one)
        #expect(try await sendAll().count == 1)
        one.people = [Person(name: "Rosa")]; try await library.save(one)
        #expect(try await sendAll().count == 1)
        try await library.setLines([line("a", in: one), line("b", in: one)], of: one.id)
        #expect(try await sendAll() == ["Two/a/b"])
        try await library.append(line("c", in: one))
        #expect(try await sendAll() == ["Two/a/b/c"])
        try await library.setLines([], of: one.id)
        #expect(try await sendAll() == ["Two"])
    }

    @Test func `a change made while it's on its way is sent after`() async throws {
        var one = meeting("One")
        try await library.save(one)
        let first = try #require(try await library.nextErrand())
        one.title = "Later"
        try await library.save(one)
        try await library.finished(first)
        let second = try #require(try await library.nextErrand())
        #expect(second.stamp > first.stamp)
        try await library.finished(second)
        #expect(try await library.nextErrand() == nil)
    }

    @Test func `deleting is passed on only if it may have been sent`() async throws {
        let never = meeting("Never"), sent = meeting("Sent"), maybe = meeting("Maybe")
        try await library.save(never)
        try await library.deleteMeeting(never.id)
        #expect(try await library.nextErrand() == nil)

        try await library.save(sent)
        #expect(try await sendAll().count == 1)
        try await library.deleteMeeting(sent.id)
        #expect(try await sendAll() == ["remove"])

        // It went out, but no answer came back.
        try await library.save(maybe)
        _ = try await library.nextErrand()
        try await library.deleteMeeting(maybe.id)
        #expect(try await sendAll() == ["remove"])
        #expect(try await library.errands() == (0, 0))
    }

    @Test func `deleted while it's on its way, it's removed next`() async throws {
        let one = meeting("One")
        try await library.save(one)
        let errand = try #require(try await library.nextErrand())
        try await library.deleteMeeting(one.id)
        try await library.finished(errand)
        #expect(try await sendAll() == ["remove"])
    }

    @Test func `one that stays here is never sent, or comes back, and can change its mind`() async throws {
        let one = meeting("One"), other = meeting("Other")
        try await library.save(one)
        try await library.keepHere(one.id, true)
        #expect(try await library.keptHere() == [one.id])
        #expect(try await library.nextErrand() == nil)
        try await library.save(other)
        #expect(try await sendAll() == ["Other"])
        try await library.keepHere(other.id, true)
        #expect(try await sendAll() == ["remove"])
        #expect(try await library.errands() == (0, 0))
        try await library.keepHere(other.id, false)
        #expect(try await sendAll() == ["Other"])
        try await library.deleteMeeting(one.id)
        #expect(try await library.keptHere() == [])
        #expect(try await library.nextErrand() == nil)
    }

    @Test func `ones that are busy are passed over`() async throws {
        let busy = meeting("Busy"), free = meeting("Free", start: .now.addingTimeInterval(-500))
        try await library.save(busy)
        try await library.save(free)
        #expect(try await library.nextErrand(skipping: [busy.id])?.id == free.id)
        #expect(try await library.nextErrand(skipping: [busy.id, free.id]) == nil)
    }

    @Test func `connecting again offers everything, and somewhere else starts clean`() async throws {
        let one = meeting("One"), two = meeting("Two", start: .now.addingTimeInterval(-500)), gone = meeting("Gone")
        for each in [one, two, gone] { try await library.save(each) }
        #expect(try await sendAll().count == 3)
        try await library.deleteMeeting(gone.id)
        try await library.startOver(elsewhere: false)
        #expect(try await sendAll() == ["remove", "One", "Two"])

        try await library.save(gone)
        #expect(try await sendAll() == ["Gone"])
        try await library.deleteMeeting(gone.id)
        try await library.startOver(elsewhere: true)
        #expect(try await sendAll() == ["One", "Two"])
    }

    @Test func `a library from before this keeps everything, and all of it is due`() async throws {
        let old = try Folder(), db = try Database(old.file)
        try db.script(SQLiteLibrary.versions[0] + ";" + SQLiteLibrary.versions[1] + "; PRAGMA user_version = 2")
        let id = UUID()
        try db.run("INSERT INTO meeting(id, title, start, \"end\", people, jotted, origin) VALUES(?, 'Before', 1, 2, '[]', 'typed', 'wispr')", id)
        try db.run("INSERT INTO line(id, meeting, me, start, \"end\", text) VALUES(?, 1, 1, 0, 1, 'Hello')", UUID())
        let library = try SQLiteLibrary(at: old.file)
        let errand = try #require(try await library.nextErrand())
        guard case .send(let meeting, let lines) = errand.job else { Issue.record("not sent"); return }
        #expect(meeting.id == id && meeting.jotted == "typed" && meeting.origin == .wispr && lines.map(\.text) == ["Hello"])
    }

    @Test func `it's all remembered after reopening`() async throws {
        let one = meeting("One"), two = meeting("Two")
        try await library.save(one)
        #expect(try await sendAll().count == 1)
        try await library.save(two)
        try await library.deleteMeeting(one.id)
        let again = try SQLiteLibrary(at: folder.file)
        #expect(try await again.errands() == (0, 2))
        guard case .remove = try await again.nextErrand()?.job else { Issue.record("not a removal"); return }
    }
}
