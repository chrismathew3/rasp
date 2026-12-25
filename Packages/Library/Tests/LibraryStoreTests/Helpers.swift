import Foundation
import LibraryStore
import PillCore
import SQLite3
import Testing

/// A folder that goes away when the test is done with it.
final class Folder {
    let url = URL.temporaryDirectory.appending(path: "library-tests-\(UUID().uuidString)")
    var file: URL { url.appending(path: "library.sqlite") }
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    /// Every file with its contents and when it last changed.
    func everything() throws -> [String: String] {
        var all: [String: String] = [:]
        for case let file as URL in FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)! where !file.hasDirectoryPath {
            let changed = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as! Date
            all[file.path] = "\(changed.timeIntervalSince1970) \(try Data(contentsOf: file).base64EncodedString())"
        }
        return all
    }
}

/// A plain connection, separate from the one being tested.
final class Connection {
    private var db: OpaquePointer?
    init(_ file: URL) { sqlite3_open(file.path, &db) }
    deinit { sqlite3_close(db) }
    func run(_ sql: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let result = sqlite3_exec(db, sql, nil, nil, nil)
        #expect(result == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))", sourceLocation: sourceLocation)
    }
    func answer(_ sql: String) -> String? {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_text(statement, 0).map { String(cString: $0) }
    }
}

/// A made-up Wispr Flow folder: its table and column names, none of its contents.
struct FakeWispr {
    let folder = try! Folder()
    /// Kept open, the way Wispr keeps its own open while it runs.
    let db: Connection
    static let standup = "11111111-aaaa-4aaa-8aaa-000000000001", locked = "11111111-aaaa-4aaa-8aaa-000000000002", walk = "11111111-aaaa-4aaa-8aaa-000000000003"

    init() throws {
        db = Connection(folder.url.appending(path: "flow.sqlite"))
        db.run("""
        PRAGMA journal_mode = WAL;
        CREATE TABLE History(transcriptEntityId VARCHAR(36) PRIMARY KEY, asrText TEXT, formattedText TEXT, editedText TEXT, timestamp DATETIME, audio BLOB,
            status VARCHAR(255), app VARCHAR(255), url VARCHAR(255), duration FLOAT, language TEXT, isArchived TINYINT(1));
        CREATE TABLE Dictionary(id VARCHAR(36) PRIMARY KEY, phrase VARCHAR(255), replacement VARCHAR(255), isDeleted TINYINT(1), source VARCHAR(255), isSnippet TINYINT(1));
        CREATE TABLE Meetings(id VARCHAR(36) PRIMARY KEY, title VARCHAR(255), createdAt DATETIME, isDeleted TINYINT(1), finalized TINYINT(1),
            calendarEventExternalId VARCHAR(255), endedAt INTEGER, participantNames TEXT, notes TEXT, summary TEXT, speakerMap TEXT, isTourDemo TINYINT(1),
            recordedMs INTEGER, contentWithheld TINYINT(1));
        CREATE TABLE Notes(id VARCHAR(36) PRIMARY KEY, title VARCHAR(255), content TEXT, createdAt DATETIME, isDeleted TINYINT(1));
        """)
    }

    /// One of everything the importer has to tell apart.
    func fill() throws {
        db.run("""
        INSERT INTO History VALUES
            ('d1', 'um lets plant basil', 'Let''s plant basil.', 'Let''s plant basil. ', '2026-03-04 05:06:07.250 +00:00', zeroblob(9000), 'formatted', 'com.example.Garden', NULL, 2.5, 'en', 0),
            ('d2', 'raw words only', '', NULL, '2026-03-05 05:06:07.000 +00:00', NULL, 'raw_transcript', NULL, NULL, 1, NULL, 0),
            ('d3', '', '', NULL, '2026-03-05 05:06:07.000 +00:00', NULL, NULL, NULL, NULL, 1, NULL, 0),
            ('d4', 'never mind', 'Never mind.', NULL, '2026-03-05 05:06:07.000 +00:00', NULL, 'dismissed', NULL, NULL, 1, 'en', 0),
            ('d5', 'half', 'Half', NULL, '2026-03-05 05:06:07.000 +00:00', NULL, 'transcription_failed', NULL, NULL, 1, 'en', 0),
            ('d6', 'hidden', 'Hidden', NULL, '2026-03-05 05:06:07.000 +00:00', NULL, 'formatted', NULL, NULL, 1, 'en', 1),
            ('d7', 'when', 'When?', NULL, 'soon', NULL, 'formatted', NULL, NULL, 1, 'en', 0);
        INSERT INTO Dictionary VALUES
            ('t1', 'Calathea', NULL, 0, 'manual', 0), ('t2', 'sign off', 'Warmly, Fern', 0, 'manual', 1), ('t3', 'Flow', NULL, 0, 'default', 0),
            ('t4', 'gone', NULL, 1, 'manual', 0), ('t5', 'MONSTERA', 'Monstera', 0, 'manual', 0);
        INSERT INTO Notes VALUES ('n1', 'Seeds', 'Order **fennel**.', '2026-03-06 10:00:00.000 +00:00', 0), ('n2', 'Old', 'x', '2026-03-06 10:00:00.000 +00:00', 1);
        INSERT INTO Meetings VALUES
            ('\(Self.standup)', 'Greenhouse', '2026-03-04 09:00:00.500 +00:00', 0, 1, 'event-1', 1772615100500, '["Fern Woods","Reed Marsh"]', 'my jotting', '# Plan', '\(Self.voices)', 0, 299000, 0),
            ('\(Self.locked)', 'Compost', '2026-03-05 09:00:00.000 +00:00', 0, 1, NULL, 1772701500000, NULL, NULL, NULL, NULL, 0, 299000, 1),
            ('\(Self.walk)', 'Walk', '2026-03-06 09:00:00.000 +00:00', 0, 1, NULL, NULL, '[]', '', '', '', 0, 60000, 0),
            ('m4', 'Tour', '2026-03-06 09:00:00.000 +00:00', 0, 1, NULL, 1, NULL, NULL, NULL, NULL, 1, 1, 0),
            ('m5', 'Binned', '2026-03-06 09:00:00.000 +00:00', 1, 1, NULL, 1, NULL, NULL, NULL, NULL, 0, 1, 0),
            ('m6', 'Now', '2026-03-06 09:00:00.000 +00:00', 0, 0, NULL, NULL, NULL, NULL, NULL, NULL, 0, 1, 0);
        """)
        try transcript(Self.standup, "refined", """
            {"id":"r1","timestamp":"0:03","text":"Morning all","speaker":{"id":2,"source":"refined","name":null}}
            {"id":"shared","timestamp":"0:09","text":"Morning","speaker":{"id":1,"source":"refined","name":null}}
            {"id":"r3","timestamp":"0:09","text":"Hello","speaker":{"id":3,"source":"refined","name":null}}
            {"id":"r4","timestamp":"1:00:20","text":"Bye","speaker":{"id":"4","source":"refined","name":null}}
            {"id":"cut off mid-wri
            """)
        try transcript(Self.standup, "live", """
            {"meta":{"v":1}}
            {"id":"shared","timestamp":"0:10","text":"morning","speaker":{"id":1001,"source":"system","name":null},"startRecordingMs":9250,"endRecordingMs":9900}
            """)
        try transcript(Self.walk, "live", """
            {"id":"l2","timestamp":"0:05","text":"Look, a heron","speaker":{"id":1002,"source":"system","name":"Reed Marsh"},"startRecordingMs":5000,"endRecordingMs":6000}
            {"id":"l1","timestamp":"0:02","text":"What's that","speaker":{"id":3,"source":"mic","name":null},"startRecordingMs":2000,"endRecordingMs":3000}
            {"id":"x","timestamp":"0:07","marker":"paused"}
            """)
        try Data("""
            {"prefs":{"sessionId":"SECRET","user":{"email":"SECRET","uuid":"SECRET","accessToken":"SECRET","shortcuts":{"59+63":"lens","63":"ptt"},"selectedLanguages":["en","fr"],
            "enableSounds":false,"openAtLogin":true,"personalizationStyles":{"work":"formal"},"autoCleanup":{"level":"light"},
            "polishInstructions":{"default":{"concise":true},"custom":{"a":"Use short words"}},"overrideAudioDeviceId":"b",
            "rankedAudioDevices":[{"deviceId":"default","name":"Default"},{"deviceId":"a","name":"Desk Mic"},{"deviceId":"b","name":"Headset"}],
            "notetakerTranscriptRetention":"never_delete"}}}
            """.utf8).write(to: folder.url.appending(path: "config.json"))
    }

    func transcript(_ meeting: String, _ name: String, _ lines: String) throws {
        let place = folder.url.appending(path: "meetings/\(meeting)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data(lines.utf8).write(to: place.appending(path: "\(name).ndjson"))
    }

    /// Speaker 2 is you, by contact and not by name. Speaker 1 was guessed one way and corrected by hand. 3 is only a number, 4 isn't listed.
    static let voices = """
        {"people":{"contact-me":{"name":"Fern Woods","contactId":"me","origin":"self"},"voice-0-dom":{"name":"Fern","contactId":"me","origin":"platform"},
        "contact-r":{"name":"Reed Marsh","contactId":"r","origin":"user"},"voice-1-llm":{"name":"Wrong Guess","contactId":"w","origin":"llm"}},
        "assignments":{"1":{"user":"contact-r","dom":null,"mic":null,"llm":"voice-1-llm"},"2":{"user":null,"dom":"voice-0-dom","mic":null,"llm":null},
        "3":{"user":null,"dom":null,"mic":null,"llm":null}},"rooms":[]}
        """
}
