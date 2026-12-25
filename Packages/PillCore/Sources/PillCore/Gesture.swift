import Foundation

/// The fn key, read the way Wispr Flow reads it.
///
/// Hold to talk, release to paste. Two taps within half a second lock hands-free, one tap finishes it,
/// and a rapid third tap throws it away. fn+Space also locks. A single stray tap does nothing.
/// The microphone starts on the first press so no opening word is lost; anything that turns out
/// not to be dictation is discarded without a trace.
public struct Gesture: Sendable {
    /// A press shorter than this is a tap.
    public static let tapMax: TimeInterval = 0.30
    /// The second tap has to land this soon after the first. Also how long a rapid extra tap cancels for.
    public static let doubleTap: TimeInterval = 0.50
    /// fn followed this quickly by another key is a shortcut (fn+Delete, fn+arrow), not speech.
    public static let chordWindow: TimeInterval = 0.30
    /// The pill opens this long after fn goes down, so fn shortcuts don't make it flicker.
    public static let revealDelay: TimeInterval = 0.12

    public enum Effect: Equatable, Sendable {
        /// Start capturing quietly.
        case begin
        /// It's a real press: open the pill.
        case reveal
        /// Hands-free from here.
        case lock
        /// Stop and paste.
        case finish
        /// It wasn't dictation. Drop the audio, say nothing.
        case discard
        /// The person cancelled. Offer Undo.
        case cancel
    }

    enum Phase: Equatable, Sendable {
        case idle
        case held(since: TimeInterval, revealed: Bool)
        case tapped(downAt: TimeInterval)
        case locked(since: TimeInterval)
        /// Finished or cancelled with the key still down. Wait for it to come up.
        case spent
    }

    private(set) var phase: Phase = .idle

    public init() {}

    public var isRecording: Bool {
        switch phase {
        case .held, .tapped, .locked: true
        case .idle, .spent: false
        }
    }

    public var isHolding: Bool {
        if case .held = phase { true } else { false }
    }

    /// When `tick` next needs calling.
    public var deadline: TimeInterval? {
        switch phase {
        case let .held(since, revealed): revealed ? nil : since + Self.revealDelay
        case let .tapped(downAt): downAt + Self.doubleTap
        case .idle, .locked, .spent: nil
        }
    }

    public mutating func fnDown(at now: TimeInterval) -> Effect? {
        switch phase {
        case .idle:
            phase = .held(since: now, revealed: false)
            return .begin
        case let .tapped(downAt):
            guard now - downAt <= Self.doubleTap else {
                // The timer is late. Treat this as the first tap of a new gesture; audio is still running.
                phase = .held(since: now, revealed: false)
                return nil
            }
            phase = .locked(since: now)
            return .lock
        case let .locked(since):
            phase = .spent
            return now - since < Self.doubleTap ? .cancel : .finish
        case .held, .spent:
            return nil
        }
    }

    public mutating func fnUp(at now: TimeInterval) -> Effect? {
        switch phase {
        case let .held(since, _):
            if now - since < Self.tapMax {
                phase = .tapped(downAt: since)
                return nil
            }
            phase = .idle
            return .finish
        case .spent:
            phase = .idle
            return nil
        case .idle, .tapped, .locked:
            return nil
        }
    }

    /// Space while fn is down. Returns nil when Space should be typed as usual.
    public mutating func space(at now: TimeInterval) -> Effect? {
        guard case .held = phase else { return nil }
        phase = .locked(since: now)
        return .lock
    }

    public mutating func otherKey(at now: TimeInterval) -> Effect? {
        switch phase {
        case let .held(since, _) where now - since < Self.chordWindow:
            phase = .spent
            return .discard
        case .tapped:
            phase = .idle
            return .discard
        default:
            return nil
        }
    }

    public mutating func escape() -> Effect? {
        switch phase {
        case .held: phase = .spent
        case .tapped, .locked: phase = .idle
        case .idle, .spent: return nil
        }
        return .cancel
    }

    public mutating func tick(at now: TimeInterval) -> Effect? {
        guard let deadline, now >= deadline else { return nil }
        switch phase {
        case let .held(since, _):
            phase = .held(since: since, revealed: true)
            return .reveal
        case .tapped:
            phase = .idle
            return .discard
        default:
            return nil
        }
    }

    // MARK: From the pill's own buttons

    public mutating func clickStart(at now: TimeInterval) -> Effect? {
        guard phase == .idle else { return nil }
        phase = .locked(since: now)
        return .begin
    }

    /// Recording ended for a reason the key knows nothing about: a click on ■ or ✕, the time limit, a dead mic.
    public mutating func ended() {
        if case .held = phase { phase = .spent } else { phase = .idle }
    }
}
