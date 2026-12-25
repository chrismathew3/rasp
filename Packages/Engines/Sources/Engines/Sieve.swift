import Foundation
import NaturalLanguage
import PillCore

/// Reads the model's Markdown a line at a time and keeps only what can be traced to a source.
struct Sieve {
    /// What to print for each source number.
    var markers: [Int: String]
    /// The person's own lines. Each comes out once, exactly as typed.
    var typed: [String] = []
    var known: Known
    var names: [Term] = []
    /// The meeting's name, already at the top of the page, so it isn't a heading as well.
    var title = ""
    /// Who said each source, and their words.
    var said: [Int: (who: String, words: String)] = [:]

    private(set) var kept = 0
    private var buffer = "", heading: String?, placed = Set<Int>(), started = false, isUnderTyped = false
    /// The model only picks lines, and they're printed as they were said.
    private let quotes: Bool
    private var picked = Set<Int>(), shown = Set<String>(), isGathering = false
    /// "I" is a person in English, "the" in Italian and "and" in Polish.
    private let isEnglish: Bool

    init(markers: [Int: String], typed: [String] = [], known: Known, names: [Term] = [], said: [Int: (who: String, words: String)] = [:], quotes: Bool = false) {
        self.quotes = quotes
        self.markers = markers; self.typed = typed; self.known = known; self.names = names; self.said = said
        let sample = said.sorted { $0.key < $1.key }.prefix(60).map(\.value.words).joined(separator: "\n")
        isEnglish = NLLanguageRecognizer.dominantLanguage(for: sample) == .english
    }

    /// The same rules for boiling down a long transcript, but sources stay as numbers for the next round.
    var gathering: Sieve {
        var next = Sieve(markers: Dictionary(uniqueKeysWithValues: markers.keys.map { ($0, "[[\($0)]]") }), known: known, said: said, quotes: quotes)
        next.isGathering = true
        return next
    }

    /// Takes in what just arrived and returns the lines that are finished.
    mutating func take(_ words: String) -> [String] {
        buffer += words
        var lines: [String] = []
        while let end = buffer.firstIndex(where: \.isNewline) {
            lines += sift(String(buffer[..<end]))
            buffer = String(buffer[buffer.index(after: end)...])
        }
        return lines
    }

    /// Returns what's left, including typed lines the model forgot.
    mutating func end() -> [String] {
        var lines = sift(buffer)
        buffer = ""
        heading = nil
        let forgotten = typed.indices.filter { !placed.contains($0) }
        if kept > 0, !forgotten.isEmpty {
            heading = "## Your other notes"
            for number in forgotten { lines += place(number) }
        }
        return lines
    }

    private mutating func place(_ number: Int) -> [String] {
        guard typed.indices.contains(number), placed.insert(number).inserted else { return [] }
        // A plain line becomes a point like the rest, so what follows can sit under it. One with a shape of its own keeps it.
        return out((typed[number].firstMatch(of: /^\s*(?:[-*•+]\s|\d+[.)]\s|#)/) == nil ? "- " : "") + typed[number])
    }

    private mutating func out(_ line: String) -> [String] {
        defer { heading = nil; started = true }
        return (heading.map { (started ? [""] : []) + [$0] } ?? []) + [line]
    }

    private mutating func sift(_ line: String) -> [String] {
        let isIndented = line.hasPrefix("  ") || line.hasPrefix("\t")
        let line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return [] }
        if line.hasPrefix("#") {
            let title = line.drop { $0 == "#" }.replacing(Self.anyMarker, with: "").trimmingCharacters(in: .whitespaces)
            // A heading has no source of its own, so it only gets to be a short label.
            heading = title.isEmpty || title.count > 60 || !isSafe(title) || (!started && Speech(title).words == Speech(self.title).words) ? nil : "## " + Spelling.apply(names, to: title)
            isUnderTyped = false
            return []
        }

        var lines: [String] = []
        for match in line.matches(of: /\[\[\s*note:\s*(\d+)\s*\]\]/.ignoresCase()) { lines += place((Int(match.output.1) ?? 0) - 1) }
        // Only what's set under a typed line belongs to it.
        isUnderTyped = !lines.isEmpty || (isUnderTyped && isIndented)

        var sources: [String] = [], cited: [Int] = []
        for match in line.matches(of: Self.citation) {
            let numbers = match.output.1.split { !$0.isNumber }.compactMap { Int($0) }
            cited += numbers
            for marker in numbers.compactMap({ markers[$0] }) where !sources.contains(marker) { sources.append(marker) }
        }
        if quotes { return lines + cited.flatMap { pick($0) } }
        var text = line.replacing(Self.citation, with: "").replacing(Self.anyMarker, with: "")
        text = text.replacing(/^(?:[-*•+]|\d+[.)])\s+/, with: "").replacing(/\s+([.,;:!?])/) { $0.output.1 }.replacing(/\s{2,}/, with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !sources.isEmpty, text.contains(where: \.isLetter), isSafe(text), let claim = attributed(text, from: cited), isSafe(claim.text) else { return lines }
        kept += 1
        text = claim.text
        // Said on the line before or after the one it named.
        if let marker = claim.source.flatMap({ markers[$0] }), !sources.contains(marker) { sources = [marker] }
        return lines + out((isUnderTyped && isIndented ? "  - " : "- ") + Spelling.apply(names, to: text) + " " + sources.joined(separator: " "))
    }

    private mutating func pick(_ number: Int) -> [String] {
        guard let source = said[number], let marker = markers[number], picked.insert(number).inserted else { return [] }
        var words = Cleaner.tidy(source.words.split(whereSeparator: \.isNewline).joined(separator: " "))
        // A question isn't something that was said to be so, nor is the "Good." in front of it. And nothing is worth saying twice.
        let isTold = TextRules.sentences(in: words).contains { !$0.hasSuffix("?") && $0.split(separator: " ").count > 2 }
        guard words.contains(where: \.isLetter), !words.hasSuffix("?") || isTold, isSafe(words),
              shown.insert(source.who + " " + Speech(words).words.joined(separator: " ")).inserted else { return [] }
        kept += 1
        if isGathering { return ["[\(number)] \(source.who): \(words)"] }
        // What the person typed about this goes first, and what was said is the detail.
        let mine = typed.indices.filter { !placed.contains($0) && Self.isAbout(typed[$0], source.words) }.flatMap { place($0) }
        words = Spelling.apply(names, to: words)
        let point = mine.isEmpty ? "- " : "  - "
        return mine + out(source.who == "Typed note" ? "\(point)\(words) \(marker)" : "\(point)\(short(source.who)): “\(words)” \(marker)")
    }

    /// A page of quotes with full names on every line is hard to read, so it's first names unless two people share one.
    private func short(_ who: String) -> String {
        guard who != "Me" else { return "You" }
        guard who.firstMatch(of: /^Voice \d+$/) == nil, let first = who.split(separator: " ").first, first.count > 1, !first.hasSuffix(".") else { return who }
        return Set(said.values.map(\.who)).count { $0.split(separator: " ").first == first } == 1 ? String(first) : who
    }

    /// Whether a typed line is about something that was said: most of its words come up, give or take their endings.
    private static func isAbout(_ typed: String, _ said: String) -> Bool {
        let wanted = Speech(typed).words.filter { $0.contains(where: \.isNumber) || ($0.count > 2 && !small.contains($0)) }.map(Speech.stem), heard = Set(Speech(said).words.map(Speech.stem))
        let found = wanted.count(where: heard.contains)
        return found > 0 && Double(found) >= Double(wanted.count) * 0.6
    }

    /// Small models copy what was said. "I'll send it Monday" is only true with the right person in front of it, and
    /// "we'll sign" may be all that's left of "I don't think we'll sign". So the whole sentence is quoted, with its speaker.
    /// Nil when nobody can be found who said it, as it would read like something the reader promised.
    private func attributed(_ text: String, from cited: [Int]) -> (text: String, source: Int?)? {
        guard isEnglish else { return (text, nil) }
        let original = text
        var text = "", end = original.startIndex
        for quote in original.matches(of: /[“"]([^”"]+)[”"]/) {
            let words = String(quote.output.1), parts = Self.words(words), lead = original[..<quote.range.lowerBound]
            // A word or two is a name for something, unless somebody said it.
            let isShort = parts.count < 4, isPersonal = parts.contains { Self.one.contains($0) || Self.group.contains($0) }
            if isShort, !isPersonal, lead.firstMatch(of: /(?:said|says|told \w+|replied|answered|:),?\s*$/.ignoresCase()) == nil {
                // Only what was really said gets quote marks.
                let isSaid = cited.contains { number in said[number].map { (" " + Self.words($0.words).joined(separator: " ") + " ").contains(" " + parts.joined(separator: " ") + " ") } == true }
                text += original[end ..< quote.range.lowerBound] + (isSaid ? quote.output.0 : quote.output.1)
                end = quote.range.upperBound
                continue
            }
            guard let (number, sentence) = isShort ? spoken(words, from: cited) : find(words, from: cited) ?? spoken(words, from: cited) else { return nil }
            // It was somebody else who said it.
            if let named = named(in: String(lead)) ?? named(in: String(original[quote.range.upperBound...])), named != said[number]?.who {
                return ("\(Self.shown(said[number]!.who)): “\(sentence)”", number)
            }
            // "We will sign" may be all that's left of "I don't think we will sign", so it's the whole sentence.
            text += original[end ..< quote.range.lowerBound] + (Self.words(sentence) == Self.words(words) ? quote.output.0 : "“\(sentence)”")
            end = quote.range.upperBound
        }
        text += original[end...]
        let claim = text.replacing(/^[^:“"]{1,40}:\s+/, with: "")
        // "Dana said “I'll sign”" already says whose words they are.
        let outside = claim.replacing(/“[^”]*”|"[^"]*"/, with: " ")
        let voice = outside.contains(where: \.isLetter) ? Self.words(outside) : Self.words(claim)
        let isOne = voice.contains(where: Self.one.contains)
        guard isOne || voice.contains(where: Self.group.contains) else { return (text, nil) }
        if let (number, sentence) = find(claim, from: cited) { return ("\(Self.shown(said[number]!.who)): “\(sentence)”", number) }
        // "We" is often everyone in the meeting, which is fair to say.
        return isOne ? nil : (text, nil)
    }

    /// Who said it, in the lines it's from or the ones next to them.
    private func find(_ words: String, from cited: [Int]) -> (number: Int, sentence: String)? {
        for number in cited + cited.flatMap({ [$0 &- 1, $0 &+ 1] }) {
            if let sentence = said[number].flatMap({ Self.sentence(in: $0.words, saying: words) }) { return (number, sentence) }
        }
        return nil
    }

    /// Word for word, for a word or two and for speech that runs on without full stops. What led up to it comes along, as
    /// that can be "I don't think".
    private func spoken(_ quote: String, from cited: [Int]) -> (number: Int, sentence: String)? {
        let wanted = Self.words(quote)
        for number in cited + cited.flatMap({ [$0 &- 1, $0 &+ 1] }) {
            for sentence in said[number].map({ TextRules.sentences(in: $0.words) }) ?? [] {
                let parts = sentence.split(whereSeparator: \.isWhitespace).flatMap { part in Self.words(String(part)).map { (word: $0, part: part) } }
                guard !wanted.isEmpty, let start = parts.indices.first(where: { parts[$0...].prefix(wanted.count).map(\.word) == wanted }) else { continue }
                let end = start + wanted.count
                // Nothing around it that turns it around.
                if wanted.count < 4, !wanted.contains(where: { Self.one.contains($0) || Self.group.contains($0) }), !parts.contains(where: { Self.turning.contains($0.word) || $0.word.hasSuffix("n't") }) { return (number, quote) }
                guard parts.count > 45 else { return (number, sentence.split(whereSeparator: \.isNewline).joined(separator: " ")) }
                let from = sentence[..<parts[max(0, start - 12)].part.startIndex], rest = sentence[parts[end - 1].part.endIndex...]
                return (number, (from.isEmpty ? "" : "…") + sentence[from.endIndex ..< rest.startIndex].split(whereSeparator: \.isNewline).joined(separator: " ") + (rest.isEmpty ? "" : "…"))
            }
        }
        return nil
    }

    private static let turning: Set<String> = ["not", "no", "never", "without", "nobody", "nothing", "if", "unless", "think", "maybe", "might", "cannot", "doubt", "hardly"]

    private static func shown(_ who: String) -> String {
        switch who { case "Me": "You"; case "Typed note": "Your notes"; default: who }
    }

    /// The first person mentioned, of those who spoke.
    private func named(in text: String) -> String? {
        let text = " " + Self.words(text).joined(separator: " ") + " "
        return Set(said.values.map(\.who)).compactMap { who -> (String, String.Index)? in
            let names = who == "Me" ? ["you", "your"] : who.contains(where: \.isNumber) ? [who.lowercased()] : [who.lowercased(), Self.words(who).first ?? ""]
            return names.compactMap { text.range(of: " \($0) ")?.lowerBound }.min().map { (who, $0) }
        }.min { $0.1 < $1.1 }?.0
    }

    /// The sentence or two that `claim` was copied from, whole.
    private static func sentence(in source: String, saying claim: String) -> String? {
        let wanted = content(claim)
        guard !wanted.isEmpty else { return nil }
        let sentences = TextRules.sentences(in: source)
        for length in 1 ... 3 {
            for start in sentences.indices.dropLast(length - 1) {
                let run = sentences[start ..< start + length].joined(separator: " ")
                guard Double(wanted.intersection(content(run)).count) >= Double(wanted.count) * 0.8 else { continue }
                // Speech without full stops can run on for minutes, and that isn't a quote.
                return words(run).count <= 45 ? run.split(whereSeparator: \.isNewline).joined(separator: " ") : nil
            }
        }
        return nil
    }

    private static let one: Set<String> = ["i", "i'll", "i'm", "i've", "i'd", "me", "my", "mine", "myself"]
    private static let group: Set<String> = ["we", "we'll", "we're", "we've", "we'd", "us", "our", "ours", "ourselves"]
    private static let small: Set<String> = ["the", "and", "for", "that", "this", "with", "you", "are", "was", "will", "can", "it's", "that's"]

    /// The words that carry the meaning.
    private static func content(_ text: String) -> Set<String> {
        Set(words(text).filter { $0.count > 2 && !one.contains($0) && !group.contains($0) && !small.contains($0) })
    }

    /// The US isn't us.
    private static func words(_ text: String) -> [String] {
        text.replacing("’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map { $0 == "US" ? "U.S." : $0.lowercased() }
    }

    /// No links or HTML, which could carry words out of the app, and no names or dates that nobody said.
    private func isSafe(_ text: String) -> Bool {
        !text.contains("](") && !text.contains("://") && !text.contains(/<[a-zA-Z\/!]/) && known.covers(text)
    }

    private static var citation: Regex<(Substring, Substring)> { /\[{1,2}\s*(\d+(?:\s*[,;–-]\s*\d+)*)\s*\]{1,2}/ }
    private static var anyMarker: Regex<Substring> { /\[\[.*?\]\]/ }
}

/// What the meeting really contains, to catch names and dates the model made up.
struct Known {
    private let text: String
    private let sounds: Sounds
    /// Attendees who never come up. The model has seen their names in the spelling list, so it might hand them a task.
    private let strangers: Set<String>

    init(text: [String], people: [Person]) {
        self.text = text.joined(separator: "\n")
        let sounds = Sounds(self.text)
        self.sounds = sounds
        strangers = Set(people.compactMap { Hints.name($0.name) }.filter { sounds.matches(in: $0).isEmpty }.flatMap(Sounds.words))
    }

    func covers(_ claim: String) -> Bool {
        let said = Sounds.words(claim)
        guard strangers.isDisjoint(with: said) else { return false }
        for word in said.map({ $0.lowercased() }) {
            guard let day = Self.dates.first(where: { word == $0 || word == $0 + "s" }) else { continue }
            guard sounds.words.contains(where: { $0.hasPrefix(day) || $0 == day.prefix(3) }) else { return false }
        }
        return claim.matches(of: /\d{4}-\d{2}-\d{2}/).allSatisfy { text.contains($0.output) }
    }

    /// Not May or March, which are also ordinary words.
    private static let dates = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "april", "june", "july",
                                "august", "september", "october", "november", "december"]
}
