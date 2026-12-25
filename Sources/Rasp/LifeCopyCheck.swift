import Engines
import Foundation
import LibraryStore
import Meetings
import PillCore

/// Sends a copy of a real library to a throwaway database on this Mac, to find anything in it that would be refused
/// or changed on the way. It says how many, never what's in them. Made-up meetings can't show that.
extension Check {
    func lifeCopy(line: String, cookie: String, copy: URL) async throws -> Bool {
        guard let hub = LifeHub(line: line), hub.address.host() == "127.0.0.1" else { print("FAIL only a database on this Mac"); return false }
        guard !copy.path(percentEncoded: false).contains("/Application Support/") else { print("FAIL that's the real library, not a copy"); return false }
        let folder = FileManager.default.temporaryDirectory.appending(path: "life-copy-\(UUID().uuidString)"), file = folder.appending(path: "library.sqlite")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: copy, to: file)
        let name = "life-copy-\(UUID().uuidString)", settings = UserDefaults(suiteName: name)!, keys = KeyStore(service: name)
        defer { settings.removePersistentDomain(forName: name); try? keys.remove(for: "life-os") }

        let studio = Studio(dictation: Dictation(), settings: settings, wispr: WisprImport(folder: folder.appending(path: "no Wispr")), keys: keys, file: file, isForReal: false)
        studio.life.every = .milliseconds(200)
        await studio.open()
        guard let library = studio.library else { print("FAIL the copy doesn't open"); return false }
        studio.model.actions.connectLife(line)
        var left = Int.max
        for _ in 0 ..< 500 {
            try? await Task.sleep(for: .milliseconds(200))
            guard case .on = studio.model.life else { continue }
            left = try await library.errands().waiting
            if left == studio.life.declined.count { break }
        }

        let meetings = try await library.meetings(before: nil, limit: 100_000)
        var there = 0, same = 0, lines = 0, linesThere = 0, notes = 0, notesThere = 0
        for meeting in meetings {
            let mine = try await library.lines(of: meeting.id)
            lines += mine.count
            if meeting.notes?.isEmpty == false { notes += 1 }
            var request = URLRequest(url: hub.address.appending(path: "api/v1/meetings").appending(path: meeting.id.uuidString.lowercased()))
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let sent = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["meeting"] as? [String: Any] else { continue }
            there += 1
            let said = sent["transcript"] as? [[String: Any]] ?? []
            linesThere += said.count
            if (sent["notes"] as? String)?.isEmpty == false { notesThere += 1 }
            // One without a name is called this on both sides.
            let title = meeting.name
            if sent["title"] as? String == title, said.compactMap({ $0["text"] as? String }) == mine.map(\.text) { same += 1 }
        }
        print("meetings \(meetings.count), there \(there), word for word \(same), refused \(studio.life.declined.count), left \(left)")
        print("lines \(lines), there \(linesThere); with notes \(notes), there \(notesThere)")
        let ok = there == meetings.count && same == there && linesThere == lines && notesThere == notes && left == 0
        print(ok ? "ok   everything arrives" : "FAIL something didn't arrive as it is here")
        return ok
    }
}
