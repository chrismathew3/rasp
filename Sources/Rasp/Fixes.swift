import Foundation
import LibraryStore
import PillCore

/// Putting a misheard word right, where it was seen and then everywhere else, and taking it back.
extension Studio {
    /// How something was before a fix.
    enum Before {
        case dictation(PillCore.Dictation)
        case meeting(UUID, lines: [Line], notes: String?)
    }

    /// What teaching a word did to the list, so a mistaken fix doesn't go on changing every later dictation.
    struct Learned {
        var added: [Term], replaced: [Term]
        init(from old: [Term], to new: [Term]) {
            added = new.filter { !old.contains($0) }
            replaced = old.filter { !new.contains($0) }
        }
    }

    private func unlearn() {
        guard let learned else { return }
        self.learned = nil
        // Anything changed again since then is the person's newer choice.
        for term in learned.added where model.terms.contains(term) && !learned.replaced.contains(where: { $0.id == term.id }) { model.actions.deleteTerm(term.id) }
        for term in learned.replaced where learned.added.contains(where: { $0.id == term.id && model.terms.contains($0) }) || !model.terms.contains(where: { $0.id == term.id }) {
            model.actions.save(term)
        }
    }

    func connectFixes() {
        model.actions.fixWord = { [weak self] wrong, right, spot in self?.fix(wrong, right, in: spot) }
        model.actions.fixEverywhere = { [weak self] in self?.fixEverywhere() }
        model.actions.undoFix = { [weak self] in self?.undoFix() }
        model.actions.deleteDictation = { [weak self] in self?.deleteDictation($0) }
        model.actions.undoDelete = { [weak self] in self?.undoDelete() }
    }

    private func fix(_ wrong: String, _ right: String, in spot: WindowModel.Fixed.Spot) {
        let wrong = wrong.trimmed, right = right.trimmed
        guard !wrong.isEmpty, !right.isEmpty, wrong != right, let library else { return }
        fixing?.cancel()
        before = []
        // Learned first, so the next dictation is right even if something below fails.
        let known = model.terms
        model.teach(right, insteadOf: [wrong])
        learned = Learned(from: known, to: model.terms)
        model.fixed = .init(wrong: wrong, right: right, spot: spot)
        let term = Term(said: wrong, written: right)
        fixing = Task {
            do {
                try await correct(term, in: spot, library)
                let others = try await places(with: term, besides: [spot], in: library)
                guard !Task.isCancelled else { return }
                model.fixed?.elsewhere = others.count
            } catch is CancellationError {
            } catch { dictation.show(Toast(title: "That couldn’t be corrected", detail: Self.words(error)), for: 8) }
        }
    }

    private func fixEverywhere() {
        guard let fixed = model.fixed, !fixed.isEverywhere, let library else { return }
        let term = Term(said: fixed.wrong, written: fixed.right), ahead = fixing
        fixing = Task {
            await ahead?.value
            do {
                // The search has a limit, so it's asked again until it finds nothing new.
                var done: Set<WindowModel.Fixed.Spot> = [fixed.spot]
                while true {
                    let spots = try await places(with: term, besides: done, in: library)
                    if spots.isEmpty { break }
                    for spot in spots {
                        try Task.checkCancellation()
                        try await correct(term, in: spot, library)
                    }
                    done.formUnion(spots)
                }
                guard !Task.isCancelled else { return }
                model.fixed?.isEverywhere = true
            } catch is CancellationError {
            } catch { dictation.show(Toast(title: "Some of those couldn’t be corrected", detail: Self.words(error)), for: 8) }
        }
    }

    private func undoFix() {
        guard let library, let fixed = model.fixed else { return }
        let ahead = fixing, term = Term(said: fixed.wrong, written: fixed.right)
        fixing?.cancel()
        model.fixed = nil
        unlearn()
        fixing = Task {
            await ahead?.value
            let old = before
            before = []
            do {
                for item in old {
                    switch item {
                    case .dictation(let dictation):
                        // Deleted since, so there's nothing to put back.
                        if try await library.dictation(dictation.id) != nil { try await keep(dictation, library) }
                    case .meeting(let id, let lines, let notes):
                        guard let meeting = try await library.meeting(id) else { continue }
                        let saved = try await library.lines(of: id), now = self.lines(of: id) ?? saved
                        // Transcribed or written again since? Then only what's still as the fix left it goes back.
                        let texts = Dictionary(lines.map { ($0.id, $0.text) }) { first, _ in first }
                        let back = Dictionary(now.compactMap { line in texts[line.id].flatMap { line.text == Spelling.apply([term], to: $0) ? (line.id, $0) : nil } }) { first, _ in first }
                        // A voice named since keeps its name.
                        let renaming = Renaming(from: lines, to: now), old = renaming.applied(to: notes, of: meeting)
                        let shown = if let draft, draft.meeting == id { draft.before } else { model.meetings.first { $0.id == id }?.notes ?? meeting.notes }
                        let isAsLeft = shown == renaming.applied(to: Self.correct(notes, [term], in: meeting), of: meeting) || shown == Self.correct(old, [term], in: meeting)
                        try await keep(id, back, isAsLeft ? old : shown, library)
                    }
                }
            } catch { dictation.show(Toast(title: "Some words couldn’t be put back", detail: Self.words(error)), for: 8) }
        }
    }

    /// Everything the misspelling still shows up in. The search casts a wide net, so each place is checked word by word.
    private func places(with term: Term, besides done: Set<WindowModel.Fixed.Spot>, in library: SQLiteLibrary) async throws -> [WindowModel.Fixed.Spot] {
        var seen = done, found: [WindowModel.Fixed.Spot] = []
        for hit in try await library.search(term.said, limit: 20_000) {
            let place: WindowModel.Fixed.Spot = switch hit.place { case .dictation(let id): .dictation(id); case .meeting(let id), .line(let id, _): .meeting(id) }
            guard seen.insert(place).inserted else { continue }
            try Task.checkCancellation()
            switch place {
            case .dictation(let id):
                if let old = try await library.dictation(id), Spelling.apply([term], to: old.text) != old.text { found.append(place) }
            case .meeting(let id):
                let lines = try await library.lines(of: id), meeting = try await library.meeting(id)
                if lines.contains(where: { Spelling.apply([term], to: $0.text) != $0.text }) || meeting.map({ Self.correct($0.notes, [term], in: $0) != $0.notes }) == true { found.append(place) }
            }
        }
        return found
    }

    private func correct(_ term: Term, in spot: WindowModel.Fixed.Spot, _ library: SQLiteLibrary) async throws {
        switch spot {
        case .dictation(let id):
            let shown = model.dictations.first { $0.id == id }
            guard let old = if let shown { shown } else { try await library.dictation(id) } else { return }
            var new = old
            new.text = Spelling.apply([term], to: old.text)
            guard new.text != old.text else { return }
            before.append(.dictation(old))
            try await keep(new, library)
        case .meeting(let id):
            let saved = try await library.lines(of: id), shown = model.meetings.first { $0.id == id }
            guard var meeting = if let shown { shown } else { try await library.meeting(id) } else { return }
            // Notes being written right now get the spelling when they're done. The ones from before would come back if that fails.
            if let draft, draft.meeting == id { meeting.notes = draft.before }
            // What's on screen is newer than the disk.
            let old = lines(of: id) ?? saved
            let texts = Dictionary(old.map { ($0.id, Spelling.apply([term], to: $0.text)) }) { first, _ in first }
            let notes = Self.correct(meeting.notes, [term], in: meeting)
            guard old.contains(where: { texts[$0.id] != $0.text }) || notes != meeting.notes else { return }
            before.append(.meeting(id, lines: old, notes: meeting.notes))
            try await keep(id, texts, notes, library)
        }
    }

    /// The transcript as it is now, when it's here and not only on the disk.
    func lines(of id: UUID) -> [Line]? {
        if let call, call.id == id { return call.lines }
        return model.place == .meeting(id) && model.lines.first?.meetingID == id ? model.lines : nil
    }

    /// Everything but what the person typed, which is theirs. The marks that say where a point came from aren't words.
    static func correct(_ notes: String?, _ terms: [Term], in meeting: Meeting) -> String? {
        written(notes, in: meeting) { line in
            around(line.matches(of: /\[\[.*?\]\]/).map(\.range), in: line) { Spelling.apply(terms, to: $0) }
        }
    }

    /// Changes the lines that AI wrote.
    static func written(_ notes: String?, in meeting: Meeting, _ change: (Substring) -> String) -> String? {
        let typed = Set(meeting.jotted.split(whereSeparator: \.isNewline).map(String.init))
        return notes?.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            typed.contains(String(line)) || (line.hasPrefix("- ") && typed.contains(String(line.dropFirst(2)))) ? String(line) : change(line)
        }.joined(separator: "\n")
    }

    /// Changes a line everywhere but in `kept`.
    static func around(_ kept: [Range<Substring.Index>], in line: Substring, _ change: (String) -> String) -> String {
        var text = "", end = line.startIndex
        for range in kept {
            text += change(String(line[end ..< range.lowerBound])) + line[range]
            end = range.upperBound
        }
        return text + change(String(line[end...]))
    }

    /// New notes, with everything taught since they were begun. Undoing a fix made meanwhile puts back what the AI wrote.
    /// `said` is the transcript with the names that are in these notes.
    func finished(_ notes: String, for meeting: Meeting, said: [Line] = []) -> String {
        let fixed = Self.correct(notes, model.terms.filter { $0.kind == .word }, in: meeting) ?? notes
        for index in before.indices {
            guard case .meeting(meeting.id, var lines, _) = before[index] else { continue }
            let voices = Dictionary(said.map { ($0.id, $0.voice) }) { first, _ in first }
            for line in lines.indices { lines[line].voice = voices[lines[line].id] ?? lines[line].voice }
            before[index] = .meeting(meeting.id, lines: lines, notes: notes)
        }
        return fixed
    }

    private func keep(_ dictation: PillCore.Dictation, _ library: SQLiteLibrary) async throws {
        if let index = model.dictations.firstIndex(where: { $0.id == dictation.id }) { model.dictations[index] = dictation }
        try await library.save(dictation)
    }

    /// Only the words, as somebody may name a voice or say more in the meantime. And what's on screen first, for the same reason.
    private func keep(_ id: UUID, _ texts: [UUID: String], _ notes: String?, _ library: SQLiteLibrary) async throws {
        func worded(_ lines: [Line]) -> [Line] {
            lines.map { line in
                var line = line
                line.text = texts[line.id] ?? line.text
                return line
            }
        }
        if let call, call.id == id { call.lines = worded(call.lines) }
        if model.place == .meeting(id) { model.lines = worded(model.lines) }
        let isListed = model.meetings.contains { $0.id == id }
        if draft?.meeting == id {
            draft?.before = notes
            change(id) { _ in }
        } else if isListed { change(id) { $0.notes = notes } }
        let shown = lines(of: id)
        let lines = if let shown { shown } else { worded(try await library.lines(of: id)) }
        try await library.setLines(lines, of: id)
        if !isListed, var meeting = try await library.meeting(id) { meeting.notes = notes; try await library.save(meeting) }
    }

    // MARK: Deleting a dictation

    private func deleteDictation(_ id: UUID) {
        guard let index = model.dictations.firstIndex(where: { $0.id == id }) else { return }
        // Gone from the disk at once, so a deleted dictation never comes back by itself. Undo saves it again.
        model.deletedDictation = model.dictations.remove(at: index)
        store { try await $0.deleteDictation(id) }
        forgetting?.cancel()
        forgetting = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { model.deletedDictation = nil }
        }
    }

    private func undoDelete() {
        guard let old = model.deletedDictation else { return }
        forgetting?.cancel()
        model.deletedDictation = nil
        model.dictations.insert(old, at: model.dictations.firstIndex { $0.date < old.date } ?? model.dictations.endIndex)
        store { try await $0.save(old) }
    }
}

/// Voices that go by another name from now on: "Voice 2" that turns out to be Ana, or an Ana and a Ben the wrong way round.
/// All of them change at once. One after the other, Ana becomes Ben, and then nobody knows which Ben was Ana.
struct Renaming {
    private struct Voice { var names: [String: String] = [:], hadNoName = false, from = "", to = "" }
    private var voices: [Int: Voice] = [:]
    private var speakers: [String: Int] = [:]
    /// Everyone's names as they were, so "Dana" isn't changed in the middle of another Dana's name.
    private var others: Set<String> = []

    /// `old` is how the voices were named when the notes were written.
    init(from old: [Line], to new: [Line]) {
        func names(_ lines: [Line]) -> [Int: String] {
            Dictionary(lines.compactMap { line in if case .other(let number?, _) = line.voice { (number, Say.name(line.voice)) } else { nil } }) { first, _ in first }
        }
        // The same first names as the notes use.
        func short(_ name: String, among names: [Int: String]) -> String {
            guard name.firstMatch(of: /^Voice \d+$/) == nil, let first = name.split(separator: " ").first, first.count > 1, !first.hasSuffix(".") else { return name }
            return Set(names.values).count { $0.split(separator: " ").first == first } == 1 ? String(first) : name
        }
        let was = names(old), now = names(new)
        others = Set(was.values)
        for line in old + new { if case .other(let number?, _) = line.voice { speakers[line.id.uuidString] = number } }
        for (number, from) in was {
            guard let to = now[number], from != to else { continue }
            var voice = Voice(from: from, to: to)
            voice.hadNoName = from == "Voice \(number)"
            let first = from.split(separator: " ").first.map(String.init) ?? from, called = short(to, among: now)
            // In front of a quote it's whoever said it. Elsewhere a first name that two people share could be the other one.
            if !voice.hadNoName { voice.names[first + ":"] = called + ":" }
            if !voice.hadNoName, short(from, among: was) == first { voice.names[first] = called }
            voice.names[from] = to
            voice.names[from + ":"] = called + ":"
            voices[number] = voice
        }
    }

    func applied(to notes: String?, of meeting: Meeting) -> String? {
        guard !voices.isEmpty else { return notes }
        return Studio.written(notes, in: meeting) { line in
            let marked = line.matches(of: /\[\[line:(.*?)\]\]/).compactMap { speakers[String($0.output.1)] }
            // Someone else can really be called Ana, so an old name only changes on what that voice said.
            var names: [String: String] = [:]
            for number in marked { names.merge(voices[number]?.names ?? [:]) { first, _ in first } }
            // When Ana becomes Ben, the Ben who's mentioned beside her is whoever Ben is now.
            var next = marked.compactMap { voices[$0]?.to }, seen: Set<String> = []
            while let name = next.popLast() {
                guard seen.insert(name).inserted else { continue }
                for voice in voices.values where voice.from == name { names.merge(voice.names) { first, _ in first }; next.append(voice.to) }
            }
            for voice in voices.values where voice.hadNoName { names.merge(voice.names) { first, _ in first } }
            guard !names.isEmpty else { return String(line) }
            for other in others where names[other] == nil { names[other] = other }
            let pattern = "(?<![\\p{L}\\p{N}])(?:" + names.keys.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|") + ")(?![\\p{L}\\p{N}])"
            guard let finder = try? NSRegularExpression(pattern: pattern) else { return String(line) }
            // What's in quotes is what was said, whoever said it.
            return Studio.around(line.matches(of: /“[^”]*”|"[^"]*"|\[\[.*?\]\]/).map(\.range), in: line) { text in
                var result = "", end = text.startIndex
                for match in finder.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let range = Range(match.range, in: text), let name = names[String(text[range])], !Self.isVerb(range, in: text) else { continue }
                    result += text[end ..< range.lowerBound] + name
                    end = range.upperBound
                }
                return result + text[end...]
            }
        }
    }

    /// "Will the bank pay?" isn't about Will.
    private static func isVerb(_ range: Range<String.Index>, in text: String) -> Bool {
        guard ["Will", "Mark", "Grant", "Chase", "Bill", "Hope", "Sue", "Rob", "May"].contains(text[range]) else { return false }
        let next = text[range.upperBound...].prefix { $0.isLetter || $0 == " " }.split(separator: " ").first
        return next.map { ["the", "a", "an", "this", "that", "these", "there", "it", "i", "you", "he", "she", "we", "they", "them", "my", "your", "our", "his", "her", "their"].contains($0.lowercased()) } == true
    }
}
