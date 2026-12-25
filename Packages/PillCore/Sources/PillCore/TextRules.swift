import Foundation

public enum TextRules {
    /// Small models read about 2,000 tokens at most. Long dictations go through them a few sentences at a time.
    public static func pieces(of text: String, limit: Int = 900) -> [String] {
        var pieces: [String] = []
        for sentence in sentences(in: text).flatMap({ split($0, limit: limit) }) {
            if let last = pieces.last, last.count + sentence.count < limit {
                pieces[pieces.count - 1] = last + " " + sentence
            } else {
                pieces.append(sentence)
            }
        }
        return pieces
    }

    /// Whole sentences. "I don't think Mr. Harlow will sign" is one, and taken for two, the second says the opposite.
    public static func sentences(in text: String) -> [String] {
        var sentences: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty else { return }
            if let last = sentences.last, !isFinished(last) || sentence.first?.isLowercase == true { sentences[sentences.count - 1] = last + " " + sentence }
            else { sentences.append(sentence) }
        }
        return sentences
    }

    /// Whether these words end where a sentence does, and not at "Mr." or in the middle.
    public static func isFinished(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"”’')")))
        guard let last = text.last, ".!?…。！？".contains(last) else { return false }
        return last != "." || text.firstMatch(of: /(?:^|[\s(])(?:Mr|Mrs|Ms|Mx|Dr|Prof|Rev|Hon|Capt|Lt|Sgt|Col|Gen|Gov|Sen|Rep|St|Ave|Rd|Mt|Ft|Jr|Sr|vs|No|Nos|Inc|Ltd|Co|Corp|Dept|Est|etc|al|approx|e\.g|i\.e|[ap]\.m|(?:\p{Lu}\.)*\p{Lu})\.$/) == nil
    }

    /// A run-on with no full stops still has to fit.
    private static func split(_ sentence: String, limit: Int) -> [String] {
        guard sentence.count > limit else { return [sentence] }
        var parts: [String] = []
        var current = ""
        for word in sentence.split(separator: " ") {
            if !current.isEmpty, current.count + word.count + 1 > limit {
                parts.append(current)
                current = ""
            }
            current += current.isEmpty ? String(word) : " " + word
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Cleanup trims fillers and false starts. If it threw away most of a long passage, trust the raw words instead.
    public static func trusted(cleaned: String, raw: String) -> String {
        let cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return raw }
        if raw.count > 240, Double(cleaned.count) < Double(raw.count) * 0.4 { return raw }
        return cleaned
    }

    /// Two dictations in a row shouldn't run together.
    public static func spaced(_ text: String, after previous: Character?) -> String {
        guard let previous, let first = text.first else { return text }
        if previous.isWhitespace || previous.isNewline { return text }
        if "([{<\"'“‘/@#$-—–_".contains(previous) { return text }
        if ",.;:!?)]}%".contains(first) { return text }
        return " " + text
    }
}
