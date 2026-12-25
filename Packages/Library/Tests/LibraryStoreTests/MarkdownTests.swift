import Foundation
import LibraryStore
import PillCore
import Testing

@Suite struct MarkdownTests {
    let zone = TimeZone(identifier: "America/New_York")!
    let start = Date(timeIntervalSince1970: 1_772_615_100)

    @Test func aMeetingReadsCleanly() {
        let id = UUID()
        let meeting = Meeting(title: "Q1: \"plan\" / budget", start: start, people: [Person(name: "Fern"), Person(name: "Reed: M")], jotted: "- call Bo", notes: "# Decided\n\nYes")
        let lines = [Line(meetingID: id, voice: .me, start: 5, end: 6, text: "Hi\nall"), Line(meetingID: id, voice: .other(number: 2, name: nil), start: 65, end: 70, text: "Hello"),
                     Line(meetingID: id, voice: .other(number: 2, name: "Reed"), start: 3725, end: 3730, text: "Bye")]
        #expect(Markdown.meeting(meeting, lines: lines, zone: zone) == """
            ---
            title: "Q1: \\"plan\\" / budget"
            date: 2026-03-04T04:05:00-05:00
            people:
              - "Fern"
              - "Reed: M"
            ---

            # Q1: "plan" / budget

            ## My notes

            - call Bo

            ## Notes

            # Decided

            Yes

            ## Transcript

            **Me** (0:05): Hi all

            **Voice 2** (1:05): Hello

            **Reed** (1:02:05): Bye

            """)
    }

    @Test func aDayReadsCleanly() {
        let later = Dictation(date: start + 36_000, heard: "", text: "Second"), first = Dictation(date: start, heard: "", text: "First\n- one", app: AppRef(id: "m", name: "Mail"))
        #expect(Markdown.day([later, first], zone: zone) == "---\ndate: 2026-03-04\n---\n\n# Dictations, 2026-03-04\n\n## 04:05, Mail\n\nFirst\n- one\n\n## 14:05\n\nSecond\n")
    }

    @Test func exportNeverTouchesOtherFiles() async throws {
        let folder = try Folder(), out = folder.url.appending(path: "out")
        let library = try SQLiteLibrary(at: folder.file)
        var plan = Meeting(title: "Plan", start: start)
        for meeting in [plan, Meeting(title: "plan", start: start + 1), Meeting(title: "../../up\n/..", start: start + 2), Meeting(title: "...", start: start + 3),
                        Meeting(title: String(repeating: "👩‍👩‍👧‍👦", count: 90), start: start + 4)] { try await library.save(meeting) }
        try await library.save(Dictation(date: start, heard: "", text: "hello"))
        func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: out.appending(path: "Meetings").path).sorted() }
        func read(_ name: String) throws -> String { try String(contentsOf: out.appending(path: "Meetings/\(name)"), encoding: .utf8) }
        let day = start.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())

        try FileManager.default.createDirectory(at: out.appending(path: "Meetings"), withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: out.appending(path: "Meetings/\(day) Plan.md"))
        #expect(try await library.exportAll(to: out) == 6)
        #expect(try read("\(day) Plan.md") == "mine")
        #expect(try files().count == 6)
        #expect(try files().contains("\(day) -..-up -.md"))
        #expect(try files().contains("\(day) Untitled meeting.md"))

        let before = try files()
        #expect(try await library.exportAll(to: out) == 6)
        #expect(try files() == before)

        // A file we wrote is brought up to date, unless the person has changed it since.
        plan.jotted = "new thought"
        try await library.save(plan)
        try await library.exportAll(to: out)
        #expect(try read("\(day) Plan 2.md").contains("new thought"))
        try Data("my own version".utf8).write(to: out.appending(path: "Meetings/\(day) Plan 2.md"))
        try await library.exportAll(to: out)
        #expect(try read("\(day) Plan 2.md") == "my own version")
        #expect(try files().contains { try read($0).contains("new thought") })
    }

    @Test func `source markers become times, and ones that point nowhere vanish`() {
        let id = UUID(), first = Line(meetingID: id, voice: .me, start: 65, end: 70, text: "Ship it Friday."), second = Line(meetingID: id, voice: .me, start: 130, end: 135, text: "Agreed.")
        let notes = "- Ships Friday [[line:\(first.id)]] [[line:\(second.id)]]\n- Loose end [[line:\(UUID())]]\n- Typed [[by hand]]"
        let page = Markdown.meeting(Meeting(id: id, title: "Plan", notes: notes), lines: [first, second])
        #expect(page.contains("- Ships Friday (1:05, 2:10)\n- Loose end\n- Typed [[by hand]]"))
        #expect(!page.contains("[[line:"))
    }
}
