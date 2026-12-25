import CryptoKit
import Foundation
import PillCore

/// The library as plain files anyone can open.
public enum Markdown {
    public static func meeting(_ meeting: Meeting, lines: [Line], zone: TimeZone = .current) -> String {
        var parts = ["---", "title: \(quoted(title(meeting)))", "date: \(meeting.start.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone)))"]
        if !meeting.people.isEmpty { parts.append("people:"); parts += meeting.people.map { "  - \(quoted($0.name))" } }
        parts += ["---", "", "# \(title(meeting))", ""]
        if !meeting.jotted.isBlank { parts += ["## My notes", "", meeting.jotted, ""] }
        if let notes = meeting.notes, !notes.isBlank { parts += ["## Notes", "", timed(notes, lines), ""] }
        if !lines.isEmpty { parts += ["## Transcript", ""] }
        for line in lines { parts += ["**\(name(line.voice))** (\(clock(line.start))): \(line.text.oneLine)", ""] }
        return parts.joined(separator: "\n")
    }

    /// Everything said on one day, earliest first.
    public static func day(_ dictations: [Dictation], zone: TimeZone = .current) -> String {
        let said = dictations.sorted { $0.date < $1.date }
        let day = said.first.map { stamp($0.date, zone) } ?? ""
        var parts = ["---", "date: \(day)", "---", "", "# Dictations, \(day)", ""]
        for d in said {
            let time = d.date.formatted(Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: zone, calendar: .init(identifier: .gregorian)))
            parts += ["## \(time)" + (d.app.map { ", \($0.name)" } ?? ""), "", d.text, ""]
        }
        return parts.joined(separator: "\n")
    }

    /// Notes point at transcript lines by id, which means nothing in a file. Give the time it was said instead.
    private static func timed(_ notes: String, _ lines: [Line]) -> String {
        let starts = Dictionary(lines.map { ($0.id, $0.start) }) { first, _ in first }
        return notes.replacing(/[ \t]*\[\[line:[0-9A-Fa-f-]{36}\]\](?:[ \t]*\[\[line:[0-9A-Fa-f-]{36}\]\])*/) { run in
            var times: [String] = []
            for id in run.output.matches(of: /[0-9A-Fa-f-]{36}/) {
                if let start = UUID(uuidString: String(id.output)).flatMap({ starts[$0] }), !times.contains(clock(start)) { times.append(clock(start)) }
            }
            return times.isEmpty ? "" : " (\(times.joined(separator: ", ")))"
        }
    }

    static func title(_ meeting: Meeting) -> String { meeting.name.oneLine }
    static func stamp(_ date: Date, _ zone: TimeZone) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day()) }

    /// The title as a file name that's safe on any disk.
    static func fileName(_ title: String) -> String {
        let kept = title.unicodeScalars.map { c -> Character in
            switch c.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: " "
            default: #"/\:*?"<>|"#.unicodeScalars.contains(c) ? "-" : Character(c)
            }
        }
        var name = String(kept).oneLine
        while name.utf8.count > 150 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces.union(["."]))
        return name.isEmpty ? "Untitled meeting" : name
    }

    private static func name(_ voice: Line.Voice) -> String {
        switch voice {
        case .me: "Me"
        case .other(_, let name?) where !name.isBlank: name
        case .other(let number?, _): "Voice \(number)"
        case .other: "Someone else"
        }
    }

    private static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.isFinite ? max(0, seconds) : 0).formatted(.time(pattern: seconds < 3600 ? .minuteSecond : .hourMinuteSecond))
    }

    /// A JSON string is also a valid YAML one, whatever is in it.
    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}

public extension Library {
    /// Writes every meeting and every day of dictation into `folder`, and returns how many files that is.
    /// Run it again to bring the folder up to date. Files it didn't write, or that have been changed since, are left alone.
    @concurrent @discardableResult
    func exportAll(to folder: URL) async throws -> Int {
        var out = try Exporter(folder)
        let zone = TimeZone.current
        for meeting in try await meetings(before: nil, limit: .max).reversed() {
            try Task.checkCancellation()
            let text = Markdown.meeting(meeting, lines: try await lines(of: meeting.id), zone: zone)
            try out.write(text, "Meetings", Markdown.stamp(meeting.start, zone) + " " + Markdown.fileName(Markdown.title(meeting)))
        }
        for (day, said) in Dictionary(grouping: try await dictations(before: nil, limit: .max), by: { Markdown.stamp($0.date, zone) }).sorted(by: { $0.key < $1.key }) {
            try out.write(Markdown.day(said, zone: zone), "Dictations", day)
        }
        try out.finish()
        return out.used.count
    }
}

/// Remembers a fingerprint of each file it wrote, so it can tell its own files from everyone else's.
private struct Exporter {
    let folder: URL
    var written: [String: String]
    var used: Set<String> = []
    private var record: URL { folder.appending(path: ".exported.json") }

    init(_ folder: URL) throws {
        self.folder = folder
        for name in ["Meetings", "Dictations"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        written = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: ".exported.json")))) ?? [:]
    }

    mutating func write(_ text: String, _ place: String, _ name: String) throws {
        let data = Data(text.utf8)
        for copy in 1... {
            let path = "\(place)/\(name)\(copy == 1 ? "" : " \(copy)").md", file = folder.appending(path: path)
            // Mac disks treat "Plan" and "plan" as the same file.
            guard !used.contains(path.lowercased()) else { continue }
            if let there = try? Data(contentsOf: file) {
                guard Self.print(there) == written[path] || there == data else { continue }
                if there != data { try data.write(to: file, options: .atomic) }
            } else {
                do { try data.write(to: file, options: .withoutOverwriting) } catch CocoaError.fileWriteFileExists { continue }
            }
            used.insert(path.lowercased())
            written[path] = Self.print(data)
            return
        }
    }

    func finish() throws { try JSONEncoder().encode(written).write(to: record, options: .atomic) }

    private static func print(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
    var oneLine: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
