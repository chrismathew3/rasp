import Foundation
import PillCore

/// A name, and every way it comes out wrong. The library keeps one term for each wrong spelling, because that's what gets
/// swapped after dictation. The page shows them as one entry.
struct Spelled: Identifiable, Equatable {
    var written: String
    var terms: [Term]
    /// Stays the same while the name is being changed, so the row you're typing in isn't replaced.
    var id: String { terms.map(\.id.uuidString).min() ?? written }
    var wrong: [String] { terms.map(\.said).filter { $0 != written } }

    static func words(_ terms: [Term]) -> [Spelled] {
        Dictionary(grouping: terms.filter { $0.kind == .word }, by: \.written)
            .map { Spelled(written: $0, terms: $1) }
            .sorted { $0.written.localizedStandardCompare($1.written) == .orderedAscending }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// "you honour, yo hanna" as two spellings.
    var spellings: [String] { split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty } }
    func isSame(as other: String) -> Bool { caseInsensitiveCompare(other) == .orderedSame }
}

extension WindowModel {
    /// Adds a name, or more wrong spellings to one that's already known.
    func teach(_ name: String, insteadOf wrong: [String]) {
        let known = terms.filter { $0.kind == .word && $0.written == name }
        teach(name, insteadOf: known.map(\.said) + wrong, was: known)
    }

    /// Makes `was` say exactly this, touching only the terms that differ.
    func teach(_ name: String, insteadOf wrong: [String], was: [Term]) {
        var wanted: [String] = []
        for said in wrong where said != name && !wanted.contains(where: said.isSame) { wanted.append(said) }
        // A name with nothing wrong is still worth keeping: engines that take hints listen for it.
        if wanted.isEmpty { wanted = [name] }

        var spare = was, missing: [String] = []
        // One wrong spelling can only become one name, so the last one taught wins.
        let others = terms.filter { term in term.kind == .word && !was.contains { $0.id == term.id } }
        for said in wanted {
            if let index = spare.firstIndex(where: { $0.said.isSame(as: said) }) {
                save(spare.remove(at: index), said: said, written: name)
            } else if let taken = others.first(where: { $0.said.isSame(as: said) }) {
                save(taken, said: said, written: name)
            } else {
                missing.append(said)
            }
        }
        for said in missing { save(spare.popLast() ?? Term(said: "", written: ""), said: said, written: name) }
        for term in spare { actions.deleteTerm(term.id) }
    }

    private func save(_ term: Term, said: String, written: String) {
        var next = term
        next.said = said
        next.written = written
        if next != term { actions.save(next) }
    }
}
