import Foundation
import NaturalLanguage

/// "Thursday at 3, no, Friday at 3" is only Friday. Puts right the corrections that are plain to see, where one day, time,
/// amount or name takes the place of another, without asking an AI. Anything less plain is left as it was said.
enum Corrections {
    private enum Kind { case number, money, ordinal, percent, day, month, name }

    private static let days: Set = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight"]
    private static let months: Set = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let numbers: Set = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "fifteen", "twenty", "thirty", "forty", "fifty", "noon", "midnight"]
    /// What can follow the right word and still belong to the first sentence: "at 5, no, 6 on the dock".
    private static let joins: Set = ["on", "at", "in", "for", "with", "to", "from", "by", "and", "or", "because", "if", "so", "but", "before", "after", "until"]

    /// What finishes a time: "five o'clock", "Tuesday morning".
    private static let times: Set = ["o'clock", "o’clock", "am", "pm", "a.m", "p.m", "sharp", "morning", "afternoon", "evening", "night"]

    static func apply(to text: String) -> String {
        var text = text, from = text.startIndex
        let cue = /\s*([,.;?…—–-]+)\s*(?:(?:oh|well|or|and|but),?\s+)?(?:(?:actually|no|nope|wait|sorry|i mean|rather|scratch that|strike that|make that|correction)\b[,.]?\s+)+/.ignoresCase()
        while let found = text[from...].firstMatch(of: cue) {
            let place = text.distance(from: text.startIndex, to: found.range.lowerBound)
            let before = text[..<found.range.lowerBound], after = text[found.range.upperBound...], isAsked = found.output.1.contains("?")
            if !isAsked || isRequest(before), let fixed = replace(before, with: isAsked ? asking(after) : after, endsSentence: found.output.1.contains { ".…;?".contains($0) }) {
                text = fixed
                // The right word may be corrected in turn, so look again from a little before it.
                from = text.index(text.startIndex, offsetBy: min(place, text.count))
                from = text[..<from].lastIndex(of: " ").map { text.index(after: $0) } ?? text.startIndex
            } else { from = text.index(text.startIndex, offsetBy: text.distance(from: text.startIndex, to: found.range.upperBound)) }
        }
        return text
    }

    /// "Can we do one? No, two" is a change of mind, because nobody asks that and answers it themselves. "Is it Tuesday? No,
    /// Wednesday" may well be both.
    private static func isRequest(_ before: Substring) -> Bool {
        let start = before.lastIndex { ".?!…\n".contains($0) }.map { before.index(after: $0) } ?? before.startIndex
        let asks = /\s*(?:(?:um|uh|so|and|but|or|okay|ok|well|hey|please|actually)\b,?\s+)*(?:(?:can|could|shall|should|would|may)\s|(?:will|do|did|are|were|have)\s+(?:you|we)\b|(?:how|what)\s+about\s)/.ignoresCase()
        return before[start...].prefixMatch(of: asks) != nil
    }

    /// The question mark came too early, so it moves to where the sentence really ends.
    private static func asking(_ after: Substring) -> Substring {
        guard let end = after.firstMatch(of: /[.?!…]+(?=\s|$)/), end.output == "." else { return after }
        return after[..<end.range.lowerBound] + "?" + after[end.range.upperBound...]
    }

    /// "Five, no, six people" is six people. "Five, no, six came back" isn't, and neither is "at five, no, six people came".
    private static func countsThings(_ number: Substring, _ next: Substring, after before: Substring?) -> Bool {
        guard kind(number, isFirst: false) == .number, !["at", "by", "until", "till", "before", "after", "around", "past"].contains(before?.lowercased()) else { return false }
        let words = "I need \(number) \(next)", tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = words
        return tagger.tag(at: words.index(words.endIndex, offsetBy: -1), unit: .word, scheme: .lexicalClass).0 == .noun
    }

    /// "On Monday. Sorry, Tuesday morning." and "We sold forty. No, fifty tickets, and ten are left" say nothing after the
    /// pause but the right thing. "Monday. No, Tuesday morning, I'm away" goes on to say something else.
    private static func isAllThatFollows(_ number: Substring, _ next: Substring, after before: Substring?, rest: Substring) -> Bool {
        guard [.number, .day].contains(kind(number, isFirst: false)),
              times.contains(next.lowercased()) || countsThings(number, next, after: before) else { return false }
        guard rest.first == "," else { return true }
        return rest.dropFirst().split(separator: " ", maxSplits: 1).first.map { joins.contains($0.lowercased()) } ?? true
    }

    private static func replace(_ before: Substring, with after: Substring, endsSentence: Bool) -> String? {
        let stop = after.firstMatch(of: /[,.?!;:…—]+(?=\s|$)/)?.range.lowerBound ?? after.endIndex
        let said = before.split(separator: " "), right = after[..<stop].split(separator: " ")
        for count in stride(from: min(right.count, said.count, 5), through: 1, by: -1) {
            let wrong = said.suffix(count), start = said.count - count
            if endsSentence, count + 1 == right.count, isAllThatFollows(right[count - 1], right[count], after: start > 0 ? said[start - 1] : nil, rest: after[stop...]) {
            } else if count < right.count, endsSentence || !(joins.contains(right[count].lowercased()) || countsThings(right[count - 1], right[count], after: start > 0 ? said[start - 1] : nil)) { continue }
            // "It's not 5, no, 6" already says which is right.
            guard !said[max(0, start - 3) ..< start].contains(where: { ["not", "never"].contains($0.lowercased()) || $0.lowercased().hasSuffix("n’t") || $0.lowercased().hasSuffix("n't") }),
                  !wrong.dropLast().contains(where: { $0.last.map { ",.?!;:…—".contains($0) } == true }) else { continue }
            let isFirst = start == 0 || said[start - 1].last.map { ".?!…".contains($0) } == true
            var swapped = 0, same = 0, odd = 0
            for (number, pair) in zip(wrong, right).enumerated() {
                if pair.0.lowercased() == pair.1.lowercased() { same += 1 }
                else if let kind = kind(pair.0, isFirst: isFirst && number == 0), kind == self.kind(pair.1, isFirst: false), kind != .name || !endsSentence { swapped += 1 }
                else { odd += 1 }
            }
            // "The blue one, or rather the green one" has the same words around the one that changed.
            guard odd == 0 && swapped > 0 || odd == 1 && swapped == 0 && same > 1 else { continue }
            var words = right.prefix(count).map(String.init)
            // A sentence began here only because of the pause.
            if words[0].lowercased() == wrong[wrong.startIndex].lowercased() { words[0] = String(wrong[wrong.startIndex]) }
            return String(before[..<wrong[wrong.startIndex].startIndex]) + words.joined(separator: " ") + after[right[count - 1].endIndex...]
        }
        return nil
    }

    private static func kind(_ word: Substring, isFirst: Bool) -> Kind? {
        let small = word.lowercased()
        if small.wholeMatch(of: /[$€£]\d[\d,.]*[km]?/) != nil { return .money }
        if small.wholeMatch(of: /\d[\d,.]*%/) != nil { return .percent }
        if small.wholeMatch(of: /\d+(?:st|nd|rd|th)/) != nil { return .ordinal }
        if numbers.contains(small) || small.wholeMatch(of: /\d[\d,.:]*(?:am|pm)?/) != nil { return .number }
        if days.contains(small) { return .day }
        // "May" and "March" are words as well, so only with a capital.
        if months.contains(small) { return word.first?.isUppercase == true ? .month : nil }
        return !isFirst && word.count > 1 && word.first?.isUppercase == true && word.dropFirst().allSatisfy { $0.isLowercase || "’'-".contains($0) } ? .name : nil
    }
}
