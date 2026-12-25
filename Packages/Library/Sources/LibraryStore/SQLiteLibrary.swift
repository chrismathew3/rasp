import Foundation
import PillCore

/// Everything the app remembers, in one file on this Mac.
public actor SQLiteLibrary: Library {
    let db: Database

    /// Opens the library, making it if it isn't there. Only this Mac account can read the file.
    public init(at file: URL) throws {
        let folder = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Made here first, so it's never readable by others, even for a moment. SQLite gives its helper files the same permissions.
            let made = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard made >= 0, fchmod(made, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
            close(made)
        } catch { throw Plain("The library can't be kept in \(folder.path). Check that you can write to that folder.") }
        db = try Database(file)
        try db.script("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA checkpoint_fullfsync = ON; PRAGMA wal_autocheckpoint = 4000; PRAGMA foreign_keys = ON; PRAGMA secure_delete = ON")
        try Self.migrate(db)
    }

    // MARK: Dictations

    public func save(_ dictation: Dictation) throws { try save([dictation]) }

    /// Many at once, several times faster than one by one.
    public func save(_ dictations: [Dictation]) throws {
        try db.transaction {
            var added: [Int] = []
            for d in dictations {
                let n = try freeRow("dictation", from: d.date)
                try db.run("""
                    INSERT INTO dictation(n, id, date, heard, text, appID, appName, seconds, language, origin, originID)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET date = excluded.date, heard = excluded.heard, text = excluded.text, appID = excluded.appID,
                        appName = excluded.appName, seconds = excluded.seconds, language = excluded.language
                    ON CONFLICT(origin, originID) DO NOTHING
                    """, n, d.id, d.date, d.heard, d.text, d.app?.id, d.app?.name, d.seconds, d.language, d.origin.rawValue, d.originID)
                if db.lastAdded == n { added.append(n) }
                try remember(d.origin, d.originID)
            }
            try index("dictation", "text, heard", added)
        }
    }

    public func dictations(before: Date?, limit: Int) throws -> [Dictation] {
        try dictations("WHERE date < ? ORDER BY date DESC LIMIT ?", [before ?? .distantFuture, max(0, limit)])
    }

    public func dictation(_ id: UUID) throws -> Dictation? { try dictations("WHERE id = ?", [id]).first }

    private func dictations(_ which: String, _ values: [(any Bindable)?]) throws -> [Dictation] {
        try db.rows("SELECT id, date, heard, text, appID, appName, seconds, language, origin, originID FROM dictation \(which)", values) {
            Dictation(id: $0.uuid(0) ?? UUID(), date: $0.date(1), heard: $0.text(2) ?? "", text: $0.text(3) ?? "", app: Self.app($0, 4),
                      seconds: $0.double(6) ?? 0, language: $0.text(7), origin: Self.origin($0, 8), originID: $0.text(9))
        }
    }

    public func deleteDictation(_ id: UUID) throws { try db.run("DELETE FROM dictation WHERE id = ?", id) }

    // MARK: Meetings

    public func save(_ m: Meeting) throws {
        let people = String(decoding: try JSONEncoder().encode(m.people), as: UTF8.self)
        try db.transaction {
            let n = try freeRow("meeting", from: m.start)
            try db.run("""
                INSERT INTO meeting(n, id, title, start, "end", people, jotted, notes, templateID, eventID, appID, appName, origin, originID, writer)
                VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET title = excluded.title, start = excluded.start, "end" = excluded."end", people = excluded.people,
                    jotted = excluded.jotted, notes = excluded.notes, templateID = excluded.templateID, eventID = excluded.eventID,
                    appID = excluded.appID, appName = excluded.appName, writer = excluded.writer
                ON CONFLICT(origin, originID) DO NOTHING
                """, n, m.id, m.title, m.start, m.end, people, m.jotted, m.notes, m.templateID, m.eventID,
                m.app?.id, m.app?.name, m.origin.rawValue, m.originID, m.writer)
            if db.lastAdded == n { try index("meeting", "title, jotted, notes", [n]) }
            try remember(m.origin, m.originID)
        }
    }

    public func meetings(before: Date?, limit: Int) throws -> [Meeting] {
        try meetings("WHERE start < ? ORDER BY start DESC LIMIT ?", [before ?? .distantFuture, max(0, limit)])
    }

    public func meeting(_ id: UUID) throws -> Meeting? { try meetings("WHERE id = ?", [id]).first }

    public func deleteMeeting(_ id: UUID) throws { try db.run("DELETE FROM meeting WHERE id = ?", id) }

    private func meetings(_ which: String, _ values: [(any Bindable)?]) throws -> [Meeting] {
        try db.rows("""
            SELECT id, title, start, "end", people, jotted, notes, templateID, eventID, appID, appName, origin, originID, writer FROM meeting \(which)
            """, values) {
            Meeting(id: $0.uuid(0) ?? UUID(), title: $0.text(1) ?? "", start: $0.date(2), end: $0.double(3).map(Date.init(timeIntervalSinceReferenceDate:)),
                    people: try JSONDecoder().decode([Person].self, from: Data(($0.text(4) ?? "[]").utf8)), jotted: $0.text(5) ?? "",
                    notes: $0.text(6), writer: $0.text(13), templateID: $0.text(7), eventID: $0.text(8), app: Self.app($0, 9), origin: Self.origin($0, 11),
                    originID: $0.text(12))
        }
    }

    // MARK: Transcripts

    public func lines(of meeting: UUID) throws -> [Line] {
        try db.rows("SELECT id, me, number, name, start, \"end\", text FROM line WHERE meeting = (SELECT n FROM meeting WHERE id = ?) ORDER BY start, n", [meeting]) {
            Line(id: $0.uuid(0) ?? UUID(), meetingID: meeting, voice: $0.int(1) == 1 ? .me : .other(number: $0.int(2), name: $0.text(3)),
                 start: $0.double(4) ?? 0, end: $0.double(5) ?? 0, text: $0.text(6) ?? "")
        }
    }

    public func setLines(_ lines: [Line], of meeting: UUID) throws {
        try db.transaction {
            let meeting = try row(of: meeting)
            try db.run("DELETE FROM line WHERE meeting = ?", meeting.n)
            try insert(lines, of: meeting)
        }
    }

    public func append(_ line: Line) throws {
        try db.transaction { try insert([line], of: row(of: line.meetingID)) }
    }

    private func row(of meeting: UUID) throws -> (n: Int, start: Date) {
        guard let row = try db.rows("SELECT n, start FROM meeting WHERE id = ?", [meeting], { ($0.int(0) ?? 0, $0.date(1)) }).first else {
            throw Plain("That meeting isn't in the library any more.")
        }
        return row
    }

    /// Rows go in rising order, so lines that start in the same second keep the order they were given in.
    private func insert(_ lines: [Line], of meeting: (n: Int, start: Date)) throws {
        var last = Int.min, added: [Int] = []
        for line in lines {
            last = try freeRow("line", from: meeting.start + line.start, after: last)
            var mine = false, number: Int?, name: String?
            switch line.voice {
            case .me: mine = true
            case .other(let a, let b): (number, name) = (a, b)
            }
            try db.run("""
                INSERT INTO line(n, id, meeting, me, number, name, start, "end", text) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET me = excluded.me, number = excluded.number, name = excluded.name, start = excluded.start,
                    "end" = excluded."end", text = excluded.text
                """, last, line.id, meeting.n, mine ? 1 : 0, number, name, line.start, line.end, line.text)
            if db.lastAdded == last { added.append(last) }
        }
        try index("line", "text", added)
    }

    // MARK: Words

    public func terms() throws -> [Term] {
        try db.rows("SELECT id, kind, said, written, origin, originID FROM term ORDER BY said COLLATE NOCASE, n") {
            Term(id: $0.uuid(0) ?? UUID(), kind: $0.text(1).flatMap(Term.Kind.init) ?? .word, said: $0.text(2) ?? "", written: $0.text(3) ?? "",
                 origin: Self.origin($0, 4), originID: $0.text(5))
        }
    }

    public func save(_ t: Term) throws {
        try db.transaction {
            try db.run("""
                INSERT INTO term(id, kind, said, written, origin, originID) VALUES(?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET kind = excluded.kind, said = excluded.said, written = excluded.written
                ON CONFLICT(origin, originID) DO NOTHING
                """, t.id, t.kind.rawValue, t.said, t.written, t.origin.rawValue, t.originID)
            try remember(t.origin, t.originID)
        }
    }

    public func deleteTerm(_ id: UUID) throws { try db.run("DELETE FROM term WHERE id = ?", id) }

    // MARK: Things deleted here

    /// Ids of imported things the person has since deleted here, so importing again doesn't bring them back.
    public func deletedOrigins(_ origin: Origin) throws -> Set<String> {
        Set(try db.rows("SELECT originID FROM gone WHERE origin = ?", [origin.rawValue]) { $0.text(0) ?? "" })
    }

    /// Saving something again, such as undoing a delete, means it's no longer gone.
    private func remember(_ origin: Origin, _ originID: String?) throws {
        if let originID { try db.run("DELETE FROM gone WHERE origin = ? AND originID = ?", origin.rawValue, originID) }
    }

    // MARK: Search

    public func search(_ words: String, limit: Int) throws -> [Hit] {
        // Someone typing fast leaves searches behind. Skip the ones nobody is waiting for.
        try Task.checkCancellation()
        return try Search.run(words, limit: max(0, limit), in: db)
    }

    /// Makes new rows searchable, all in one go. A trigger would do it row by row, and SQLite writes the whole index out each time.
    private func index(_ table: String, _ columns: String, _ rows: [Int]) throws {
        try db.run("INSERT INTO \(table)_words(rowid, \(columns)) SELECT n, \(columns) FROM \(table) WHERE n IN (SELECT value FROM json_each(?))", "\(rows)")
    }

    // MARK: Helpers

    /// Rows are numbered by time, in milliseconds, so the search index can walk from the newest without looking anything up.
    private func freeRow(_ table: String, from date: Date, after last: Int = .min) throws -> Int {
        let time = date.timeIntervalSinceReferenceDate * 1000
        guard time.magnitude < 1e15 else { throw Plain("That has a date the library can't keep.") }
        var n = max(Int(time), last == .min ? .min : last + 1)
        while try !db.rows("SELECT 1 FROM \(table) WHERE n = ?", [n], { _ in }).isEmpty { n += 1 }
        return n
    }

    private static func app(_ row: Row, _ i: Int32) -> AppRef? { row.text(i).map { AppRef(id: $0, name: row.text(i + 1) ?? $0) } }
    private static func origin(_ row: Row, _ i: Int32) -> Origin { row.text(i).flatMap(Origin.init) ?? .here }
}
