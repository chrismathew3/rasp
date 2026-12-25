import Foundation
import PillCore

/// Brings over everything Wispr Flow keeps on this Mac. Wispr's own files are only ever read.
public struct WisprImport: Sendable {
    public struct Found: Hashable, Sendable {
        public var dictations: Int, meetings: Int, notes: Int, terms: Int
        public init(dictations: Int, meetings: Int, notes: Int, terms: Int) {
            self.dictations = dictations; self.meetings = meetings; self.notes = notes; self.terms = terms
        }
    }

    /// Why something was left behind. The raw value can be shown as it is.
    public enum Skip: String, Error, CaseIterable, Sendable {
        case empty = "Nothing in it"
        case dismissed = "Cancelled in Wispr Flow"
        case failed = "Failed in Wispr Flow"
        case archived = "Archived in Wispr Flow"
        case deleted = "Deleted in Wispr Flow"
        case builtIn = "Comes with Wispr Flow"
        case unfinished = "Still being recorded"
        case deletedHere = "Deleted here since the last import"
        case unreadable = "No readable date"
    }

    public struct Tally: Hashable, Sendable {
        public var brought = 0
        /// Already here and up to date.
        public var alreadyHere = 0
        public var skipped: [Skip: Int] = [:]
        public init(brought: Int = 0, alreadyHere: Int = 0, skipped: [Skip: Int] = [:]) {
            self.brought = brought; self.alreadyHere = alreadyHere; self.skipped = skipped
        }
    }

    public struct Report: Hashable, Sendable {
        public var dictations = Tally(), meetings = Tally(), notes = Tally(), terms = Tally()
        /// Meetings that came over earlier, and now have a transcript or notes that were missing then.
        public var completed = 0
        /// Of all the meetings brought over so far, how many Wispr has no transcript for on this Mac.
        public var withoutTranscript = 0
        /// Of all the meetings Wispr lists, how many it's holding the notes and transcript back from, usually because of the plan.
        public var withheld = 0
        public var settings: ImportedSettings?
        public init() {}
    }

    private let folder: URL

    public init(folder: URL = .applicationSupportDirectory.appending(path: "Wispr Flow")) { self.folder = folder }

    /// What there is to bring over. Nil when Wispr Flow isn't on this Mac.
    @concurrent public func look() async -> Found? {
        guard let wispr = try? WisprFiles(folder), let dictations = try? wispr.dictations(), let meetings = try? wispr.meetings(),
              let notes = try? wispr.notes(), let terms = try? wispr.terms() else { return nil }
        return Found(dictations: dictations.taken.count, meetings: meetings.taken.count, notes: notes.taken.count, terms: terms.taken.count)
    }

    /// The settings Wispr keeps on this Mac, to say what would come across before anything does.
    @concurrent public func settings() async -> ImportedSettings? { (try? WisprFiles(folder))?.settings() }

    /// Safe to run as often as you like. Anything already here stays as it is, edits included; only blanks are filled in.
    /// `progress` goes from 0 to 1.
    @concurrent public func run(into library: any Library, progress: @Sendable (Double) -> Void = { _ in }) async throws -> Report {
        let wispr = try WisprFiles(folder)
        let gone = try await (library as? SQLiteLibrary)?.deletedOrigins(.wispr) ?? []
        var report = Report()
        report.settings = wispr.settings()

        let said = try wispr.dictations(), met = try wispr.meetings(), noted = try wispr.notes(), known = try wispr.terms()
        // A meeting is far more work than a dictation.
        var done = 0.0
        let total = Double(max(1, said.taken.count + met.taken.count * 100))
        func step(_ amount: Int) { done += Double(amount); progress(min(1, done / total)) }

        /// Sorts out what's new, and keeps count of the rest.
        func fresh<T>(_ found: WisprFiles.Pile<T>, here: Set<String>, _ id: (T) -> String?, _ tally: WritableKeyPath<Report, Tally>) -> [T] {
            report[keyPath: tally].skipped = found.skipped
            return found.taken.filter {
                guard let id = id($0) else { return false }
                if here.contains(id) { report[keyPath: tally].alreadyHere += 1; return false }
                if gone.contains(id) { report[keyPath: tally].skipped[.deletedHere, default: 0] += 1; return false }
                report[keyPath: tally].brought += 1
                return true
            }
        }

        let haveSaid = Set(try await library.dictations(before: nil, limit: .max).filter { $0.origin == .wispr }.compactMap(\.originID))
        let newlySaid = fresh(said, here: haveSaid, \.originID, \.dictations)
        step(said.taken.count - newlySaid.count)
        for start in stride(from: 0, to: newlySaid.count, by: 500) {
            try Task.checkCancellation()
            let some = Array(newlySaid[start..<min(start + 500, newlySaid.count)])
            if let library = library as? SQLiteLibrary { try await library.save(some) } else { for d in some { try await library.save(d) } }
            step(some.count)
        }

        let haveMet = Dictionary(try await library.meetings(before: nil, limit: .max).filter { $0.origin == .wispr }.map { ($0.originID ?? "", $0.id) }) { a, _ in a }
        for note in fresh(noted, here: Set(haveMet.keys), \.originID, \.notes) { try await library.save(note) }

        let newlyMet = Set(fresh(met, here: Set(haveMet.keys), \.meeting.originID, \.meetings).map(\.meeting.id))
        for found in met.taken {
            try Task.checkCancellation()
            defer { step(100) }
            if found.withheld { report.withheld += 1 }
            var id = found.meeting.id, filled = false
            if newlyMet.contains(id) {
                try await library.save(found.meeting)
            } else if let here = haveMet[found.meeting.originID ?? ""], var mine = try await library.meeting(here) {
                // Wispr can finish a transcript, or let go of notes, after the first import. An import cut short is mended here too.
                id = here
                if mine.notes == nil, let notes = found.meeting.notes {
                    mine.notes = notes
                    try await library.save(mine)
                    filled = true
                }
            } else { continue }
            if try await library.lines(of: id).isEmpty {
                let lines = wispr.lines(found, as: id)
                if lines.isEmpty { report.withoutTranscript += 1 } else { try await library.setLines(lines, of: id); filled = true }
            }
            if filled, !newlyMet.contains(id) { report.completed += 1; report.meetings.alreadyHere -= 1 }
        }

        // Words are also compared as spoken, so one you'd already added here isn't doubled.
        let words = try await library.terms()
        var spoken = Set(words.map { "\($0.kind) \($0.said.lowercased())" })
        for term in fresh(known, here: Set(words.filter { $0.origin == .wispr }.compactMap(\.originID)), \.originID, \.terms) {
            if spoken.insert("\(term.kind) \(term.said.lowercased())").inserted {
                try await library.save(term)
            } else {
                report.terms.brought -= 1
                report.terms.alreadyHere += 1
            }
        }
        progress(1)
        return report
    }
}

/// Granola isn't supported yet. This only says whether there's anything to bring over one day.
public struct GranolaImport: Sendable {
    private let folder: URL
    public init(folder: URL = .applicationSupportDirectory.appending(path: "Granola")) { self.folder = folder }
    public var isHere: Bool { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == false }
}
