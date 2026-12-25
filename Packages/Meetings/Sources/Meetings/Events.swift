import PillCore

/// Whose voice a track holds: the microphone, or everything else the Mac plays.
public enum Side: String, Codable, Sendable, CaseIterable {
    case me, them

    public var voice: Line.Voice { self == .me ? .me : .other(number: nil, name: nil) }
}

extension Line {
    var side: Side { voice == .me ? .me : .them }
}

public enum MeetingEvent: Sendable, Hashable {
    /// Words that won't change again. Save these.
    case line(Line)
    /// Words still being worked out. Each one replaces the last for that side; nil means there are none.
    /// When they settle, the `line` has the same id, so it can take their place without anything moving.
    case settling(Side, Line?)
    /// Loudness from 0 to 1, about twenty times a second.
    case level(Side, Float)
    /// Sent once for each whole minute the other side has been quiet.
    case quiet(minutes: Int)
    /// Something is wrong, in words ready to show. Recording carries on. No side means it affects both.
    case trouble(Side?, String)
    /// Live words can't be shown, now or at all. The recording is fine, so the transcript can still be written afterwards.
    case wordsMissing(String)
    /// The last trouble on this side is over.
    case recovered(Side?)
}
