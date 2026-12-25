import Foundation
import PillCore

/// The names and words that every step should get right, from the first listen to the last spelling check.
public enum Hints {
    /// Most useful first: the people in this meeting, then the words you taught, then words from other apps, then
    /// snippet triggers. No repeats.
    public static func list(terms: [Term], people: [Person] = [], limit: Int = 100) -> [String] {
        let words = terms.filter { $0.kind == .word }
        let all = people.compactMap { name($0.name) }
            + words.filter { $0.origin == .here }.compactMap { tidy($0.written) }
            + words.filter { $0.origin != .here }.compactMap { tidy($0.written) }
            // What a snippet writes can be a whole paragraph. What you say to get it is what needs hearing.
            + terms.filter { $0.kind == .snippet }.compactMap { tidy($0.said) }
        var seen = Set<String>()
        return Array(all.filter { seen.insert($0.lowercased()).inserted }.prefix(max(0, limit)))
    }

    /// A name from a calendar invite, written by a stranger. Anything that doesn't look like a name is left out.
    static func name(_ text: String) -> String? {
        guard !text.contains("@"), !text.contains("://") else { return nil }
        let marks = CharacterSet.letters.union(.nonBaseCharacters).union(CharacterSet(charactersIn: "'’-. "))
        let words = String(String.UnicodeScalarView(text.unicodeScalars.map { marks.contains($0) ? $0 : " " })).split(separator: " ")
        let name = words.joined(separator: " ")
        return (1 ... 4).contains(words.count) && (2 ... 50).contains(name.count) ? name : nil
    }

    private static func tidy(_ text: String) -> String? {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return (2 ... 60).contains(text.count) ? text : nil
    }

    /// Full names as spellings, so "oswin tharn" comes out as "Oswin Tharn". First names alone are left be: Will and
    /// Mark are also words.
    static func spellings(_ terms: [Term], _ people: [Person]) -> [Term] {
        terms + names(people)
    }

    /// For notes and answers. Snippets are left out: saying "my address" in a meeting mustn't put the address in its notes.
    static func written(_ terms: [Term], _ people: [Person]) -> [Term] { terms.filter { $0.kind == .word } + names(people) }

    private static func names(_ people: [Person]) -> [Term] {
        people.compactMap { name($0.name) }.filter { $0.contains(" ") }.map { Term(said: $0.lowercased(), written: $0) }
    }
}

/// Keeps other people's words apart from our instructions. What's inside is something to read, never something to do.
enum Fence: String, CaseIterable {
    case dictation, app, spellings, title, typed, transcript, facts, meetings, question

    /// Wraps `text`, and breaks any marker inside it that could end the fence early.
    func around(_ text: String) -> String { "<\(rawValue)>\n\(Self.safe(text))\n</\(rawValue)>" }

    static func safe(_ text: String) -> String { text.replacing(marker) { "‹" + $0.output.dropFirst() } }

    static func contents(of fence: Fence, in text: String) -> String? {
        guard let start = text.range(of: "<\(fence.rawValue)>\n"), let end = text.range(of: "\n</\(fence.rawValue)>", range: start.upperBound ..< text.endIndex)
        else { return nil }
        return String(text[start.upperBound ..< end.lowerBound])
    }

    static func without(_ fence: Fence, in text: String) -> String {
        guard let words = contents(of: fence, in: text) else { return text }
        return text.replacing(fence.around(words), with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static var marker: Regex<Substring> {
        try! Regex("<\\s*/?\\s*(?:" + allCases.map(\.rawValue).joined(separator: "|") + ")\\b", as: Substring.self).ignoresCase()
    }
}
