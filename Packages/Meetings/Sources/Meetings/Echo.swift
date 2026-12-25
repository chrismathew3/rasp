import Foundation

/// One spoken word and when it was said, in seconds into the meeting.
struct Word: Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
    /// The bare word, for comparing.
    var key: String
    /// Set once the microphone's echo of this word has been found, so a real repeat of it isn't taken for a second one.
    var isEchoed = false

    init(_ text: String, _ start: Double, _ end: Double) {
        self.text = text; self.start = start; self.end = end
        key = text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Spreads text over a stretch of time, for engines that don't time each word. Longer words get longer.
    static func spread(_ text: String, from start: Double, to end: Double) -> [Word] {
        let words = text.split(whereSeparator: \.isWhitespace)
        let each = (end - start) / Double(max(1, words.reduce(0) { $0 + $1.count + 2 }))
        var at = start
        return words.map { word in
            defer { at += each * Double(word.count + 2) }
            return Word(String(word), at, at + each * Double(word.count + 2))
        }
    }

    func isLike(_ other: Word) -> Bool {
        if key == other.key { return true }
        guard min(key.count, other.key.count) >= 4 else { return false }
        let changes = key.difference(from: other.key)
        return max(changes.insertions.count, changes.removals.count) * 3 <= max(key.count, other.key.count)
    }
}

/// On speakers, the microphone hears the other side too. This takes those words back out of "me".
///
/// An echo comes while the other side is still talking, with the same words, and rises and falls exactly as they do.
/// A person repeating or agreeing has to hear it first, so their words come after.
enum Echo {
    /// Measured on synthetic speech: echoes score above 0.87, a second voice below 0.67.
    private static let same: Float = 0.8
    /// Nobody says this many words in step with someone else.
    private static let certain = 6

    /// Whether everything the microphone heard in this stretch was the other side.
    static func isAll(_ start: Double, _ end: Double, me: Loudness, them: Loudness) -> Bool {
        // Word times are loose, so compare a little either side. Only moments when they were talking count.
        guard let likeness = me.likeness(to: them, start - 0.3, end + 0.6, atLeast: 15), likeness.score >= same else { return false }
        return me.own(besides: them, likeness, start, end).own < 8
    }

    /// `blur` is how far off the word times might be, in seconds.
    static func remove(from mine: [Word], theirs: inout [Word], me: Loudness, them: Loudness, blur: Double = 0) -> [Word] {
        guard let first = mine.first, let last = mine.last, them.isLoud(first.start - 0.4 - blur, last.end + 0.8 + blur) else { return mine }
        let pairs = match(mine, theirs, blur: blur)
        if blur == 0, isAll(first.start, last.end, me: me, them: them) {
            for index in pairs.values { theirs[index].isEchoed = true }
            return []
        }
        var echoed = Set<Int>(), used: [Int] = []
        for run in runs(pairs.keys.sorted()) {
            let matched = run.filter { pairs[$0] != nil }
            let start = theirs[pairs[run.lowerBound]!].start, end = theirs[pairs[run.upperBound]!].end
            guard matched.count * 5 >= run.count * 3, let likeness = me.likeness(to: them, start - 0.3, end + 0.6, atLeast: 10) else { continue }
            // Said while they were silent, it's a real repeat.
            let (own, theirs) = me.own(besides: them, likeness, mine[run.lowerBound].start, mine[run.upperBound].end)
            guard own * 2 < own + theirs || own + theirs == 0 else { continue }
            // A few words could be both people saying the same thing, so those have to sound like an echo as well.
            guard matched.count >= certain || likeness.score >= same else { continue }
            for index in run {
                // A word in the middle that isn't theirs is one of theirs misheard, unless I was talking over them.
                if let pair = pairs[index] { used.append(pair) } else if me.own(besides: them, likeness, mine[index].start, mine[index].end).own >= 8 { continue }
                echoed.insert(index)
            }
        }
        for index in used { theirs[index].isEchoed = true }
        return mine.indices.filter { !echoed.contains($0) }.map { mine[$0] }
    }

    /// My words that are also theirs, in the same order and at about the same time. Engines can time a lone word most of a second early.
    private static func match(_ mine: [Word], _ theirs: [Word], blur: Double) -> [Int: Int] {
        var pairs: [Int: Int] = [:], from = 0
        for (index, word) in mine.enumerated() where !word.key.isEmpty {
            guard let found = theirs.indices.dropFirst(from).first(where: {
                !theirs[$0].isEchoed && word.start - 0.4 - blur < theirs[$0].end && word.end + 0.8 + blur > theirs[$0].start && word.isLike(theirs[$0])
            }) else { continue }
            pairs[index] = found
            from = found + 1
        }
        return pairs
    }

    /// Groups matched words that are at most two apart, filling in the ones between.
    private static func runs(_ matched: [Int]) -> [ClosedRange<Int>] {
        matched.reduce(into: []) { runs, index in
            if let last = runs.last, index - last.upperBound <= 3 { runs[runs.count - 1] = last.lowerBound ... index } else { runs.append(index ... index) }
        }
    }
}
