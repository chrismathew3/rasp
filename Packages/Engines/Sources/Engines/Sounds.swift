import Foundation
import PillCore

/// Tells whether a name was heard, even when the speech engine misspelled it: "Zavira" counts as Zaviora.
struct Sounds {
    let words: Set<String>
    private var codes = Set<String>()

    init(_ text: String) {
        let all = Self.words(text)
        words = Set(all.map { $0.lowercased() })
        // A name can be heard as up to three words: "Mirelda" as "Mayer El".
        for start in all.indices {
            for length in 1 ... 3 where start + length <= all.count { codes.insert(Self.code(all[start ..< start + length].joined())) }
        }
    }

    /// The words of `name` that were heard. Short words have to match exactly, as too many things sound like them.
    func matches(in name: String) -> [String] {
        let parts = Self.words(name).filter { $0.count > 1 }
        if parts.count > 1, name.count > 7, codes.contains(Self.code(parts.joined())) { return parts }
        return parts.filter { words.contains($0.lowercased()) || ($0.count > 4 && codes.contains(Self.code($0))) }
    }

    /// The spellings a cleanup may use without inventing anything. Without this, a calendar invite could put words in
    /// your mouth.
    func heard(_ terms: [Term]) -> [Term] {
        terms.compactMap { term in
            let said = Self.words(term.said), isSaid = !said.isEmpty && said.allSatisfy { words.contains($0.lowercased()) }
            let written = isSaid ? term.written : matches(in: term.written).joined(separator: " ")
            return written.isEmpty ? nil : Term(kind: term.kind, said: term.said, written: written)
        }
    }

    static func words(_ text: String) -> [String] {
        text.replacing("’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : String($0) }
    }

    /// Soundex without the first letter: consonants in groups that sound alike, so Zavira, Zaviora and Xavier match.
    private static func code(_ word: String) -> String {
        var code = "", last: Character?
        for letter in word.lowercased().folding(options: .diacriticInsensitive, locale: nil) {
            let group: Character? = switch letter {
            case "b", "f", "p", "v": "1"
            case "c", "g", "j", "k", "q", "s", "x", "z": "2"
            case "d", "t": "3"
            case "l": "4"
            case "m", "n": "5"
            case "r": "6"
            default: nil
            }
            if let group, group != last { code.append(group) }
            last = group
        }
        // Scripts without these letters have to match exactly.
        return code.isEmpty ? word : code
    }
}
