import Engines
import Foundation
import LibraryStore
import Meetings
import PillCore

/// Sending meetings to a real database that's running on this Mac behind a server, and reading them back as its owner would.
/// Every meeting is made up, and the library, settings and Keychain entry are this check's own.
extension Check {
    func life(line: String, cookie: String) async throws -> Bool {
        guard let hub = LifeHub(line: line), hub.address.host() == "127.0.0.1" else { print("FAIL only a database on this Mac"); return false }
        let file = FileManager.default.temporaryDirectory.appending(path: "life-check-\(UUID().uuidString)").appending(path: "library.sqlite")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let name = "life-check-\(UUID().uuidString)", settings = UserDefaults(suiteName: name)!, keys = KeyStore(service: name)
        defer { settings.removePersistentDomain(forName: name); try? keys.remove(for: "life-os") }
        let nowhere = WisprImport(folder: file.deletingLastPathComponent().appending(path: "no Wispr"))
        func make() -> Studio {
            let studio = Studio(dictation: Dictation(), settings: settings, wispr: nowhere, keys: keys, file: file, isForReal: false)
            studio.life.every = .milliseconds(150)
            return studio
        }
        func wait(_ what: () async throws -> Bool) async rethrows -> Bool {
            for _ in 0 ..< 150 { if try await what() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            return false
        }
        var passed = true
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { print(ok ? "ok  " : "FAIL", name, ok ? "" : detail); passed = passed && ok }
        /// Asks it the way its owner's browser does.
        func read(_ path: String) async throws -> (status: Int, json: [String: Any]) {
            var request = URLRequest(url: hub.address.appending(path: "api/v1/meetings").appending(path: path))
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            let (data, response) = try await URLSession.shared.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
        }
        func find(_ id: UUID) async throws -> [String: Any]? { try await read(id.uuidString.lowercased()).json["meeting"] as? [String: Any] }
        func isUpToDate(_ studio: Studio) async throws -> Bool {
            guard case .on(let life) = studio.model.life, life.trouble == nil, life.waiting == 0, let library = studio.library else { return false }
            return try await library.errands().waiting == 0
        }
        func trouble(_ studio: Studio) -> String? {
            switch studio.model.life { case .off(let problem): problem; case .on(let life): life.trouble; case .checking: nil }
        }

        // Three meetings from before it was connected.
        let line1 = UUID(), garden = Meeting(title: "Garden plans", start: .now.addingTimeInterval(-7200), end: .now.addingTimeInterval(-5400), people: [Person(name: "Rosa Lindqvist")],
                                             jotted: "ask about frost", notes: "## Decided\n- The fig goes by the south wall [[line:\(line1.uuidString)]]", writer: "Claude")
        let call = Meeting(title: "Phone call at 9:12", start: .now.addingTimeInterval(-90_000), end: .now.addingTimeInterval(-89_000), app: MeetingDetector.phone)
        let old = Meeting(title: "Bench talk", start: .now.addingTimeInterval(-900_000), end: .now.addingTimeInterval(-899_000), origin: .wispr, originID: "made-up")
        let library = try SQLiteLibrary(at: file)
        for each in [garden, call, old] { try await library.save(each) }
        try await library.setLines([Line(id: line1, meetingID: garden.id, voice: .me, start: 0, end: 3, text: "Where should the fig go?"),
                                    Line(meetingID: garden.id, voice: .other(number: 1, name: "Rosa Lindqvist"), start: 3.5, end: 8, text: "By the south wall, it keeps the warmth.")], of: garden.id)

        let first = make(), before = (try await read("").json["total"] as? Int) ?? 0
        await first.open()
        check("off until it's connected", first.model.life == .off())
        first.model.actions.connectLife("not the line")
        check("something else is turned away", await wait { trouble(first)?.contains("isn’t the line") == true })
        first.model.actions.connectLife("\(hub.address.absoluteString)/#hos_\(String(repeating: "x", count: 43))")
        check("so is a key it doesn't know", await wait { trouble(first)?.contains("didn’t accept") == true }, "\(first.model.life)")
        check("and nothing went anywhere", (try await read("").json["total"] as? Int) == before)

        first.model.actions.connectLife(line)
        check("connects, and sends what was already here", try await wait { try await isUpToDate(first) }, "\(first.model.life)")
        check("all three are there", (try await read("").json["total"] as? Int) == before + 3)
        let sent = try await find(garden.id), said = sent?["transcript"] as? [[String: Any]]
        check("with the transcript and who said it", said?.compactMap { $0["who"] as? String } == ["You", "Rosa Lindqvist"], "\(sent ?? [:])")
        check("the notes, without marks only this app reads", (sent?["notes"] as? String) == "## Decided\n- The fig goes by the south wall", "\(sent?["notes"] ?? "none")")
        check("and what was typed", sent?["jotted"] as? String == "ask about frost")
        let sentCall = try await find(call.id)
        check("a phone call is one there too", sentCall?["kind"] as? String == "phone", "\(sentCall ?? [:])")
        check("the key is in the Keychain and not in the settings", try keys.key(for: "life-os") == hub.key && settings.persistentDomain(forName: name)?.values.contains { "\($0)".contains("hos_") } == false)

        first.model.actions.rename(garden.id, "The garden")
        check("a new name follows", try await wait { try await find(garden.id)?["title"] as? String == "The garden" })

        // One that's still going, then ends.
        var going = Meeting(title: "Still going")
        try await library.save(going)
        try await library.append(Line(meetingID: going.id, voice: .me, start: 0, end: 1, text: "Hello"))
        try await Task.sleep(for: .milliseconds(700))
        check("one that's still being recorded stays here", try await find(going.id) == nil)
        first.undecided.insert(going.id)
        going.end = .now
        try await library.save(going)
        try await Task.sleep(for: .milliseconds(700))
        check("so does a call nobody has decided on", try await find(going.id) == nil)
        first.undecided.remove(going.id)
        check("then it goes", try await wait { try await find(going.id) != nil })

        // A phone call that ended with the window open: it can still be deleted or carried on with, so it isn't settled yet.
        let fresh = Meeting(title: "Phone call at 3:40", end: .now, app: MeetingDetector.phone)
        first.model.meetings.insert(fresh, at: 0)
        first.model.justStopped = fresh.id
        try await library.save(fresh)
        try await Task.sleep(for: .milliseconds(700))
        check("a phone call that only just ended waits too", try await find(fresh.id) == nil)
        first.model.actions.delete(.meeting(fresh.id))
        try await Task.sleep(for: .milliseconds(700))
        let wentAnyway = try await find(fresh.id) != nil, isStillHere = try await library.meeting(fresh.id) != nil
        check("and deleted by then, it never went", !wentAnyway && !isStillHere)

        first.model.actions.keepHere(old.id, true)
        check("“Keep only on this Mac” takes it back", try await wait { try await read(old.id.uuidString.lowercased()).status == 404 })
        try await library.setLines([Line(meetingID: old.id, voice: .me, start: 0, end: 1, text: "Private")], of: old.id)
        try await Task.sleep(for: .milliseconds(700))
        check("and it stays away when it changes", try await find(old.id) == nil)
        first.model.actions.keepHere(old.id, false)
        check("until that's undone", try await wait { try await find(old.id) != nil })

        first.model.actions.delete(.meeting(going.id))
        check("deleting here deletes there", try await wait { try await find(going.id) == nil })
        _ = try await wait { try await isUpToDate(first) }

        // Quitting while a phone call is being turned down.
        first.leaving[call.id] = Task {}
        await first.finish()
        first.life.rounds?.cancel()
        check("a call that was turned down is gone even if the app closes first", try await library.meeting(call.id) == nil)

        // Offline from the start, then back.
        settings.set("http://127.0.0.1:9", forKey: "LifeOS")
        let second = make()
        await second.open()
        check("when it can't be reached, it says so and waits", await wait { trouble(second)?.contains("Can’t reach") == true }, "\(second.model.life)")
        second.life.rounds?.cancel()
        settings.set(hub.address.absoluteString, forKey: "LifeOS")
        let third = make()
        await third.open()
        check("back again, it catches up by itself", try await wait { try await isUpToDate(third) }, "\(third.model.life)")
        check("and what was deleted meanwhile is gone there", try await find(call.id) == nil)

        // Disconnected, changed, connected again.
        third.model.actions.disconnectLife()
        check("disconnecting forgets the key", try keys.key(for: "life-os") == nil && third.model.life == .off())
        third.model.actions.rename(garden.id, "Away from home")
        try await Task.sleep(for: .milliseconds(900))
        check("and sends nothing", try await find(garden.id)?["title"] as? String == "The garden")
        third.model.actions.connectLife(line)
        check("connecting again catches up", try await wait { try await find(garden.id)?["title"] as? String == "Away from home" })
        _ = try await wait { try await isUpToDate(third) }
        third.life.rounds?.cancel()

        // The key was revoked while the app was closed.
        try keys.save("hos_" + String(repeating: "y", count: 43), for: "life-os")
        let last = make()
        await last.open()
        try await library.save(Meeting(title: "One more", end: .now))
        check("a key that stopped working is said, with a place to paste a new one", await wait { if case .on(let life) = last.model.life { life.needsLine && life.waiting == 1 } else { false } }, "\(last.model.life)")
        last.model.actions.connectLife(line)
        check("and a new line puts it right", try await wait { try await isUpToDate(last) }, "\(last.model.life)")
        last.model.actions.disconnectLife()
        return passed
    }
}
