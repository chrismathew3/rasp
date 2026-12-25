import Foundation
@testable import LibraryStore
import PillCore
import Testing

@Suite struct LibraryTests {
    let folder = try! Folder()
    let library: SQLiteLibrary
    init() throws { library = try SQLiteLibrary(at: folder.file) }

    @Test func everythingComesBackAsItWent() async throws {
        let said = Dictation(heard: "um hi", text: "Hi\0 there 👋🏽", app: AppRef(id: "a.b", name: "B"), seconds: 1.25, language: "en", origin: .wispr, originID: "x")
        let meeting = Meeting(title: "Tea", end: .now, people: [Person(name: "Ann", email: "a@b.c")], jotted: "- milk", notes: "", templateID: "t", eventID: "e", app: said.app)
        let lines = [Line(meetingID: meeting.id, voice: .other(number: 2, name: "Ann"), start: 3, end: 4, text: "b"), Line(meetingID: meeting.id, voice: .me, start: 3, end: 5, text: "a"),
                     Line(meetingID: meeting.id, voice: .other(number: nil, name: nil), start: 3, end: 5, text: "c")]
        let term = Term(kind: .snippet, said: "brb", written: "Be right back")
        try await library.save(said); try await library.save(meeting); try await library.save(term)
        try await library.setLines(lines, of: meeting.id)

        let reopened = try SQLiteLibrary(at: folder.file)
        #expect(try await reopened.dictations(before: nil, limit: 5) == [said])
        #expect(try await reopened.meeting(meeting.id) == meeting)
        #expect(try await reopened.lines(of: meeting.id) == lines)
        #expect(try await reopened.terms() == [term])
    }

    @Test func pagesNewestFirst() async throws {
        let all = (0..<5).map { Dictation(date: .now - Double($0) * 60, heard: "", text: "\($0)") }
        for d in all.shuffled() { try await library.save(d) }
        #expect(try await library.dictations(before: nil, limit: 2).map(\.text) == ["0", "1"])
        #expect(try await library.dictations(before: all[1].date, limit: 2).map(\.text) == ["2", "3"])
    }

    @Test func appendingKeepsOrderAndNeedsAMeeting() async throws {
        let meeting = Meeting(title: "Live")
        try await library.save(meeting)
        for (i, start) in [0.0, 0, 0, 7, 2].enumerated() { try await library.append(Line(meetingID: meeting.id, voice: .me, start: start, end: start, text: "\(i)")) }
        #expect(try await library.lines(of: meeting.id).map(\.text) == ["0", "1", "2", "4", "3"])
        await #expect(throws: Plain.self) { try await library.append(Line(meetingID: UUID(), voice: .me, start: 0, end: 1, text: "lost")) }
    }

    @Test func onlyThisAccountCanReadIt() async throws {
        let file = folder.url.appending(path: "new/library.sqlite")
        let library = try SQLiteLibrary(at: file)
        try await library.save(Dictation(heard: "a", text: "a"))
        func mode(_ path: String) throws -> Int { try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as! Int }
        #expect(try mode(file.deletingLastPathComponent().path) == 0o700)
        for ending in ["", "-wal", "-shm"] { #expect(try mode(file.path + ending) == 0o600) }
    }

    @Test func importingAgainNeverOverwritesAnEdit() async throws {
        var mine = Dictation(heard: "a", text: "first", origin: .wispr, originID: "1")
        try await library.save(mine)
        mine.text = "edited here"
        try await library.save(mine)
        try await library.save(Dictation(heard: "a", text: "from Wispr again", origin: .wispr, originID: "1"))
        #expect(try await library.dictations(before: nil, limit: 9).map(\.text) == ["edited here"])
        #expect(try await library.search("wispr", limit: 9).isEmpty)
    }

    @Test func deletedMeansGone() async throws {
        let said = Dictation(heard: "quokkaheard", text: "quokkasaid", origin: .wispr, originID: "1")
        let meeting = Meeting(title: "quokkatitle", notes: "quokkanotes", origin: .wispr, originID: "2")
        do {
            let library = try SQLiteLibrary(at: folder.url.appending(path: "gone.sqlite"))
            try await library.save(said); try await library.save(meeting)
            try await library.setLines([Line(meetingID: meeting.id, voice: .me, start: 0, end: 1, text: "quokkaline")], of: meeting.id)
            #expect(try await library.search("quokka", limit: 9).count == 3)
            try await library.deleteDictation(said.id); try await library.deleteMeeting(meeting.id)
            #expect(try await library.search("quokka", limit: 9).isEmpty)
            #expect(try await library.lines(of: meeting.id).isEmpty)
            #expect(try await library.deletedOrigins(.wispr) == ["1", "2"])
        }
        // Not only hidden: the words are no longer anywhere in the file.
        #expect(try Data(contentsOf: folder.url.appending(path: "gone.sqlite")).range(of: Data("okka".utf8)) == nil)
    }

    @Test func undoingADeleteBringsItAllBack() async throws {
        let said = Dictation(heard: "a", text: "a", origin: .wispr, originID: "1")
        try await library.save(said); try await library.deleteDictation(said.id); try await library.save(said)
        #expect(try await library.dictations(before: nil, limit: 9) == [said])
        #expect(try await library.deletedOrigins(.wispr).isEmpty)
    }

    @Test func aLibraryFromTheFirstVersionStillOpens() async throws {
        var old = Meeting(title: "Kept", start: Date(timeIntervalSinceReferenceDate: 9), jotted: "mine", notes: "## Notes")
        let first = try Folder(), db = try Database(first.file)
        try db.script(SQLiteLibrary.versions[0] + "; PRAGMA user_version = 1")
        try db.run("INSERT INTO meeting(id, title, start, people, jotted, notes, origin) VALUES(?, ?, ?, '[]', ?, ?, 'here')", old.id, old.title, old.start, old.jotted, old.notes)
        try db.run("INSERT INTO meeting_words(rowid, title, jotted, notes) SELECT n, title, jotted, notes FROM meeting")
        let reopened = try SQLiteLibrary(at: first.file)
        #expect(try await reopened.meeting(old.id) == old)
        old.writer = "Claude"
        try await reopened.save(old)
        #expect(try await reopened.meeting(old.id)?.writer == "Claude")
        #expect(try await reopened.search("kept", limit: 5).count == 1)
    }

    @Test func refusesALibraryFromTheFuture() {
        Connection(folder.file).run("PRAGMA user_version = 99")
        #expect(throws: Plain.self) { try SQLiteLibrary(at: folder.file) }
    }

    /// Another process rewrites a transcript over and over and is killed partway. What's left must be one whole version of it.
    @Test func survivesBeingKilledMidWrite() async throws {
        let file = folder.file, meeting = Meeting(title: "Crash")
        try await library.save(meeting)
        let id = meeting.id
        await #expect(processExitsWith: .signal(SIGKILL)) { [file = file as URL, id = id as UUID] in
            let library = try SQLiteLibrary(at: file)
            Task.detached { try? await Task.sleep(for: .milliseconds(400)); kill(getpid(), SIGKILL) }
            for version in 0... {
                try await library.setLines((0..<300).map { Line(meetingID: id, voice: .me, start: Double($0), end: 0, text: "version\(version)") }, of: id)
            }
        }
        let lines = try await SQLiteLibrary(at: file).lines(of: id)
        #expect(lines.count == 300)
        #expect(Set(lines.map(\.text)).count == 1)
        #expect(try await library.search(lines[0].text, limit: 500).count == 300)
        #expect(Connection(file).answer("PRAGMA integrity_check") == "ok")
    }
}

@Suite struct SearchTests {
    let folder = try! Folder()
    let library: SQLiteLibrary
    let meeting = Meeting(title: "Budget review", start: .now - 86_400, jotted: "ask about the café", notes: "Naïve forecast\n\nfor spring")
    init() async throws {
        library = try SQLiteLibrary(at: folder.file)
        try await library.save(meeting)
        try await library.setLines([Line(meetingID: meeting.id, voice: .me, start: 60, end: 61, text: "The budget doesn't cover e-mail to bob@example.com")], of: meeting.id)
        try await library.save(Dictation(date: .now - 40, heard: "budgets", text: "Budgets are due"))
        try await library.save(Dictation(date: .now - 20, heard: "x", text: "Zürich, 100% sure"))
    }

    @Test func findsEveryKindOfPlace() async throws {
        let hits = try await library.search("budg", limit: 9)
        #expect(hits.first?.place == .meeting(meeting.id))
        #expect(hits.count == 3)
        let line = try #require(hits.first { if case .line = $0.place { true } else { false } })
        #expect(line.title == "Budget review")
        #expect(line.excerpt.contains("⟦budget⟧"))
        #expect(line.date == meeting.start + 60)
    }

    @Test(arguments: [("cafe", 1), ("NAIVE", 1), ("zurich", 1), ("Zürich", 1), ("naive for", 1), ("forecast budget", 1), ("forecast zurich", 0), ("udget", 0)])
    func forgivesAccentsAndCase(_ typed: String, _ count: Int) async throws { #expect(try await library.search(typed, limit: 9).count == count) }

    @Test func excerptsStayOnOneLine() async throws { #expect(try await library.search("forecast", limit: 1).first?.excerpt == "Naïve ⟦forecast⟧ for spring") }

    @Test(arguments: ["", " ", "\"", "'", "\"budget", "budget\"", "budget*", "*", "^budget", "budget)", "(", "NOT", "AND OR", "NEAR(budget, 2)", "title:budget", "-budget", "+", "{a b}: c",
                      "a\0b", "; DROP TABLE dictation; --", "%_", "\\", "👋🏽", "ⓐ", "½", "é", "\u{301}", "don't", "“budget”", "100%", String(repeating: "budget ", count: 500), String(repeating: "\"(", count: 300)])
    func nothingTypedCanBreakIt(_ typed: String) async throws { _ = try await library.search(typed, limit: 9) }

    @Test(arguments: ["doesn't", "e-mail", "bob@example.com", "“budget”", "budget)", "title:budget -"])
    func punctuationStillFindsThings(_ typed: String) async throws {
        #expect(try await library.search(typed, limit: 9).isEmpty == (typed == "title:budget -"))
    }

    @Test func newestFirstWhenEquallyGood() async throws {
        for days in [400.0, 1, 30] { try await library.save(Dictation(date: .now - days * 86_400, heard: "", text: "heron \(Int(days))")) }
        #expect(try await library.search("heron", limit: 9).map(\.excerpt) == ["⟦heron⟧ 1", "⟦heron⟧ 30", "⟦heron⟧ 400"])
    }

    @Test(arguments: ["", "  "])
    func aMeetingWithNoTitleStillHasAName(_ title: String) async throws {
        try await library.save(Meeting(title: title, notes: "Heron by the pond"))
        #expect(try await library.search("heron", limit: 9).map(\.title) == ["Untitled meeting"])
    }

    @Test func editsAreSearchedStraightAway() async throws {
        var changed = meeting
        changed.title = "Allotment"
        try await library.save(changed)
        #expect(try await library.search("allotment", limit: 9).count == 1)
        #expect(try await library.search("review", limit: 9).isEmpty)
    }
}
