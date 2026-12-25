import Foundation

/// Decides whether a cleanup can be trusted. A small model will answer a dictated question or write the poem it hears
/// mentioned, so nothing is pasted unless the words came from the person's mouth.
public enum Faithful {
    /// True when `cleaned` says what `heard` said: nothing invented, nothing important lost.
    public static func accepts(_ cleaned: String, from heard: String, allowing terms: [Term] = []) -> Bool {
        // The numbers of a list are layout. Nobody said them. And "nope" is often written "no".
        func plain(_ text: String) -> String { text.replacing(/\b(?:nope|nah)\b/.ignoresCase(), with: "no") }
        let before = Speech(plain(heard)), after = Speech(plain(cleaned).replacing(/(?m)^\s*\d{1,2}[.)]\s+/, with: ""))
        guard !after.words.isEmpty else { return before.words.allSatisfy(fillers.contains) }
        var allowed = Set(before.words), numbers = before.numbers
        for term in terms.map({ Speech($0.written) }) { allowed.formUnion(term.words); numbers.formUnion(term.numbers) }
        for word in before.words { allowed.formUnion(Spoken.whole(word)) }

        // "Six forty five in the morning" is 6:45 AM.
        if allowed.contains("morning") { allowed.insert("am") }
        if !allowed.isDisjoint(with: ["afternoon", "evening", "tonight", "night"]) { allowed.insert("pm") }

        // Joined and split words ("follow up", "followup") are the same speech.
        let run = before.words.joined()
        var invented = after.words.filter { !allowed.contains($0) && !glue.contains($0) && !$0.contains(where: \.isNumber) && !run.contains($0) && !(Spoken.whole($0).count > 1 && Spoken.whole($0).allSatisfy { allowed.contains($0) || ["am", "are", "is"].contains($0) }) }
        // "The twenty one we saw" can be "the 20 one we saw", as long as both halves are there.
        for (left, right) in before.splits where after.words.indices.contains(where: { after.words[$0] == left && after.words[($0 + 1)...].prefix(2).contains(right) }) { numbers.formUnion([left, right]) }
        let strange = after.words.filter { !allowed.contains($0) && !Speech.digits(in: $0).allSatisfy(numbers.contains) }
        if !strange.isEmpty {
            // Fifty for fifteen is worse than any typo.
            if before.hasNumbers { return false }
            // Numbers said in another language can't be checked.
            if before.words.contains(where: english.contains) { invented += strange }
        }
        guard invented.count <= max(after.words.count > 6 ? 1 : 0, after.words.count / 12) else { return false }
        // A new word is only ever a heard one put right. "Sure" and "Paris" were never said at all.
        var missing = before.words
        for word in after.words { if let place = missing.firstIndex(of: word) { missing.remove(at: place) } }
        guard invented.allSatisfy({ word in missing.contains { Spoken.isSame(word, as: $0) } }) else { return false }
        // A misheard word gets fixed here and there. Several new ones side by side are a sentence nobody said.
        let isNew = Set(invented)
        var newInARow = 0
        for word in after.words where !glue.contains(word) {
            newInARow = isNew.contains(word) ? newInARow + 1 : 0
            if newInARow == 3 { return false }
        }

        let turns = before.words.indices.filter { isTurn($0, in: before.words) }
        // Said once is written once. A word that turns up again in front is the model thinking out loud. Words fixed on the
        // way have their own limit above.
        func letters(_ words: [String]) -> Int { words.filter { !fillers.contains($0) && !glue.contains($0) && !$0.contains(where: \.isNumber) }.joined().count }
        guard letters(after.words.filter { !isNew.contains($0) }) <= letters(before.words) + max(3, letters(before.words) / 30) + terms.map(\.written.count).reduce(0, +) else { return false }
        // "Starts, at, eight, but, doors" is a list of words, not a sentence.
        guard cleaned.lowercased().matches(of: /\b(?:a|an|the|at|of|to|in|on|but|for|with|is|are)\s*,/).count < 2 || cleaned.count(where: { $0 == "," }) * 2 < after.words.count else { return false }
        return keepsSpeaker(before.words, after.words, allowing: terms.flatMap { Speech($0.written).words }) && !isReply(after.words, to: before.words, turns, new: isNew)
            && keepsAsking(plain(heard), after.words)
            && keepsStart(before.words, after.words, turns) && (!turns.isEmpty || keepsEnd(before.words, after.words, new: isNew)) && keepsEveryNo(before.words, after.words, turns) && keepsCorrection(before.words, after.words, turns)
            && keepsLastWord(before.words, after.words, turns) && keepsApart(before.words, after.words)
            && keepsQuestion(before.words, after.words, turns) && keepsMost(before.words, after.words, changesMind: !turns.isEmpty)
    }

    private static let fillers: Set<String> = [
        "um", "uh", "uhm", "er", "erm", "ah", "hmm", "mm", "like", "you", "know", "so", "okay", "ok", "well", "actually", "no", "wait", "sorry", "i", "mean", "the", "a", "and",
        "basically", "literally", "really", "just", "kind", "sort", "yeah", "right", "anyway", "scratch", "rather",
    ]
    private static let glue: Set<String> = ["a", "an", "the", "and", "or", "to", "of", "in", "on", "at", "is", "are", "was", "be", "for", "it", "that", "i", "we", "you"]
    private static let english: Set<String> = [
        "the", "and", "of", "for", "that", "you", "it", "to", "with", "this", "how", "what", "when", "where", "who", "why", "can", "could", "should", "would", "does", "did", "have", "your", "please",
    ]
    /// Said out loud, but written as a sign or a figure.
    private static let signs: Set<String> = [
        "dollar", "dollars", "cents", "euros", "pounds", "percent", "hundred", "thousand", "million", "half", "quarter", "past", "o'clock", "oh", "comma", "period", "full", "stop",
        "colon", "dash", "slash", "dot", "point", "question", "mark", "exclamation", "new", "line", "paragraph", "quote", "unquote", "bracket",
    ]

    private static let negatives: Set<String> = ["not", "never", "without", "none", "nothing", "nobody", "neither", "nor"]
    /// "No" says no after these. Anywhere else it's someone correcting themselves.
    private static let beforeNo: Set<String> = ["is", "are", "was", "were", "there's", "have", "has", "had", "with", "got", "need", "i've", "we've", "be", "means"]

    /// Where someone changes their mind: "Thursday, no, Friday".
    private static func isTurn(_ index: Int, in words: [String]) -> Bool {
        guard index > 0 else { return false }
        return switch words[index] {
        case "scratch", "wait", "sorry", "actually", "nevermind": true
        case "mistake", "bad": words[index - 1] == "my"
        case "forget", "scrap", "cancel", "strike", "ignore", "undo": index + 1 < words.count && ["it", "that"].contains(words[index + 1]) && !["not", "to", "never"].contains(words[index - 1])
        case "no": !beforeNo.contains(words[index - 1])
        case "mean": words[index - 1] == "i"
        case "rather": words[index - 1] == "or"
        case "that": words[index - 1] == "make"
        default: false
        }
    }

    /// Losing one small word can turn "don't send it" into "send it", so whatever was said no to must still be, and nothing else.
    private static func keepsEveryNo(_ before: [String], _ after: [String], _ turns: [Int]) -> Bool {
        let was = refusals(in: before), now = refusals(in: after)
        // "Sign today, no, don't" turns all of it around, so "don't sign" is right.
        var isReversed: Set<String> = []
        for turn in turns {
            let tail = before[(turn + 1)...].drop { $0 != "i" && $0 != "just" && fillers.contains($0) }, said = Set(before[..<turn])
            if reversal(in: Array(tail.prefix(10)), after: said) != nil { isReversed.formUnion(before[..<turn].suffix(12)) }
        }
        if !turns.isEmpty, before.indices.contains(where: { takesBack(at: $0, in: before, now) }) { return false }
        // Someone who changed their mind said it both ways, and either can be what they meant.
        for word in was.no.subtracting(was.yes) where now.yes.contains(word) && !now.no.contains(word) && !isReversed.contains(word) { return false }
        for word in now.no.subtracting(was.no) where was.yes.contains(word) && !isReversed.contains(word) { return false }
        return was.count == 0 || now.count > 0 || !turns.isEmpty
    }

    /// "Hana and Priya, no, not Hana" leaves Hana out. True when this "not" was dropped and Hana is still in.
    private static func takesBack(at index: Int, in before: [String], _ now: (no: Set<String>, yes: Set<String>, count: Int)) -> Bool {
        guard negatives.contains(before[index]) else { return false }
        let ahead = before[(index + 1)...].prefix(8), earlier = Set(before[..<index])
        let meant = ahead.indices.filter { !glue.contains(before[$0]) && !fillers.contains(before[$0]) }.prefix(4)
        // Said yes to before, no to now, and not brought up again.
        guard let first = meant.first, earlier.contains(before[first]), !before[(first + 1)...].contains(before[first]) else { return false }
        func isIn(_ word: String) -> Bool { now.yes.contains(word) && !now.no.contains(word) }
        let gone = meant.map { before[$0] }.filter(earlier.contains)
        if now.no.isDisjoint(with: gone), gone.allSatisfy(now.yes.contains) { return true }
        // "Not Priya or Owen" is both of them, so neither can stay.
        return meant.contains { one in
            one + 2 < before.count && ["or", "and", "nor"].contains(before[one + 1]) && earlier.contains(before[one]) && earlier.contains(before[one + 2]) && (isIn(before[one]) || isIn(before[one + 2]))
        }
    }

    /// "Thursday, actually no, Friday" means Friday. Keeping the wrong one is worse than keeping both.
    private static func keepsCorrection(_ before: [String], _ after: [String], _ turns: [Int]) -> Bool {
        for (place, turn) in turns.enumerated() {
            // Still there, so it was read as an apology or a pause, and nothing was picked.
            guard !isKept(before[turn], before, after) || before[turn] == "that" else { continue }
            // Up to the next change of mind, which may take this one back again.
            let next = place + 1 < turns.count ? turns[place + 1] : before.endIndex
            guard next == before.endIndex || next - turn > 3 else { continue }
            let said = Set(before[..<turn]), refused = refusals(in: Array(before[(turn + 1) ..< next])).no
            // Something said both before and after doesn't tell the two apart, and what was refused can go.
            let new = before[(turn + 1) ..< next].prefix(8).first { !refused.contains($0) && !said.contains($0) && !glue.contains($0) && !fillers.contains($0) && !signs.contains($0) && !["not", "do", "does", "did", "make"].contains($0) }
            if let new, !has(new, in: after) { return false }
        }
        return true
    }

    /// "Email the landlord, renew the insurance" is two jobs. "Email the landlord to renew the insurance" is one, so a "to"
    /// never goes between two words that were said side by side.
    private static func keepsApart(_ before: [String], _ after: [String]) -> Bool {
        let said = before.filter { !fillers.contains($0) }, pairs = Set(zip(said, said.dropFirst()).map { [$0, $1] })
        return !zip(after, zip(after.dropFirst(), after.dropFirst(2))).contains { $1.0 == "to" && pairs.contains([$0, $1.1]) && !pairs.contains([$0, "to"]) }
    }

    /// Whether a word is there as often as it was said. A "no" from another sentence doesn't count.
    private static func isKept(_ word: String, _ before: [String], _ after: [String]) -> Bool { after.count { $0 == word } >= before.count { $0 == word } }

    /// "Send it today, actually no, don't" can't come out as "send it today". Small models like to keep the first half and
    /// drop the change of mind, so whatever it changed has to show.
    private static func keepsLastWord(_ before: [String], _ after: [String], _ turns: [Int]) -> Bool {
        func isMeant(_ word: String) -> Bool {
            !fillers.contains(word) && !glue.contains(word) && !signs.contains(word) && !negatives.contains(word) && !helpers.contains(word) && !["please", "just", "only", "oh"].contains(word)
        }
        // "Oh wait, actually no" is one change of mind.
        var groups: [ClosedRange<Int>] = []
        for turn in turns {
            if let last = groups.last, before[(last.upperBound + 1) ..< turn].allSatisfy({ fillers.contains($0) || $0 == "oh" || $0 == "that" }) { groups[groups.count - 1] = last.lowerBound ... turn }
            else { groups.append(turn ... turn) }
        }
        let refused = refusals(in: before).count, refuses = refusals(in: after).count
        for (place, group) in groups.enumerated() {
            let firm = turns.filter(group.contains).map { before[$0] }.filter { $0 != "actually" }
            // Still there, with every "not" and what came after, so nobody had to choose.
            let ending = before[(group.upperBound + 1)...].prefix(5).filter { !fillers.contains($0) && !glue.contains($0) && !signs.contains($0) }
            if refuses >= refused, ending.count > 2 ? ending.contains(where: { has($0, in: after) }) : ending.allSatisfy({ isKept($0, before, after) || !helpers.contains($0) }), (firm.isEmpty ? ["actually"] : firm).allSatisfy({ $0 != "that" && isKept($0, before, after) }) { continue }
            let start = place > 0 ? groups[place - 1].upperBound + 1 : 0, end = place + 1 < groups.count ? groups[place + 1].lowerBound : before.endIndex
            let clause = Set(before[start ..< group.lowerBound].suffix(12).filter(isMeant)), said = Set(before[..<group.lowerBound])
            let isDropped = clause.isEmpty || clause.count { has($0, in: after) } * 2 < clause.count
            let wasRefused = refusals(in: Array(before[start ..< group.lowerBound])).count > 0
            let tail = Array(before[(group.upperBound + 1) ..< end].drop { ($0 != "just" && $0 != "i" && fillers.contains($0)) || $0 == "oh" || $0 == "that" || $0 == "it" && firm.last.map(cancels.contains) == true })
            let meant = tail.filter(isMeant)

            // "Send it today, actually no."
            if tail.allSatisfy({ fillers.contains($0) || glue.contains($0) }) {
                if firm.contains(where: { ["no", "nevermind"].contains($0) || cancels.contains($0) }), !isDropped { return false }
                continue
            }
            switch reversal(in: tail, after: said) {
            case false?: if refuses < refused, !isDropped { return false }
            case true?: if refuses >= refused, wasRefused { return false }
            case nil: break
            }
            // "Tell her I'm not coming, no, tell her I'm coming." The same words again, without the "not".
            if !firm.isEmpty || meant == Array(meant.filter(said.contains)), wasRefused, !tail.contains(where: negatives.contains), !meant.isEmpty, meant.allSatisfy(said.contains), refuses >= refused { return false }
            // "Yes, no, no" to the same question.
            if let answer = tail.last(where: { ["yes", "no"].contains($0) }), before[start ..< group.lowerBound].contains(answer == "no" ? "yes" : "no"), after.last(where: { ["yes", "no"].contains($0) }) != answer { return false }
            // "No, not Hana" is about her, which has its own rule.
            if tail.prefix(4).contains(where: negatives.contains) { continue }
            // "Turn it off. Leave it on." Both halves are there, and nothing says which one counts. Nor when only the order
            // changed, as in "Sam pays Ana, no, Ana pays Sam".
            if firm.contains("no") || firm.isEmpty, reversal(in: tail, after: said) == nil, !meant.isEmpty {
                let rest = clause.subtracting(meant), order = before[start ..< group.lowerBound].suffix(12).filter(isMeant)
                // "Invite everyone, no, everyone except Owen." Said twice and written once, so the halves were joined.
                let again = clause.intersection(meant), isTwice = again.contains { word in after.count { $0 == word } > 1 }, isJoined = !again.isEmpty && !isTwice
                if firm.isEmpty && !(isTwice && clause.contains(meant[0])) { } else if rest.isEmpty ? clause == Set(meant) && order != meant : !isJoined && rest.allSatisfy({ has($0, in: after) }) && meant.allSatisfy({ has($0, in: after) }) { return false }
            }
            // "Leo owes Tom, sorry, Tom owes Leo." The same words the other way round, and nothing says which one counts.
            if !firm.isEmpty, reversal(in: tail, after: said) == nil, clause == Set(meant), before[start ..< group.lowerBound].suffix(12).filter(isMeant) != meant { return false }
            // "Hana and Priya, no, just Priya." Someone has to go.
            let isNarrower = ["just", "only"].contains(tail[0]) && !isKept(tail[0], before, after)
            if isNarrower ? tail.first(where: isMeant).map(said.contains) == true : !firm.isEmpty && !meant.isEmpty && meant.allSatisfy(said.contains) {
                let rest = clause.subtracting(meant)
                if !rest.isEmpty, rest.allSatisfy({ has($0, in: after) }) { return false }
            }
        }
        return true
    }

    /// What comes after a change of mind when it's about everything before it: false for "no, don't", true for "no, we can".
    private static func reversal(in tail: [String], after said: Set<String>) -> Bool? {
        if let no = tail.prefix(4).firstIndex(where: negatives.contains) {
            let about = tail[(no + 1)...].prefix(4).first { !glue.contains($0) && !fillers.contains($0) }
            return about.map(said.contains) == true ? nil : false
        }
        guard let help = tail.prefix(3).firstIndex(where: helpers.contains), tail[..<help].allSatisfy({ glue.contains($0) || fillers.contains($0) }),
              help + 1 == tail.count || !["you", "we", "i", "they", "he", "she", "it", "the", "a", "that", "this"].contains(tail[help + 1]) else { return nil }
        let about = tail[(help + 1)...].first { !glue.contains($0) && !fillers.contains($0) }
        return about.map(said.contains) == false ? nil : true
    }

    /// With "that" or "it" behind them, these take back what was just said.
    private static let cancels: Set<String> = ["scratch", "forget", "scrap", "cancel", "strike", "ignore", "undo"]

    /// "Can you book a table" isn't "I can book a table". Nobody becomes someone else on the way to the page.
    private static func keepsSpeaker(_ before: [String], _ after: [String], allowing extra: [String]) -> Bool {
        // "Were going" is "we're going" when the apostrophe got lost.
        let bare = Set(["were", "im", "ive", "youre", "youve"]).intersection(before)
        let after = after.map { word in word.contains("'") && bare.contains(word.replacing("'", with: "")) ? "" : word }
        for person in Spoken.Person.allCases where after.count(where: { Spoken.person($0) == person }) > (before + extra).count(where: { Spoken.person($0) == person }) { return false }
        // "Can you call me" and "I can call you" have one of each, so look at who does what.
        let was = whoDoesWhat(before)
        return whoDoesWhat(after).allSatisfy { word, people in was[word].map { !$0.isDisjoint(with: people) } ?? true }
    }

    /// Each word with the person right in front of it: you and "call" in "can you call me", me and "address" in "my address".
    private static func whoDoesWhat(_ words: [String]) -> [String: Set<Spoken.Person>] {
        var found: [String: Set<Spoken.Person>] = [:]
        for (index, word) in words.enumerated() {
            // "Let's do your dinner" is about both of us.
            guard let person = Spoken.person(word), word != "let's" else { continue }
            let next = words[(index + 1)...].prefix(4).first { Spoken.person($0) != nil || !(fillers.contains($0) || glue.contains($0) || helpers.contains($0) || negatives.contains($0) || ["will", "have"].contains($0)) }
            if let next, Spoken.person(next) == nil { found[next, default: []].insert(person) }
        }
        return found
    }

    /// "Sure, the van is booked" and "Booking a table for six" are answers, even when they're made of words that were said.
    private static func isReply(_ after: [String], to before: [String], _ turns: [Int], new: Set<String>) -> Bool {
        guard let first = after.first(where: { !fillers.contains($0) }) else { return false }
        if turns.isEmpty, openers.contains(first), !before.prefix(6).contains(where: { Spoken.isSame(first, as: $0) }) { return true }
        // "Booked", "sent" and "adding" say it's done. An order that was only misheard sounds the same as the one that was given.
        guard new.contains(first), let said = before.first(where: { !fillers.contains($0) && !glue.contains($0) }), Spoken.isSame(first, as: said) else { return false }
        return Spoken.letters(first) != Spoken.letters(said)
    }

    private static let openers: Set<String> = [
        "sure", "certainly", "absolutely", "definitely", "course", "yes", "great", "done", "understood", "unfortunately", "apologies", "happy", "hello", "hi", "here", "here's",
    ]

    /// "Is the shop open?" isn't "the shop is open". Goes through every question that was heard, wherever it stands.
    private static func keepsAsking(_ heard: String, _ after: [String]) -> Bool {
        var sentences = heard.split(whereSeparator: { ".?!…;\n".contains($0) }).map { Speech(String($0)).words }.filter { !$0.isEmpty }
        // "3.30" isn't the end of anything.
        sentences = sentences.reduce(into: []) { all, words in if words[0].first?.isNumber == true, !all.isEmpty { all[all.count - 1] += words } else { all.append(words) } }
        for (number, words) in sentences.enumerated() {
            guard let start = words.firstIndex(where: { Spoken.person($0) != nil || !fillers.contains($0) }), asking.contains(words[start]),
                  let who = words[(start + 1)...].first(where: { !["um", "uh", "uhm", "the", "a", "an", "not"].contains($0) }) else { continue }
            // "Can you, no, could you" starts again, and so can the next sentence.
            if words.indices.contains(where: { $0 > start && $0 <= start + 3 && isTurn($0, in: words) }) { continue }
            let rest = words[(start + 2)...] + sentences[(number + 1)...].joined()
            if rest.contains(where: { asking.contains($0) }), !after.contains(words[start]) { continue }
            let asked = after.indices.contains { place in after[place].replacing("'", with: "") == words[start] && after[(place + 1)...].prefix(4).contains { $0 == who || Spoken.isSame($0, as: who) } }
            guard asked || !after.contains(who) else { return false }
        }
        return true
    }

    /// In front of who it's about, these ask.
    private static let asking: Set<String> = ["can", "could", "would", "should", "will", "do", "does", "did", "is", "are", "was", "were", "am"]

    /// "Please add rice to the list" isn't "rice to the list".
    private static func keepsStart(_ before: [String], _ after: [String], _ turns: [Int]) -> Bool {
        guard let first = before.indices.first(where: { !fillers.contains(before[$0]) && !glue.contains(before[$0]) && !["please", "oh", "hey", "hi", "hello", "yes", "thanks", "think", "guess", "say", "here", "here's", "then", "now", "alright", "honestly"].contains(before[$0]) && !($0 > 0 && before[$0] == "what" && before[..<$0].contains("here")) }),
              first < 6, !signs.contains(before[first]), !helpers.contains(before[first]), !negatives.contains(before[first]), !before[first].contains(where: \.isNumber) else { return true }
        // Taken back a moment later, unless it was said again. Then the rest of it went too. "Tell the kids dinner's at six and
        // no screens" takes nothing back.
        if let turn = turns.first(where: { $0 > first && $0 < first + 14 }), !before[turn...].contains(before[first]) {
            let rest = before[(first + 1) ..< turn].filter { !before[turn...].contains($0) && !fillers.contains($0) && !glue.contains($0) && !signs.contains($0) && !helpers.contains($0) && !negatives.contains($0) }
            if rest.isEmpty || rest.count(where: { has($0, in: after) }) * 2 <= rest.count { return true }
        }
        return has(before[first], in: after) || after.joined().contains(before[first])
    }

    /// "Try the other supplier" isn't "try the other".
    private static func keepsEnd(_ before: [String], _ after: [String], new: Set<String>) -> Bool {
        guard let last = before.indices.last(where: { !fillers.contains(before[$0]) && !glue.contains(before[$0]) }), last >= before.count - 3, !signs.contains(before[last]), !helpers.contains(before[last]),
              !negatives.contains(before[last]), !before[last].contains(where: \.isNumber), !["please", "thanks", "then", "though", "too", "now", "yes", "that's", "it's", "guess", "think", "say", "all", "there", "something", "stuff", "whatever", "sense", "alright", "honestly", "morning", "afternoon", "evening", "night"].contains(before[last]) else { return true }
        // Written another way, or a misheard word put right.
        if after.suffix(3).contains(where: { new.contains($0) || !before.contains($0) }) || after.joined().contains(before[last]) { return true }
        let word = before[last], start = word.prefix(max(4, word.count - 3))
        return after.contains { $0 == word || word.count > 3 && $0.hasPrefix(start) }
    }

    private static let helpers: Set<String> = ["do", "does", "did", "can", "could", "will", "would", "should", "is", "are", "was", "were", "have", "has", "had", "am"]

    /// A question stays a question.
    private static func keepsQuestion(_ before: [String], _ after: [String], _ turns: [Int]) -> Bool {
        guard after.count <= 12, let start = before.firstIndex(where: { !fillers.contains($0) }), questions.contains(before[start]), !after.flatMap(Spoken.whole).contains(before[start]) else { return true }
        if before.dropFirst(start + 1).first == "not" { return true }
        // "Can you, no, could you ask" starts again with another one.
        return before[(turns.last ?? before.endIndex - 1)...].dropFirst().first { !fillers.contains($0) }.map { questions.contains($0) && after.contains($0) } ?? false
    }

    /// Tidying takes out ums and false starts, not half of what was said.
    private static func keepsMost(_ before: [String], _ after: [String], changesMind: Bool) -> Bool {
        let meant = Set(before.filter { !fillers.contains($0) && !glue.contains($0) && !signs.contains($0) })
        guard meant.count >= 3 else { return true }
        let run = after.joined(), kept = meant.count { has($0, in: after) || run.contains($0) }
        return Double(kept) >= Double(meant.count) * (changesMind ? 0.4 : 0.6)
    }

    /// Whether a word is there, give or take its ending.
    private static func has(_ word: String, in words: [String]) -> Bool {
        words.contains(word) || (word.count > 3 && !word.contains(where: \.isNumber) && words.contains { $0.hasPrefix(word.prefix(4)) })
    }

    /// The words that were said no to, and the ones that weren't.
    private static func refusals(in words: [String]) -> (no: Set<String>, yes: Set<String>, count: Int) {
        var no: Set<Int> = [], count = 0
        for (index, word) in words.enumerated() {
            guard negatives.contains(word) || (word == "no" && index > 0 && beforeNo.contains(words[index - 1])) else { continue }
            count += 1
            if let next = words[(index + 1)...].prefix(4).firstIndex(where: { !glue.contains($0) && !fillers.contains($0) }) { no.insert(next) }
        }
        let meant = words.indices.filter { !glue.contains(words[$0]) && !fillers.contains(words[$0]) }
        return (Set(no.map { words[$0] }), Set(meant.filter { !no.contains($0) }.map { words[$0] }), count)
    }

    private static let questions: Set<String> = ["what", "who", "where", "when", "why", "how", "which", "can", "could", "would", "should", "do", "does", "did", "is", "are", "will"]
}

/// What two spellings of the same sound have in common, and who a word is about.
enum Spoken {
    enum Person: CaseIterable { case me, us, you }

    static func person(_ word: String) -> Person? {
        switch word {
        case "i", "me", "my", "mine", "myself", "i'm", "i'll", "i've", "i'd": .me
        case "we", "us", "our", "ours", "ourselves", "we're", "we'll", "we've", "we'd", "let's": .us
        case "you", "your", "yours", "yourself", "you're", "you'll", "you've", "you'd": .you
        default: nil
        }
    }

    /// "I'll" is "I will".
    static func whole(_ word: String) -> [String] {
        guard let cut = word.lastIndex(of: "'"), cut > word.startIndex else { return [word] }
        let front = String(word[..<cut])
        return switch word[cut...] {
        case "'m": [front, "am"]
        case "'re": [front, "are"]
        case "'ve": [front, "have"]
        case "'ll": [front, "will"]
        case "'s": [front, "is"]
        default: [word]
        }
    }

    /// Whether one word can be the other, misheard or with another ending: "their" for "there", "deliveries" for "delivery".
    static func isSame(_ one: String, as other: String) -> Bool {
        if one == other || written.contains([one, other]) { return true }
        let one = plain(one), other = plain(other), short = min(one.count, other.count), long = max(one.count, other.count)
        guard short > 0 else { return false }
        if short > 2, long - short < 5, one.hasPrefix(other) || other.hasPrefix(one) || one.hasSuffix(other) || other.hasSuffix(one) { return true }
        if short > 3, one.prefix(short - 1) == other.prefix(short - 1), long - short < 4 { return true }
        // Scripts without these letters have to match exactly.
        let sound = groups(one)
        if long - short < 4, !sound.isEmpty, sound == groups(other), one.first == other.first || sound.count > 1 { return true }
        return apart(Array(one), Array(other)) <= long / 4
    }

    /// Its consonants. "Write" and "right" have the same ones. "Send" and "sent" don't.
    static func letters(_ word: String) -> String {
        plain(word).reduce(into: "") { all, letter in if !"aeiouy".contains(letter), all.last != letter { all.append(letter) } }
    }

    /// Written two ways, said the same or nearly.
    private static let written: Set<Set<String>> = [
        ["yeah", "yes"], ["yep", "yes"], ["yup", "yes"], ["ok", "okay"], ["cause", "because"], ["cos", "because"], ["em", "them"], ["dr", "doctor"], ["mr", "mister"], ["vs", "versus"], ["st", "saint"], ["st", "street"],
    ]

    /// Without accents, apostrophes and letters nobody says.
    private static func plain(_ word: String) -> String {
        var word = word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacing("'", with: "").replacing("gh", with: "").replacing("ph", with: "f").replacing("wh", with: "w")
        if word.hasPrefix("wr") || word.hasPrefix("kn") { word.removeFirst() }
        return word
    }

    /// Consonants in groups that sound alike.
    private static func groups(_ word: String) -> String {
        word.reduce(into: "") { all, letter in
            let group: Character? = switch letter {
            case "b", "f", "p", "v": "1"
            case "c", "g", "j", "k", "q", "s", "x", "z": "2"
            case "d", "t": "3"
            case "l": "4"
            case "m", "n": "5"
            case "r": "6"
            default: nil
            }
            if let group, all.last != group { all.append(group) }
        }
    }

    /// How many letters have to change to turn one into the other.
    private static func apart(_ one: [Character], _ other: [Character]) -> Int {
        var row = Array(0 ... other.count)
        for (i, a) in one.enumerated() {
            var corner = row[0]
            row[0] = i + 1
            for (j, b) in other.enumerated() { (corner, row[j + 1]) = (row[j + 1], min(row[j] + 1, row[j + 1] + 1, corner + (a == b ? 0 : 1))) }
        }
        return row[other.count]
    }
}

/// Words made ready to compare: in small letters, with "don't" as "do not" and every number in figures.
public struct Speech {
    public private(set) var words: [String] = []
    /// Every way its numbers can be written. "Two fifty" can be 2, 50 or 250.
    private(set) var numbers: Set<String> = ["00"]
    /// The two numbers that may have been said where one was heard: "a hundred and two" can be 100 and 2.
    private(set) var splits: [(String, String)] = []
    var hasNumbers: Bool { numbers.count > 1 }

    public init(_ text: String) {
        let plain = text.lowercased().replacing("’", with: "'").replacing(/(\d),(?=\d{3}(?!\d))/) { $0.output.1 }
            .replacing(/(\d)\.(?=\d)/) { "\($0.output.1) \(Self.point) " }
        read(plain.split { !($0.isLetter || $0.isNumber || $0 == "'") }.flatMap { word -> [String] in
            switch word {
            case "won't": ["will", "not"]
            case "can't", "cannot": ["can", "not"]
            case "gonna": ["going", "to"]
            case "wanna": ["want", "to"]
            case "gotta": ["got", "to"]
            case "kinda": ["kind", "of"]
            case _ where word.hasSuffix("n't"): [String(word.dropLast(3)), "not"]
            default: [String(word)]
            }
        })
    }

    /// One of a thing and many of it are the same word. Nothing cleverer, or "party" is "part" and "parking" is "park".
    public static func stem(_ word: String) -> String {
        let word = word.hasSuffix("'s") ? String(word.dropLast(2)) : word
        guard word.count > 3, word.hasSuffix("s"), !["ss", "us", "is"].contains(where: word.hasSuffix) else { return word }
        if word.count > 4, word.hasSuffix("ies") { return word.dropLast(3) + "y" }
        return String(word.dropLast(["ches", "shes", "sses", "xes", "zes"].contains(where: word.hasSuffix) ? 2 : 1))
    }

    /// The figures in a word such as "10am", without zeros in front.
    static func digits(in word: String) -> [String] { word.matches(of: /[0-9]+/).map { bare(String($0.output)) } }

    private static func bare(_ digits: String) -> String {
        let bare = digits.drop { $0 == "0" }
        return bare.isEmpty ? (digits.count > 1 ? "00" : "0") : String(bare)
    }

    private mutating func read(_ heard: [String]) {
        // Numbers said one after another, as in a phone number or "nineteen eighty four".
        var row: [String] = [], index = 0
        func ways(_ row: [String]) -> [String] { row.indices.flatMap { start in row.indices[start...].prefix(12).map { row[start ... $0].joined() } } }
        while index < heard.count {
            guard let (value, end) = Self.number(in: heard, from: index) else {
                let word = heard[index]
                // "3.5" isn't 35, and "one point five million" isn't 5 million.
                if word == Self.point || word == "point", let whole = words.last.flatMap({ Int($0) }), let (value, end) = Self.fraction(in: heard, from: index + 1, after: whole) {
                    numbers.formUnion(ways(row).map(Self.bare))
                    row = []
                    if word == "point" { words.append(word) }
                    if let value { words.append(String(value)); numbers.insert(String(value)) }
                    else {
                        let digits = heard[(index + 1) ..< end].map { $0 == "oh" ? "0" : Self.small[$0].map(String.init) ?? $0 }
                        words += digits
                        numbers.formUnion(digits.map(Self.bare) + [Self.bare(digits.joined())])
                    }
                    index = end
                    continue
                }
                if word == Self.point { index += 1; continue }
                switch word {
                case "oh" where !row.isEmpty: row.append("0")
                case "half": numbers.formUnion(["30", "5"])
                case "quarter": numbers.formUnion(["15", "45", "25"])
                case "noon", "midnight", "dozen": numbers.insert("12")
                default:
                    numbers.formUnion(ways(row).map(Self.bare))
                    row = []
                }
                numbers.formUnion(Self.digits(in: word))
                words.append(word)
                index += 1
                continue
            }
            numbers.insert(String(value))
            for cut in heard.indices[index ..< end].dropFirst() where heard[cut] != "hundred" && Self.scales[heard[cut]] == nil {
                let rest = heard[cut] == "and" ? cut + 1 : cut
                guard let left = Self.number(in: Array(heard[..<cut]), from: index), left.end == cut, let right = Self.number(in: heard, from: rest), right.end == end else { continue }
                splits.append((String(left.value), String(right.value)))
            }
            // "Ten to twenty thousand" is ten thousand to twenty thousand.
            if end + 1 < heard.count, ["to", "or"].contains(heard[end]), let next = Self.number(in: heard, from: end + 1), let scale = Self.scales[heard[next.end - 1]], value < 1000 {
                numbers.insert(String(value * scale))
            }
            // The end of "4:00".
            words.append(heard[index] == "00" ? "00" : String(value))
            // "1.5 million" isn't 15 million.
            if heard[index ..< end].contains(where: { $0 == "hundred" || Self.scales[$0] != nil }) {
                numbers.formUnion(ways(row).map(Self.bare))
                row = []
            } else { row.append(String(value)) }
            index = end
        }
        numbers.formUnion(ways(row).map(Self.bare))
    }

    /// Between the figures of "3.5".
    private static let point = "decimalpoint"

    /// What comes after a decimal point. With "million" behind it, the whole number: 1 and "five million" are 1,500,000.
    private static func fraction(in heard: [String], from start: Int, after whole: Int) -> (value: Int?, end: Int)? {
        var digits = "", index = start, scale: Int?
        while index < heard.count, digits.count < 7 {
            if let digit = heard[index] == "oh" ? 0 : small[heard[index]], digit < 10 || digits.isEmpty { digits += String(digit) }
            else if digits.isEmpty, let match = heard[index].wholeMatch(of: /([0-9]{1,7})([km]?)/) { digits = String(match.output.1); scale = match.output.2 == "k" ? 1000 : match.output.2 == "m" ? 1_000_000 : nil }
            else { break }
            index += 1
            if scale != nil { break }
        }
        guard !digits.isEmpty else { return nil }
        if scale == nil, index < heard.count, let next = scales[heard[index]] { scale = next; index += 1 }
        return (scale.flatMap { scale in Double("\(whole).\(digits)").flatMap { Int(exactly: ($0 * Double(scale)).rounded()) } }, index)
    }

    /// Reads one number, such as "two hundred and fifty".
    private static func number(in heard: [String], from start: Int) -> (value: Int, end: Int)? {
        enum Last { case nothing, small, tens, scale }
        var total = 0, current: Int?, last = Last.nothing, index = start
        reading: while index < heard.count {
            let word = heard[index]
            if let value = small[word] ?? figure(word) {
                switch (current, last) {
                case (nil, _): current = value
                case (let sum?, .tens) where (1 ... 9).contains(value) && small[word] != nil: current = sum + value
                case (let sum?, .scale) where value < 100: current = sum + value
                default: break reading
                }
                last = small[word] != nil && value >= 20 ? .tens : .small
            } else if word == "hundred", (current ?? 1) < 100, current != nil || total == 0 {
                current = (current ?? 1) * 100
                last = .scale
            } else if let scale = scales[word], word != "k" || current != nil, (current ?? 1) < 1_000_000, total < 1_000_000_000 {
                total += (current ?? 1) * scale
                current = nil
                last = .scale
            } else if word == "and", last == .scale, index + 1 < heard.count, small[heard[index + 1]] != nil, !(heard[index - 1] == "hundred" && heard.dropFirst(index + 2).first == "hundred") {
                index += 1
                continue
            } else { break }
            index += 1
        }
        return index == start ? nil : (total + (current ?? 0), index)
    }

    private static func figure(_ word: String) -> Int? {
        guard let match = word.wholeMatch(of: /([0-9]{1,15})(st|nd|rd|th|k)?/), let value = Int(match.output.1) else { return nil }
        return match.output.2 == "k" && value < 1_000_000 ? value * 1000 : value
    }

    private static let scales = ["k": 1000, "thousand": 1000, "million": 1_000_000, "billion": 1_000_000_000]
    private static let small: [String: Int] = {
        let units = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let places = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth"]
        let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        var all: [String: Int] = [:]
        for (value, word) in units.enumerated() { all[word] = value }
        for (value, word) in places.enumerated() { all[word] = value + 1 }
        for (value, word) in tens.enumerated() {
            all[word] = value * 10 + 20
            all[word.dropLast() + "ieth"] = value * 10 + 20
        }
        return all
    }()
}

/// Your spellings and snippets, applied after cleanup so no AI can undo them.
public enum Spelling {
    public static func apply(_ terms: [Term], to text: String) -> String {
        let useful = terms.filter { !$0.said.isEmpty && $0.said != $0.written }.sorted { $0.said.count > $1.said.count }
        guard !useful.isEmpty else { return text }
        let written = Dictionary(useful.map { ($0.said.lowercased(), $0.written) }, uniquingKeysWith: { first, _ in first })
        // "Ann" becomes "Ann Marie", but an "Ann Marie" that's already there is right as it is.
        let right = useful.filter { $0.written.count > $0.said.count && $0.written.range(of: $0.said, options: .caseInsensitive) != nil }.map(\.written)
        let wanted = (useful.map(\.said) + right).sorted { $0.count > $1.count }
        let pattern = "(?<![\\p{L}\\p{N}])(?:" + wanted.map(NSRegularExpression.escapedPattern).joined(separator: "|") + ")(?![\\p{L}\\p{N}])"
        guard let finder = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        var result = "", end = text.startIndex
        // One pass, so a replacement is never replaced again.
        for match in finder.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            result += text[end ..< range.lowerBound] + (written[text[range].lowercased()] ?? String(text[range]))
            end = range.upperBound
        }
        return result + text[end...]
    }
}
