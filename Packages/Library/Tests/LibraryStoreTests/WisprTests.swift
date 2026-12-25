import Foundation
import LibraryStore
import PillCore
import Testing

@Suite struct WisprTests {
    let wispr: FakeWispr, folder = try! Folder(), library: SQLiteLibrary
    var importer: WisprImport { WisprImport(folder: wispr.folder.url) }
    init() throws { wispr = try FakeWispr(); try wispr.fill(); library = try SQLiteLibrary(at: folder.file) }

    @Test func bringsOverWhatMattersAndSaysWhatItLeft() async throws {
        #expect(await importer.look() == .init(dictations: 2, meetings: 3, notes: 1, terms: 3))
        let report = try await importer.run(into: library)
        #expect(report.dictations == .init(brought: 2, skipped: [.empty: 1, .dismissed: 1, .failed: 1, .archived: 1, .unreadable: 1]))
        #expect(report.meetings == .init(brought: 3, skipped: [.builtIn: 1, .deleted: 1, .unfinished: 1]))
        #expect(report.notes == .init(brought: 1, skipped: [.deleted: 1]))
        #expect(report.terms == .init(brought: 3, skipped: [.builtIn: 1, .deleted: 1]))
        #expect(report.withoutTranscript == 1)
        #expect(report.withheld == 1)

        let said = try await library.dictations(before: nil, limit: 9)
        #expect(said.map(\.text) == ["raw words only", "Let's plant basil."])
        #expect(said[1].heard == "um lets plant basil")
        #expect(said[1].date == Date(timeIntervalSince1970: 1_772_600_767.25))
        #expect(said[1].app == AppRef(id: "com.example.Garden", name: "Garden"))
        #expect(said[1].seconds == 2.5)
        #expect(try await library.terms().map(\.written) == ["Calathea", "Monstera", "Warmly, Fern"])
    }

    @Test func knowsWhoSaidWhatAndWhen() async throws {
        _ = try await importer.run(into: library)
        let meetings = try await library.meetings(before: nil, limit: 9)
        let standup = try #require(meetings.first { $0.title == "Greenhouse" }), walk = try #require(meetings.first { $0.title == "Walk" })
        #expect(standup.people.map(\.name) == ["Fern Woods", "Reed Marsh"])
        #expect((standup.jotted, standup.notes, standup.eventID) == ("my jotting", "# Plan", "event-1"))
        #expect(standup.end == standup.start + 300)

        let lines = try await library.lines(of: standup.id)
        #expect(lines.map(\.voice) == [.me, .other(number: 3, name: nil), .other(number: 1, name: "Reed Marsh"), .other(number: 4, name: nil)])
        #expect(lines.map(\.start) == [3, 9, 9.25, 3620])
        #expect(lines.map(\.end) == [9, 9.25, 9.9, 3620])

        // No refined transcript and no end time: the live one is used, and the meeting isn't left looking as if it's still going.
        #expect(try await library.lines(of: walk.id).map(\.voice) == [.me, .other(number: 2, name: "Reed Marsh")])
        #expect(walk.end == walk.start + 60)
        #expect(walk.notes == nil)
    }

    @Test func leavesWisprExactlyAsItWasWhileItsWriting() async throws {
        wispr.db.run("BEGIN IMMEDIATE; INSERT INTO History(transcriptEntityId, formattedText, timestamp, status) VALUES('half', 'Not finished', '2026-03-07 00:00:00.000 +00:00', 'formatted')")
        let before = try wispr.folder.everything()
        #expect(before.keys.contains { $0.hasSuffix("-wal") })
        #expect(try await importer.run(into: library).dictations.brought == 2)
        #expect(try wispr.folder.everything() == before)
        wispr.db.run("COMMIT")
        #expect(try await importer.run(into: library).dictations.brought == 1)
    }

    @Test func secondTimeChangesNothing() async throws {
        _ = try await importer.run(into: library)
        var meeting = try #require(try await library.meetings(before: nil, limit: 9).first { $0.title == "Greenhouse" })
        meeting.notes = "my better notes"
        try await library.save(meeting)
        let said = try await library.dictations(before: nil, limit: 9)
        try await library.deleteDictation(said[0].id)

        let report = try await importer.run(into: library)
        #expect((report.dictations.brought, report.dictations.alreadyHere, report.dictations.skipped[.deletedHere]) == (0, 1, 1))
        #expect((report.meetings.brought, report.meetings.alreadyHere, report.notes.brought, report.terms.brought, report.completed) == (0, 3, 0, 0, 0))
        #expect(try await library.meeting(meeting.id) == meeting)
        #expect(try await library.dictations(before: nil, limit: 9) == [said[1]])
    }

    @Test func fillsInWhatWisprDidntHaveTheFirstTime() async throws {
        _ = try await importer.run(into: library)
        wispr.db.run("UPDATE Meetings SET summary = 'Turn it weekly', contentWithheld = 0 WHERE id = '\(FakeWispr.locked)'")
        try wispr.transcript(FakeWispr.locked, "refined", #"{"id":"a","timestamp":"0:01","text":"Worms","speaker":{"id":1,"source":"refined"}}"#)
        let report = try await importer.run(into: library)
        #expect((report.completed, report.meetings.alreadyHere, report.withoutTranscript, report.withheld) == (1, 2, 0, 0))
        #expect(try await library.search("worms", limit: 9).count == 1)
        #expect(try await library.search("weekly", limit: 9).count == 1)
    }

    @Test func aWordYouAlreadyHaveIsntDoubled() async throws {
        try await library.save(Term(said: "calathea", written: "Calathea!"))
        let report = try await importer.run(into: library)
        #expect((report.terms.brought, report.terms.alreadyHere) == (2, 1))
        #expect(try await library.terms().map(\.written).contains("Calathea!"))
    }

    @Test func settingsCarryNothingPrivate() async throws {
        let settings = try #require(try await importer.run(into: library).settings)
        #expect(settings.shortcuts == [.init(keys: [59, 63], action: "lens"), .init(keys: [63], action: "ptt")])
        #expect((settings.languages, settings.playsSounds, settings.opensAtLogin, settings.hidesBar, settings.cleanup) == (["en", "fr"], false, true, nil, "light"))
        #expect((settings.microphones, settings.polishInstructions, settings.polishRules) == (["Headset", "Desk Mic"], ["Use short words"], ["concise": true]))
        #expect(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("SECRET"))
    }

    @Test func anOlderWisprStillWorks() async throws {
        wispr.db.run("ALTER TABLE History DROP COLUMN isArchived; ALTER TABLE Meetings DROP COLUMN contentWithheld; DROP TABLE Notes")
        let report = try await importer.run(into: library)
        #expect((report.dictations.brought, report.meetings.brought, report.notes.brought) == (3, 3, 0))
    }

    @Test func noWisprNoProblem() async throws {
        let empty = try Folder()
        #expect(await WisprImport(folder: empty.url).look() == nil)
        await #expect(throws: Plain.self) { try await WisprImport(folder: empty.url).run(into: library) }
        #expect(!GranolaImport(folder: empty.url).isHere)
    }
}
