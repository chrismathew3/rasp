import Foundation

/// Everything the app remembers. Plain values, so every part of the app can pass them around safely.

public enum Origin: String, Codable, Sendable, CaseIterable { case here, wispr, granola }

public struct AppRef: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// One thing you said into an app.
public struct Dictation: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    /// What the speech engine heard.
    public var heard: String
    /// What was pasted.
    public var text: String
    public var app: AppRef?
    public var seconds: Double
    public var language: String?
    public var origin: Origin
    /// The id in the app it was imported from, so importing twice never makes two.
    public var originID: String?

    public init(id: UUID = UUID(), date: Date = .now, heard: String, text: String, app: AppRef? = nil, seconds: Double = 0,
                language: String? = nil, origin: Origin = .here, originID: String? = nil) {
        self.id = id; self.date = date; self.heard = heard; self.text = text; self.app = app; self.seconds = seconds
        self.language = language; self.origin = origin; self.originID = originID
    }

    public var words: Int { text.split(whereSeparator: \.isWhitespace).count }
}

public struct Person: Codable, Hashable, Sendable {
    public var name: String
    public var email: String?
    public init(name: String, email: String? = nil) { self.name = name; self.email = email }
}

public struct Meeting: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var start: Date
    /// Nil while it's still being recorded.
    public var end: Date?
    public var people: [Person]
    /// What you typed during the meeting, as Markdown. Never rewritten by AI.
    public var jotted: String
    /// The finished notes, as Markdown. Nil until they're written.
    public var notes: String?
    /// The name of the AI that wrote `notes`, as it was called then.
    public var writer: String?
    public var templateID: String?
    public var eventID: String?
    public var app: AppRef?
    public var origin: Origin
    public var originID: String?

    public init(id: UUID = UUID(), title: String, start: Date = .now, end: Date? = nil, people: [Person] = [], jotted: String = "",
                notes: String? = nil, writer: String? = nil, templateID: String? = nil, eventID: String? = nil, app: AppRef? = nil,
                origin: Origin = .here, originID: String? = nil) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.people = people; self.jotted = jotted
        self.notes = notes; self.writer = writer; self.templateID = templateID; self.eventID = eventID; self.app = app
        self.origin = origin; self.originID = originID
    }

    /// What to call it wherever it's shown. `title` stays as it is, empty or not.
    public var name: String { Self.name(title) }
    public static func name(_ title: String) -> String { title.allSatisfy(\.isWhitespace) ? "Untitled meeting" : title }

    /// The notes, or what was typed when there are none. Nil for a recording with nothing in it.
    public var written: String? { [notes, jotted].compactMap(\.self).first { !$0.allSatisfy(\.isWhitespace) } }
}

/// One stretch of speech by one voice in a meeting.
public struct Line: Identifiable, Codable, Hashable, Sendable {
    public enum Voice: Codable, Hashable, Sendable {
        case me
        /// Someone on the other end. `number` tells voices apart; `name` is set once we know who it is.
        case other(number: Int?, name: String?)
    }

    public var id: UUID
    public var meetingID: UUID
    public var voice: Voice
    /// Seconds from the start of the meeting.
    public var start: Double
    public var end: Double
    public var text: String

    public init(id: UUID = UUID(), meetingID: UUID, voice: Voice, start: Double, end: Double, text: String) {
        self.id = id; self.meetingID = meetingID; self.voice = voice; self.start = start; self.end = end; self.text = text
    }
}

/// A word to spell your way, or a short phrase that expands into a longer one.
public struct Term: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case word, snippet }
    public var id: UUID
    public var kind: Kind
    /// What you say.
    public var said: String
    /// What gets written. The same as `said` for a word that only needs recognising.
    public var written: String
    public var origin: Origin
    public var originID: String?

    public init(id: UUID = UUID(), kind: Kind = .word, said: String, written: String, origin: Origin = .here, originID: String? = nil) {
        self.id = id; self.kind = kind; self.said = said; self.written = written; self.origin = origin; self.originID = originID
    }
}

/// Something on the calendar.
public struct Upcoming: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var people: [Person]
    public var join: URL?
    public var calendar: String
    public var account: String

    public init(id: String, title: String, start: Date, end: Date, people: [Person] = [], join: URL? = nil, calendar: String, account: String) {
        self.id = id; self.title = title; self.start = start; self.end = end; self.people = people; self.join = join
        self.calendar = calendar; self.account = account
    }
}

/// An account whose calendars this Mac can see.
public struct CalendarAccount: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case google, other }
    public var name: String
    public var kind: Kind
    public var calendars: [String]
    public var id: String { name }

    public init(name: String, kind: Kind, calendars: [String]) { self.name = name; self.kind = kind; self.calendars = calendars }
}

/// How finished notes are laid out.
public struct Template: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// Plain instructions, in words anyone can edit.
    public var guidance: String
    public init(id: String, name: String, guidance: String) { self.id = id; self.name = name; self.guidance = guidance }
}

/// One result from searching everything.
public struct Hit: Identifiable, Hashable, Sendable {
    public enum Place: Hashable, Sendable { case dictation(UUID), meeting(UUID), line(meeting: UUID, line: UUID) }
    public var place: Place
    public var title: String
    /// The matching words with a little around them. Matches are wrapped in ⟦ and ⟧.
    public var excerpt: String
    public var date: Date
    public var id: Place { place }
    public init(place: Place, title: String, excerpt: String, date: Date) {
        self.place = place; self.title = title; self.excerpt = excerpt; self.date = date
    }
}
