import AppKit
import PillCore

/// How Wispr Flow lays out its files, checked against version 195 of its database.
final class WisprFiles {
    struct Pile<T> { var taken: [T] = [], skipped: [WisprImport.Skip: Int] = [:] }
    struct FoundMeeting { var meeting: Meeting, voices: String?, withheld: Bool }

    private let folder: URL
    private let db: Database
    private var appNames: [String: String] = [:]

    init(_ folder: URL) throws {
        self.folder = folder
        let copy = URL.temporaryDirectory.appending(path: "wispr-\(UUID().uuidString)")
        // Gone from the disk's listing as soon as it's open, so not even a crash can leave a copy of someone's words lying around.
        defer { try? FileManager.default.removeItem(at: copy) }
        db = try Self.snapshot(of: folder, in: copy)
        // Folds recent changes into the main file, so nothing needs to be found by name again. No need to wait for the disk with a copy.
        try db.script("PRAGMA synchronous = OFF; PRAGMA journal_mode = DELETE")
    }

    /// Even opening a live SQLite file to read it can leave files beside it, so we read a private copy instead. On a Mac disk the copy
    /// is instant and takes no space. If Wispr tidied its recent changes into the main file partway through, the two halves might not
    /// match, so we take them again.
    private static func snapshot(of folder: URL, in copy: URL) throws -> Database {
        let files = FileManager.default, main = folder.appending(path: "flow.sqlite").path
        guard files.fileExists(atPath: main) else { throw Plain("Wispr Flow isn't on this Mac.") }
        try files.createDirectory(at: copy, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for _ in 0..<20 {
            let before = stamp(main)
            for ending in ["", "-wal", "-journal"] {
                let target = copy.appending(path: "flow.sqlite" + ending).path
                try? files.removeItem(atPath: target)
                // The helper files come and go with Wispr, so a missing one is fine.
                do { try files.copyItem(atPath: main + ending, toPath: target) } catch { if ending == "" { throw error } }
            }
            if stamp(main) == before { return try Database(copy.appending(path: "flow.sqlite")) }
            usleep(50_000)
        }
        throw Plain("Wispr Flow is busy saving. Try again in a moment.")
    }

    private static func stamp(_ path: String) -> [Int] {
        var info = stat()
        guard stat(path, &info) == 0 else { return [] }
        return [Int(info.st_ino), Int(info.st_size), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
    }

    // MARK: The database

    /// Reads the columns asked for. One that this version of Wispr doesn't have comes back empty. `date:` turns Wispr's written dates into numbers.
    private func pile<T>(_ table: String, _ columns: [String], _ read: (Row) throws(WisprImport.Skip) -> T) throws -> Pile<T> {
        let there = Set(try db.rows("SELECT name FROM pragma_table_info(?)", [table]) { $0.text(0) ?? "" })
        guard !there.isEmpty else { return Pile() }
        let wanted = columns.map {
            let name = $0.replacing("date:", with: "")
            return !there.contains(name) ? "NULL" : name == $0 ? "\"\(name)\"" : "unixepoch(\"\(name)\", 'subsec')"
        }
        var pile = Pile<T>()
        _ = try db.rows("SELECT \(wanted.joined(separator: ", ")) FROM \(table)") { row in
            do throws(WisprImport.Skip) { pile.taken.append(try read(row)) } catch { pile.skipped[error, default: 0] += 1 }
        }
        return pile
    }

    func dictations() throws -> Pile<Dictation> {
        try pile("History", ["transcriptEntityId", "date:timestamp", "asrText", "formattedText", "editedText", "status", "isArchived", "app", "duration", "language"]) {
            row throws(WisprImport.Skip) in
            let status = row.text(5) ?? ""
            if status == "dismissed" { throw .dismissed }
            if status.contains("fail") || status.contains("error") { throw .failed }
            if row.int(6) == 1 { throw .archived }
            // When formatting didn't run, what was heard is what was pasted.
            guard let text = [3, 4, 2].lazy.compactMap({ row.text($0) }).first(where: { !$0.isBlank }) else { throw .empty }
            guard let date = row.time(1) else { throw .unreadable }
            return Dictation(date: date, heard: row.text(2) ?? text, text: text, app: row.text(7).map { AppRef(id: $0, name: appName($0)) },
                             seconds: row.double(8) ?? 0, language: row.text(9), origin: .wispr, originID: row.text(0))
        }
    }

    func meetings() throws -> Pile<FoundMeeting> {
        try pile("Meetings", ["id", "title", "date:createdAt", "endedAt", "recordedMs", "participantNames", "notes", "summary", "speakerMap",
                              "isDeleted", "isTourDemo", "finalized", "calendarEventExternalId", "contentWithheld"]) { row throws(WisprImport.Skip) in
            if row.int(9) == 1 { throw .deleted }
            if row.int(10) == 1 { throw .builtIn }
            if row.int(11) == 0, row.int(3) == nil { throw .unfinished }
            guard let start = row.time(2) else { throw .unreadable }
            // A meeting with no end would look like it's still being recorded.
            let end = row.double(3).map { Date(timeIntervalSince1970: $0 / 1000) } ?? start + (row.double(4) ?? 0) / 1000
            let people = (json(row.text(5)) as? [String] ?? []).map { Person(name: $0) }
            let notes = row.text(7).flatMap { $0.isBlank ? nil : $0 }
            return FoundMeeting(meeting: Meeting(title: row.text(1) ?? "", start: start, end: max(start, end), people: people, jotted: row.text(6) ?? "",
                                                 notes: notes, eventID: row.text(12), origin: .wispr, originID: row.text(0)),
                                voices: row.text(8), withheld: row.int(13) == 1)
        }
    }

    /// Wispr's loose notes become meetings with only typed notes in them, which keeps their title and makes them searchable.
    func notes() throws -> Pile<Meeting> {
        try pile("Notes", ["id", "title", "date:createdAt", "content", "isDeleted"]) { row throws(WisprImport.Skip) in
            if row.int(4) == 1 { throw .deleted }
            guard let text = row.text(3), !text.isBlank else { throw .empty }
            guard let date = row.time(2) else { throw .unreadable }
            return Meeting(title: row.text(1) ?? "", start: date, end: date, jotted: text, origin: .wispr, originID: row.text(0))
        }
    }

    func terms() throws -> Pile<Term> {
        try pile("Dictionary", ["id", "phrase", "replacement", "isSnippet", "isDeleted", "source"]) { row throws(WisprImport.Skip) in
            if row.int(4) == 1 { throw .deleted }
            if row.text(5) == "default" { throw .builtIn }
            guard let said = row.text(1), !said.isBlank else { throw .empty }
            let written = row.text(2) ?? ""
            return Term(kind: row.int(3) == 1 ? .snippet : .word, said: said, written: written.isBlank ? said : written, origin: .wispr, originID: row.text(0))
        }
    }

    // MARK: Transcripts

    /// Empty when there's no transcript on this Mac. The refined transcript is the better one but only knows the second each line began, so
    /// exact times come from the live one where the same line is in both.
    func lines(_ found: FoundMeeting, as meeting: UUID) -> [Line] {
        let live = raw(found, "live"), refined = raw(found, "refined")
        let exact = Dictionary(live.map { ($0["id"] as? String ?? "", $0) }) { a, _ in a }
        let voices = Voices(json(found.voices))
        var lines: [Line] = []
        for spoken in refined.isEmpty ? live : refined {
            let timed = exact[spoken["id"] as? String ?? ""]
            let start = (timed?["startRecordingMs"] as? Double).map { $0 / 1000 } ?? Self.seconds(spoken["timestamp"]) ?? lines.last?.start ?? 0
            let end = (timed?["endRecordingMs"] as? Double).map { $0 / 1000 } ?? -1
            lines.append(Line(meetingID: meeting, voice: voices.who(spoken["speaker"] as? [String: Any] ?? [:]), start: start, end: end,
                              text: spoken["text"] as? String ?? ""))
        }
        lines.sort { $0.start < $1.start }
        // With no end of its own, a line lasts until the next one starts.
        let length = found.meeting.end.map { $0.timeIntervalSince(found.meeting.start) } ?? 0
        for i in lines.indices where lines[i].end < lines[i].start {
            lines[i].end = max(lines[i].start, i + 1 < lines.count ? lines[i + 1].start : length)
        }
        return lines
    }

    private func raw(_ found: FoundMeeting, _ name: String) -> [[String: Any]] {
        guard let id = found.meeting.originID, UUID(uuidString: id) != nil,
              let data = try? Data(contentsOf: folder.appending(path: "meetings/\(id)/\(name).ndjson")) else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .filter { ($0["text"] as? String)?.isBlank == false }
    }

    /// "4:07" or "1:02:03" as seconds.
    private static func seconds(_ time: Any?) -> Double? {
        guard let parts = (time as? String)?.split(separator: ":").map({ Double($0) }), !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
    }

    /// Who's talking. In a refined transcript, speakers are numbered and `assignments` points each number at someone in `people`; you're
    /// the one whose contact matches the entry marked "self". In a live one, your side is "mic" and everyone else is "system".
    private struct Voices {
        private let people: [String: [String: Any]], assigned: [String: [String: Any]], me: [String: Any]?

        init(_ map: Any?) {
            let map = map as? [String: Any]
            people = map?["people"] as? [String: [String: Any]] ?? [:]
            assigned = map?["assignments"] as? [String: [String: Any]] ?? [:]
            me = people.values.first { $0["origin"] as? String == "self" }
        }

        func who(_ speaker: [String: Any]) -> Line.Voice {
            let number = (speaker["id"] as? Int) ?? (speaker["id"] as? String).flatMap { Int($0) }
            switch speaker["source"] as? String {
            case "mic": return .me
            case "system":
                // Wispr sometimes puts your own name on the other side's sound. That's never right, so it's dropped.
                let name = speaker["name"] as? String
                return .other(number: number.map { $0 > 1000 ? $0 - 1000 : $0 }, name: name == me?["name"] as? String ? nil : name)
            default:
                // What the person chose themself wins, then what the call showed, then guesses.
                let choices = number.flatMap { assigned["\($0)"] } ?? [:]
                let person = ["user", "dom", "mic", "llm"].lazy.compactMap { choices[$0] as? String }.compactMap { people[$0] }.first
                if let contact = person?["contactId"] as? String, contact == me?["contactId"] as? String { return .me }
                return .other(number: number, name: (person?["name"] ?? speaker["name"]) as? String)
            }
        }
    }

    // MARK: Settings

    /// Takes only the settings named here. Everything else in that file, sign-in details included, is never looked at.
    func settings() -> ImportedSettings? {
        guard let data = try? Data(contentsOf: folder.appending(path: "config.json")),
              let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let user = (all["prefs"] as? [String: Any])?["user"] as? [String: Any] else { return nil }
        var s = ImportedSettings()
        s.shortcuts = (user["shortcuts"] as? [String: String] ?? [:]).map { .init(keys: $0.key.split(separator: "+").compactMap { Int($0) }, action: $0.value) }
            .filter { !$0.keys.isEmpty }.sorted { $0.action < $1.action }
        s.languages = user["selectedLanguages"] as? [String] ?? []
        s.playsSounds = user["enableSounds"] as? Bool
        s.opensAtLogin = user["openAtLogin"] as? Bool
        s.hidesBar = user["hideFlowBarPermanently"] as? Bool
        s.detectsMeetings = user["autoDetectMeetingsEnabled"] as? Bool
        s.learnsWords = user["shouldAutoLearnWords"] as? Bool
        s.styles = user["personalizationStyles"] as? [String: String] ?? [:]
        s.cleanup = (user["autoCleanup"] as? [String: Any])?["level"] as? String
        let polish = user["polishInstructions"] as? [String: Any]
        s.polishRules = polish?["default"] as? [String: Bool] ?? [:]
        s.polishInstructions = (polish?["custom"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.compactMap { $0.value as? String }
        s.keepsTranscripts = user["notetakerTranscriptRetention"] as? String
        // Wispr's microphone ids only mean something inside Wispr, so go by name, with the chosen one first.
        let microphones = (user["rankedAudioDevices"] as? [[String: Any]] ?? []).filter { $0["deviceId"] as? String != "default" }
        let chosen = microphones.filter { $0["deviceId"] as? String == user["overrideAudioDeviceId"] as? String }
        for name in (chosen + microphones).compactMap({ $0["name"] as? String }) where !s.microphones.contains(name) { s.microphones.append(name) }
        return s
    }

    // MARK: Helpers

    private func json(_ text: String?) -> Any? { text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } }

    /// Wispr keeps only an app's id. The Mac knows its name if it's still installed.
    private func appName(_ id: String) -> String {
        if let known = appNames[id] { return known }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url?.deletingPathExtension().lastPathComponent ?? id.split(separator: ".").last.map(String.init) ?? id
        appNames[id] = name
        return name
    }
}

private extension Row {
    func time(_ i: Int32) -> Date? { double(i).map(Date.init(timeIntervalSince1970:)) }
}
