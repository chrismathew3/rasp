import AppKit
import Engines
import LibraryStore
import Meetings
import PillCore

/// Sending the meetings someone keeps to a database of their own. Notes and transcripts go, never the sound, and never what was dictated.
/// What has to be sent is worked out by the library, so all that's decided here is when.
struct Life {
    var hub: LifeHub?
    var rounds: Task<Void, Never>?
    var pause: Task<Void, Never>?
    /// Ones the hub wouldn't have. They're tried again when they change, or the next time the app opens.
    var declined: [UUID: Meeting] = [:]
    var failures = 0
    /// How often to look for something new. Checks look more often.
    var every: Duration = .seconds(20)
}

extension Studio {
    /// Named after the first database this was made for. Changing either would cut off the ones that are connected.
    private static let keyName = "life-os", addressName = "LifeOS"

    func connectLife() {
        model.actions.connectLife = { [weak self] line in Task { await self?.connectLife(with: line) } }
        model.actions.disconnectLife = { [weak self] in self?.disconnectLife() }
        model.actions.openLife = { [weak self] in
            guard let self, case .on(let now) = model.life,
                  let address = life.hub?.address ?? settings.string(forKey: Self.addressName).flatMap(URL.init(string:)) else { return }
            // A key that stopped working is replaced in its Settings.
            NSWorkspace.shared.open(address.appending(path: now.needsLine ? "settings" : "meetings"))
        }
        model.actions.keepHere = { [weak self] id, stays in
            guard let self else { return }
            if stays { model.keptHere.insert(id) } else { model.keptHere.remove(id) }
            store { [weak self] in
                try await $0.keepHere(id, stays)
                self?.lookNow()
            }
        }
    }

    /// At launch, once the library is open and cut-off recordings are mended.
    func startLife() async {
        guard life.hub == nil, let library, let text = settings.string(forKey: Self.addressName), let address = URL(string: text) else { return }
        model.keptHere = (try? await library.keptHere()) ?? []
        guard let key = try? keys.key(for: Self.keyName), !key.isEmpty else {
            model.life = .on(.init(host: Self.host(address), trouble: "Its key isn’t in your Keychain any more.", needsLine: true))
            return
        }
        begin(LifeHub(address: address, key: key))
    }

    private func connectLife(with line: String) async {
        guard model.life != .checking, let library else { return }
        guard let hub = LifeHub(line: line) else {
            model.life = .off("That isn’t the line from your database. It’s an address with a key after it, like https://example.com/#hos_…")
            return
        }
        life.rounds?.cancel()
        model.life = .checking
        do {
            try await hub.check()
            try keys.save(hub.key, for: Self.keyName)
            let last = settings.string(forKey: Self.addressName)
            try await library.startOver(elsewhere: last != nil && last != hub.address.absoluteString)
            settings.set(hub.address.absoluteString, forKey: Self.addressName)
            model.keptHere = try await library.keptHere()
            begin(hub)
        } catch {
            life.hub = nil
            let why = switch error as? LifeHub.Problem {
            case .badKey, .declined: "Your database didn’t accept that key. Make a new one there and paste the new line."
            case .tooMany: "Your database is busy. Try again in a minute."
            case .unreachable: "Can’t reach your database at \(Self.host(hub.address)). Check your internet connection, then try again."
            case nil: Self.words(error)
            }
            model.life = .off(why)
        }
    }

    /// What's there stays there. The address is remembered, so connecting to the same place again carries on where it was.
    private func disconnectLife() {
        life.rounds?.cancel()
        life.pause?.cancel()
        life.hub = nil
        try? keys.remove(for: Self.keyName)
        model.life = .off()
    }

    private func begin(_ hub: LifeHub) {
        life.rounds?.cancel()
        (life.hub, life.declined, life.failures) = (hub, [:], 0)
        model.life = .on(.init(host: Self.host(hub.address)))
        life.rounds = Task {
            while !Task.isCancelled {
                let wait = await sendWhatsDue(to: hub)
                guard !Task.isCancelled, let wait else { return }
                let pause = Task { _ = try? await Task.sleep(for: wait, tolerance: wait / 5) }
                life.pause = pause
                await withTaskCancellationHandler { _ = await pause.value } onCancel: { pause.cancel() }
            }
        }
    }

    /// Doesn't wait for the next look.
    func lookNow() { life.pause?.cancel() }

    /// Meetings that aren't finished with: still being recorded, transcribed or written about, or a phone call nobody has decided on.
    private var busy: Set<UUID> {
        // The window doesn't ask about a phone call that just ended there. It gives the same few minutes to carry on or delete it.
        let ended = model.justStopped.flatMap { id in model.meetings.first { $0.id == id && $0.app?.id == MeetingDetector.phone.id }?.id }
        return Set(saves.keys).union(passes.keys).union(undecided).union(leaving.keys).union([call?.id, draft?.meeting, ended].compactMap(\.self))
    }

    /// Sends everything that's due, one at a time. Returns how long to wait before looking again, or nil when there's no use.
    private func sendWhatsDue(to hub: LifeHub) async -> Duration? {
        guard let library else { return life.every }
        do {
            for (id, meeting) in life.declined where try await library.meeting(id) != meeting { life.declined[id] = nil }
            while let errand = try await library.nextErrand(skipping: busy.union(life.declined.keys)) {
                try await count(library)
                do {
                    switch errand.job {
                    case .remove:
                        // There's nothing to be done about one it won't remove, and nothing to put right here.
                        do { try await hub.remove(errand.id) } catch LifeHub.Problem.declined {}
                    case .send(var meeting, let lines):
                        // Marks that lead back to a line only mean something in this app.
                        meeting.notes = meeting.notes.map { NoteMarks.strip($0).text }
                        try await hub.send(meeting, lines, isPhone: meeting.app?.id == MeetingDetector.phone.id, stamp: errand.stamp)
                    }
                    try await library.finished(errand)
                    life.failures = 0
                } catch LifeHub.Problem.declined {
                    life.declined[errand.id] = try await library.meeting(errand.id)
                }
                try Task.checkCancellation()
            }
            try await count(library)
            return life.every
        } catch is CancellationError {
            return nil
        } catch let problem as LifeHub.Problem {
            life.failures += 1
            try? await count(library, trouble: Self.words(problem), needsLine: problem == .badKey)
            // Soon at first, then every quarter of an hour. Asked to wait means wait.
            let usual = min(30 * pow(2, Double(life.failures - 1)), 900)
            return switch problem {
            case .badKey: nil
            case .tooMany(let seconds): .seconds(min(max(seconds ?? 600, 60), 3600))
            case .declined, .unreachable: life.every < .seconds(1) ? life.every : .seconds(usual)
            }
        } catch {
            try? await count(library, trouble: Self.words(error))
            return .seconds(300)
        }
    }

    private func count(_ library: SQLiteLibrary, trouble: String? = nil, needsLine: Bool = false) async throws {
        let (there, waiting) = try await library.errands()
        guard !Task.isCancelled, let address = life.hub?.address else { return }
        let refused = life.declined.count
        let said = trouble ?? (refused == 0 ? nil : "Your database wouldn’t take \(Say.count(refused, "meeting", "meetings")). \(refused == 1 ? "It’s" : "They’re") still here.")
        let new = WindowModel.LifeState.on(.init(host: Self.host(address), there: there, waiting: waiting - refused, trouble: said, needsLine: needsLine))
        if model.life != new { model.life = new }
    }

    private static func words(_ problem: LifeHub.Problem) -> String {
        switch problem {
        case .badKey: "Your database no longer accepts this key. Make a new one there and paste the new line."
        case .tooMany: "Your database asked to slow down. The rest goes in a while."
        case .declined, .unreachable: "Can’t reach your database right now. Nothing is lost, and it’s tried again by itself."
        }
    }

    private static func host(_ address: URL) -> String { address.host() ?? address.absoluteString }
}
