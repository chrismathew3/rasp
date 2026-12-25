import Foundation
import LibraryStore
import PillCore
import Testing

/// Run with: BENCH=1 swift test -c release --filter Benchmark
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BENCH"] != nil)) struct Benchmark {
    /// 50,000 dictations and 500 meetings of 600 lines.
    @Test func searchStaysInstant() async throws {
        let folder = try Folder()
        let library = try SQLiteLibrary(at: folder.file)
        var words = try Words()
        let clock = ContinuousClock(), now = Date.now
        let filled = try await clock.measure {
            for batch in 0..<100 {
                try await library.save((0..<500).map {
                    let text = words.sentence(35), i = batch * 500 + $0
                    return Dictation(date: now - Double(i) * 700, heard: text, text: text, seconds: 12, origin: .wispr, originID: "\(i)")
                })
            }
            print("dictations in", Date.now.timeIntervalSince(now))
            for i in 0..<500 {
                let meeting = Meeting(title: words.sentence(5), start: now - Double(i) * 70_000, end: now, notes: words.sentence(300))
                try await library.save(meeting)
                try await library.setLines((0..<600).map {
                    Line(meetingID: meeting.id, voice: $0 % 2 == 0 ? .me : .other(number: 1, name: nil), start: Double($0) * 5, end: Double($0) * 5 + 4, text: words.sentence(14))
                }, of: meeting.id)
            }
        }
        let size = try FileManager.default.attributesOfItem(atPath: folder.file.path)[.size] as! Int
        print("filled in \(filled), \(size / 1_000_000) MB")
        for query in ["s", "co", "con", "cont", "over", "inter", words.word(0), words.word(0) + " " + words.word(1), words.word(3) + " " + words.word(5) + " un", words.word(2999), (0..<5).map(words.word).joined(separator: " "), "nothinglikethis"] {
            var times: [Duration] = [], count = 0
            for _ in 0..<5 { times.append(try await clock.measure { count = try await library.search(query, limit: 50).count }) }
            print("\(query): \(count) hits, first \(times[0]), typical \(times.sorted()[2])")
            #expect(times.max()! < .milliseconds(100), "\(query)")
        }
    }

    /// A year of heavy use: 15,000 dictations and 250 meetings of 400 lines.
    @Test func aYearOfWisprComesOverQuickly() async throws {
        let wispr = try FakeWispr(), folder = try Folder()
        var words = try Words()
        wispr.db.run("BEGIN")
        for i in 0..<15_000 {
            let text = words.sentence(50), at = "strftime('%Y-%m-%d %H:%M:%f +00:00', 1770000000 + \(i * 2000), 'unixepoch')"
            wispr.db.run("INSERT INTO History VALUES('d\(i)', '\(text)', '\(text)', NULL, \(at), zeroblob(20000), 'formatted', 'com.example.Mail', NULL, 20, 'en', 0)")
        }
        for i in 0..<250 {
            let id = UUID().uuidString.lowercased()
            wispr.db.run("""
                INSERT INTO Meetings(id, title, createdAt, isDeleted, finalized, endedAt, participantNames, summary, speakerMap)
                VALUES('\(id)', '\(words.sentence(4))', strftime('%Y-%m-%d %H:%M:%f +00:00', 1770000000 + \(i * 120_000), 'unixepoch'), 0, 1, \((1_770_002_000 + i * 120_000) * 1000), '["A","B"]', '\(words.sentence(300))', '\(FakeWispr.voices)')
                """)
            try wispr.transcript(id, "refined", (0..<400).map {
                "{\"id\":\"\($0)\",\"timestamp\":\"\($0 * 5 / 60):\($0 * 5 % 60)\",\"text\":\"\(words.sentence(14))\",\"speaker\":{\"id\":\($0 % 3 + 1),\"source\":\"refined\",\"name\":null}}"
            }.joined(separator: "\n"))
        }
        wispr.db.run("COMMIT")

        let library = try SQLiteLibrary(at: folder.file), importer = WisprImport(folder: wispr.folder.url), clock = ContinuousClock()
        var found: WisprImport.Found?, one: WisprImport.Report?, two: WisprImport.Report?
        let look = await clock.measure { found = await importer.look() }
        let busy = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        let first = try await clock.measure { one = try await importer.run(into: library) }
        let worked = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - busy) / 1e9
        let second = try await clock.measure { two = try await importer.run(into: library) }
        print("look \(look), import \(first) (\(worked) seconds of processor time), import again \(second)")
        #expect((found?.dictations, one?.meetings.brought, two?.dictations.alreadyHere) == (15_000, 250, 15_000))
        #expect(first < .seconds(10))
    }
}

/// Nonsense made of real English words, a few very common and most of them rare, so beginnings of words behave as they do in real speech.
struct Words {
    private var random = SystemRandomNumberGenerator()
    private let all: [Substring]
    init() throws {
        let words = try String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8).split(separator: "\n")
        all = stride(from: 0, to: words.count, by: 12).map { words[$0 * 7919 % words.count] }
    }
    mutating func sentence(_ count: Int) -> String {
        (0..<count).map { _ in all[Int(pow(Double.random(in: 0..<1, using: &random), 3) * Double(all.count))] }.joined(separator: " ")
    }
    /// The word that is `rank`th most common.
    func word(_ rank: Int) -> String { String(all[rank]) }
}
