import PillCore

extension SQLiteLibrary {
    /// One entry per version of the file. Never change an old one, only add the next.
    static let versions = [
        """
        CREATE TABLE dictation(
            n INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE, date REAL NOT NULL, heard TEXT NOT NULL, text TEXT NOT NULL,
            appID TEXT, appName TEXT, seconds REAL NOT NULL, language TEXT, origin TEXT NOT NULL, originID TEXT, UNIQUE(origin, originID));
        CREATE INDEX dictation_date ON dictation(date);

        CREATE TABLE meeting(
            n INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE, title TEXT NOT NULL, start REAL NOT NULL, "end" REAL, people TEXT NOT NULL,
            jotted TEXT NOT NULL, notes TEXT, templateID TEXT, eventID TEXT, appID TEXT, appName TEXT, origin TEXT NOT NULL, originID TEXT,
            UNIQUE(origin, originID));
        CREATE INDEX meeting_start ON meeting(start);

        CREATE TABLE line(
            n INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE, meeting INTEGER NOT NULL REFERENCES meeting(n) ON DELETE CASCADE,
            me INTEGER NOT NULL, number INTEGER, name TEXT, start REAL NOT NULL, "end" REAL NOT NULL, text TEXT NOT NULL);
        CREATE INDEX line_meeting ON line(meeting, start);

        CREATE TABLE term(
            n INTEGER PRIMARY KEY, id BLOB NOT NULL UNIQUE, kind TEXT NOT NULL, said TEXT NOT NULL, written TEXT NOT NULL,
            origin TEXT NOT NULL, originID TEXT, UNIQUE(origin, originID));

        CREATE TABLE gone(origin TEXT NOT NULL, originID TEXT NOT NULL, PRIMARY KEY(origin, originID)) WITHOUT ROWID;
        """ + ["dictation", "meeting", "term"].map { """

        CREATE TRIGGER \($0)_gone AFTER DELETE ON \($0) WHEN old.originID IS NOT NULL
            BEGIN INSERT OR IGNORE INTO gone VALUES(old.origin, old.originID); END;
        """ }.joined() + index("dictation", ["text", "heard"]) + index("meeting", ["title", "jotted", "notes"]) + index("line", ["text"]),
        "ALTER TABLE meeting ADD COLUMN writer TEXT",
        // What the person's own database has of each meeting. `turn` goes up with every change, whoever makes it, and `sent` is the turn that
        // arrived: nothing if it was never sent, 0 if it may be there but isn't known to be up to date. See Outbox.swift.
        """
        CREATE TABLE away(
            id BLOB PRIMARY KEY, turn INTEGER NOT NULL DEFAULT 1, sent INTEGER, stamp INTEGER NOT NULL DEFAULT 0,
            stays INTEGER NOT NULL DEFAULT 0, gone INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
        INSERT INTO away(id) SELECT id FROM meeting;
        CREATE TRIGGER away_meeting_new AFTER INSERT ON meeting
            BEGIN INSERT INTO away(id) VALUES(new.id) ON CONFLICT(id) DO UPDATE SET turn = turn + 1, gone = 0; END;
        CREATE TRIGGER away_meeting_edit AFTER UPDATE ON meeting WHEN \(["title", "start", "\"end\"", "people", "jotted", "notes", "writer", "appID"].map { "old.\($0) IS NOT new.\($0)" }.joined(separator: " OR "))
            BEGIN UPDATE away SET turn = turn + 1 WHERE id = new.id; END;
        CREATE TRIGGER away_meeting_out AFTER DELETE ON meeting BEGIN
            DELETE FROM away WHERE id = old.id AND sent IS NULL;
            UPDATE away SET gone = 1 WHERE id = old.id;
        END;
        """ + [("new", "INSERT", "new"), ("edit", "UPDATE", "new"), ("out", "DELETE", "old")].map { """

        CREATE TRIGGER away_line_\($0.0) AFTER \($0.1) ON line
            BEGIN UPDATE away SET turn = turn + 1 WHERE id = (SELECT id FROM meeting WHERE n = \($0.2).meeting); END;
        """ }.joined(),
    ]

    /// A search index that reads its words from the table itself. Triggers keep up with changes; new rows are added by `index(_:_:_:)`.
    private static func index(_ table: String, _ columns: [String]) -> String {
        func list(_ prefix: String) -> String { columns.map { prefix + $0 }.joined(separator: ", ") }
        let add = "INSERT INTO \(table)_words(rowid, \(list(""))) VALUES(new.n, \(list("new.")))"
        let drop = "INSERT INTO \(table)_words(\(table)_words, rowid, \(list(""))) VALUES('delete', old.n, \(list("old.")))"
        let changed = columns.map { "old.\($0) IS NOT new.\($0)" }.joined(separator: " OR ")
        return """

        CREATE VIRTUAL TABLE \(table)_words USING fts5(\(list("")), content='\(table)', content_rowid='n', tokenize='unicode61 remove_diacritics 2', prefix='1 2 3');
        INSERT INTO \(table)_words(\(table)_words, rank) VALUES('secure-delete', 1);
        CREATE TRIGGER \(table)_drop AFTER DELETE ON \(table) BEGIN \(drop); END;
        CREATE TRIGGER \(table)_change AFTER UPDATE ON \(table) WHEN \(changed) BEGIN \(drop); \(add); END;
        """
    }

    static func migrate(_ db: Database) throws {
        try db.transaction {
            let version = try db.rows("PRAGMA user_version") { $0.int(0) ?? 0 }.first ?? 0
            guard version <= versions.count else { throw Plain("This library was made by a newer version of the app. Update the app to open it.") }
            for step in versions.dropFirst(version) { try db.script(step) }
            try db.script("PRAGMA user_version = \(versions.count)")
        }
    }
}
