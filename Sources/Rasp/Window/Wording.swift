import Foundation
import PillCore
import Press

/// Times, people and lengths, in the words a person would use.
enum Say {
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened).replacingOccurrences(of: "\u{202F}", with: "\u{A0}") }
    /// "2:00", for the middle of a sentence.
    static func bareClock(_ date: Date) -> String {
        clock(date).replacing(/\s*[AaPp][Mm]$/, with: "")
    }

    /// "10:30 to 11:15 AM", saying AM or PM once when it's the same.
    static func span(_ start: Date, _ end: Date) -> String {
        let sameHalf = (Calendar.current.component(.hour, from: start) < 12) == (Calendar.current.component(.hour, from: end) < 12)
        return (sameHalf ? bareClock(start) : clock(start)) + " to " + clock(end)
    }

    static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return longDay(date, now: now)
    }

    static func longDay(_ date: Date, now: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.weekday(.wide).day().month(.wide) : .dateTime.weekday(.wide).day().month(.wide).year())
    }

    /// "today", "tomorrow", "on Monday", "on 14 January".
    static func ahead(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case ...0: return "today"
        case 1: return "tomorrow"
        case 2 ... 6: return "on " + date.formatted(.dateTime.weekday(.wide))
        default: return "on " + date.formatted(.dateTime.day().month(.wide))
        }
    }

    static func minutes(_ count: Int) -> String { count == 1 ? "1\u{A0}minute" : "\(count)\u{A0}minutes" }

    /// "31 minutes", "1 hour 4 minutes".
    static func length(_ seconds: TimeInterval) -> String {
        let (h, m) = Readable.hoursMinutes(seconds)
        guard h > 0 else { return minutes(max(m, 1)) }
        let hours = h == 1 ? "1\u{A0}hour" : "\(h)\u{A0}hours"
        return m == 0 ? hours : hours + " " + minutes(m)
    }

    /// "48m", "1h 3m", for the end of a row.
    static func short(_ seconds: TimeInterval) -> String {
        let (h, m) = Readable.hoursMinutes(seconds)
        return h == 0 ? "\(max(m, 1))m" : m == 0 ? "\(h)h" : "\(h)h\u{A0}\(m)m"
    }

    static func deletes(alsoFromHub: Bool) -> String {
        "The notes, the transcript and any recording go too\(alsoFromHub ? ", here and in your own database" : ""). This can’t be undone."
    }

    /// A running clock: 4:07, 1:12:40.
    static func elapsed(_ seconds: TimeInterval) -> String {
        let all = max(0, Int(seconds)), h = all / 3600, m = all / 60 % 60, s = all % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Names, as many as fit in a sentence.
    static func people(_ people: [Person], atMost: Int = 3) -> String {
        let names = people.map { $0.name.replacingOccurrences(of: " ", with: "\u{A0}") }
        guard names.count > atMost else { return names.listed }
        let rest = names.count - atMost + 1
        return names.prefix(atMost - 1).joined(separator: ", ") + " and \(rest)\u{A0}others"
    }

    static func count(_ number: Int, _ one: String, _ many: String) -> String {
        number.formatted() + "\u{A0}" + (number == 1 ? one : many)
    }

    /// Everything Wispr Flow had, leaving out what it didn't.
    static func found(_ found: WindowModel.WisprFound) -> [String] {
        [(found.dictations, "dictation", "dictations"), (found.meetings, "meeting", "meetings"), (found.words, "spelling", "spellings")]
            .filter { $0.0 > 0 }.map { count($0.0, $0.1, $0.2) }
    }

    /// A long name cut at a word, for a headline.
    static func short(_ name: String, atMost count: Int = 84) -> String {
        guard name.count > count else { return name }
        let cut = name.prefix(count), end = cut.lastIndex(of: " ") ?? cut.endIndex
        return cut[..<end].trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:-")) + "…"
    }

    /// The first sentence, and whatever follows it.
    static func split(_ text: String) -> (first: String, rest: String) {
        let text = text.replacingOccurrences(of: "'", with: "’")
        guard let stop = text.range(of: #"[.!?]\s+"#, options: .regularExpression) else { return (text, "") }
        return (text[..<stop.upperBound].trimmingCharacters(in: .whitespaces), String(text[stop.upperBound...]))
    }

    static func name(_ voice: Line.Voice) -> String {
        switch voice {
        case .me: "You"
        case .other(_, let name?): name
        case .other(let number?, nil): "Voice \(number)"
        case .other(nil, nil): "Them"
        }
    }
}

extension String {
    /// Ready to wrap: numbers hold on to their units, and the last line is never one short word on its own.
    var settled: String { count > 24 ? unitsKept.settledEnd : unitsKept }

    /// `settled`, for the tail of something longer. A short last word takes the one before it, and more until they make a line.
    var settledEnd: String {
        var text = self, isJoined = false
        while let gap = text.lastIndex(of: " "), text.distance(from: gap, to: text.endIndex) < (isJoined ? 10 : 14) {
            text.replaceSubrange(gap ... gap, with: "\u{A0}")
            isJoined = true
        }
        return text
    }

    /// "today" and "yesterday" sit inside a sentence; the names of days keep their capitals.
    var midSentence: String { self == "Today" || self == "Yesterday" ? lowercased() : self }

    /// The same words with ordinary spaces, for comparing and copying.
    var spaced: String { replacingOccurrences(of: "\u{A0}", with: " ") }
}

extension [String] {
    /// "one, two and three".
    var listed: String { count < 2 ? first ?? "" : dropLast().joined(separator: ", ") + " and " + last! }
}

extension WindowModel.Live {
    /// Seconds recorded so far, leaving out pauses.
    func elapsed(at now: Date) -> TimeInterval {
        max(0, (isPaused ? pausedAt ?? now : now).timeIntervalSince(started) - pausedFor)
    }
}

extension Meeting {
    var length: TimeInterval? { end.map { $0.timeIntervalSince(start) } }

    /// The first thing the notes say that isn't a heading, for one line in a list.
    var gist: String? {
        for raw in (written ?? "").split(separator: "\n", maxSplits: 24, omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("---") else { continue }
            let plain = NoteMarks.strip(line).text.replacingOccurrences(of: #"^([-*•]|\d+\.)\s+(\[[ xX]\]\s*)?"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
            if !plain.isEmpty { return plain.settled }
        }
        return nil
    }
}
