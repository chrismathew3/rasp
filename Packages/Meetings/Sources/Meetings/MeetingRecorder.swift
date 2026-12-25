import Foundation
import PillCore

/// Records the microphone and everything else the Mac plays as two separate tracks on one clock.
///
/// Losing a meeting is the one thing it must never do. Sound goes to disk as it arrives, each side is watched
/// for going dead and rebuilt on its own, and neither side can hold up the other.
public actor MeetingRecorder {
    public typealias Event = MeetingEvent

    /// Seconds of nothing at all before a side counts as dead.
    static let patience = 6.0
    private static let retryAfterFailure = 2.0
    private static let retryWhileDead = 30.0
    /// About -50 dB. Below this nobody is talking.
    private static let quietLevel: Float = 0.003

    enum Moment: Sendable { case sound(Chunk), tick(Double) }

    /// One side's device and how it's doing.
    private struct Channel {
        var track: Track
        var capture: (any Capture)?
        var source: String?
        var opening: Task<Void, Never>?
        var attempt = 0
        var tryAgainAt = 0.0
        var rebuildAt = 0.0
        var lastAlive: Double
        var inTrouble = false
    }

    private final class Session {
        let meetingID: UUID
        let microphoneUID: String?
        let events: AsyncStream<Event>.Continuation
        let moments: AsyncStream<Moment>.Continuation
        let live: LiveTranscript?
        var channels: [Side: Channel]
        /// The Mac's clock when the meeting began, moved on by every pause.
        var origin: Double
        var pausedAt: Double?
        var lastTalk: Double
        var quietMinutes = 0
        /// The side the disk had no room for.
        var diskFailed = false
        var isStopping = false
        var pump: Task<Void, Never>?
        var ticker: Task<Void, Never>?
        var liveWords: Task<Void, Never>?
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording a meeting")

        init(meetingID: UUID, microphoneUID: String?, events: AsyncStream<Event>.Continuation, moments: AsyncStream<Moment>.Continuation,
             live: LiveTranscript?, channels: [Side: Channel], origin: Double, now: Double) {
            self.meetingID = meetingID; self.microphoneUID = microphoneUID; self.events = events; self.moments = moments
            self.live = live; self.channels = channels; self.origin = origin; lastTalk = now
        }
    }

    public nonisolated let recordings: Recordings
    private let ears: any Ears
    private let makeLive: @Sendable (UUID, Double) -> LiveTranscript?
    private var session: Session?
    // Files and speech run here, off the shared thread pool.
    private let queue = DispatchSerialQueue(label: "meetings.recorder", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// `hints` are names and words worth listening for.
    public init(recordings: Recordings = Recordings(), language: Locale = Locale(identifier: "en-US"), hints: [String] = []) {
        self.init(recordings: recordings, ears: MacEars()) { LiveTranscript(meetingID: $0, language: language, hints: hints, from: $1) }
    }

    init(recordings: Recordings, ears: any Ears, makeLive: @escaping @Sendable (UUID, Double) -> LiveTranscript?) {
        self.recordings = recordings; self.ears = ears; self.makeLive = makeLive
    }

    public var isRecording: Bool { session != nil }
    public var isPaused: Bool { session?.pausedAt != nil }
    /// Seconds of sound the disk has no room for yet. Stopping now would lose them; pausing keeps trying to save them.
    public var unsavedSeconds: Double {
        guard let session else { return 0 }
        saveWaiting(in: session)
        return session.channels.values.map(\.track.file.behind).max() ?? 0
    }

    /// Starts recording. Starting a meeting that already has a recording carries it on from where it ended.
    /// Leave `microphoneUID` out to follow the Mac's own choice of microphone.
    public func start(meetingID: UUID, microphoneUID: String? = nil) async throws -> AsyncStream<Event> {
        await ears.askForMicrophone()
        guard session == nil else { throw Plain("A meeting is already being recorded.") }
        let files = try recordings.begin(meetingID)
        let now = ears.now(), already = Double(max(files.me.frames, files.them.frames)) / Double(WaveFile.rate)
        let (stream, events) = AsyncStream<Event>.makeStream()
        let (moments, sender) = AsyncStream<Moment>.makeStream()
        let live = makeLive(meetingID, already)
        let session = Session(meetingID: meetingID, microphoneUID: microphoneUID, events: events, moments: sender, live: live,
                              channels: [.me: Channel(track: Track(files.me), lastAlive: now), .them: Channel(track: Track(files.them), lastAlive: now)],
                              origin: now - already, now: now)
        self.session = session
        for side in Side.allCases { open(side, in: session) }
        session.pump = Task { for await moment in moments { take(moment) } }
        // Stamped off this actor, in line with the sound, so a busy moment never makes sound look late.
        session.ticker = Task.detached { [ears] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                sender.yield(.tick(ears.now()))
            }
        }
        if let live { session.liveWords = Task { for await event in live.events { events.yield(event) } } }
        return stream
    }

    /// Stops listening until `resume`. The gap isn't part of the recording or its times.
    public func pause() async {
        guard let session, session.pausedAt == nil, !session.isStopping else { return }
        session.pausedAt = ears.now()
        await closeCaptures(of: session)
    }

    public func resume() {
        guard let session, let pausedAt = session.pausedAt, !session.isStopping else { return }
        let now = ears.now()
        session.origin += now - pausedAt
        session.pausedAt = nil
        session.lastTalk = now
        for side in Side.allCases {
            session.channels[side]!.lastAlive = now
            open(side, in: session)
        }
    }

    /// Stops and returns the recording, which is safe on disk by then. The event stream ends a moment later, once the last words have settled.
    @discardableResult
    public func stop() async -> Recording? {
        guard let session, !session.isStopping else { return nil }
        session.isStopping = true
        session.ticker?.cancel()
        let length = (session.pausedAt ?? ears.now()) - session.origin
        await closeCaptures(of: session)
        session.moments.finish()
        await session.pump?.value
        for side in Side.allCases {
            write(side, in: session) { $0.fill(to: length) }
            try? session.channels[side]!.track.file.close()
        }
        let recording = recordings.end(session.meetingID)
        ProcessInfo.processInfo.endActivity(session.awake)
        self.session = nil
        Task { [live = session.live, words = session.liveWords, events = session.events] in
            await live?.finish()
            await words?.value
            events.finish()
        }
        return recording
    }

    // MARK: - Sound in

    func take(_ moment: Moment) {
        guard let session else { return }
        switch moment {
        case .sound(let chunk): hear(chunk, in: session)
        case .tick(let now) where session.pausedAt == nil && !session.isStopping: check(session, at: now)
        case .tick: saveWaiting(in: session)
        }
    }

    private func hear(_ chunk: Chunk, in session: Session) {
        let side = chunk.side
        // Sound still in line when the person paused belongs before the pause.
        if let pausedAt = session.pausedAt, chunk.time >= pausedAt { return }
        if !chunk.isDigitalSilence {
            session.channels[side]!.lastAlive = chunk.end
            if session.channels[side]!.inTrouble {
                session.channels[side]!.inTrouble = false
                session.events.yield(.recovered(side))
            }
        }
        write(side, in: session) { $0.add(chunk, at: chunk.time - session.origin) }

        let loudness = (chunk.samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, chunk.samples.count))).squareRoot()
        // A quiet room at the bottom, a close voice near the top.
        session.events.yield(.level(side, max(0, min(1, (20 * log10(max(loudness, 1e-6)) + 52) / 36))))
        if side == .them, loudness > Self.quietLevel { session.lastTalk = chunk.end; session.quietMinutes = 0 }
    }

    private func write(_ side: Side, in session: Session, _ add: (Track) -> [Int16]) {
        let track = session.channels[side]!.track
        // On its own line: inside `live?.hear(…)` the saving would be skipped whenever there's no live transcript.
        let added = add(track)
        session.live?.hear(added, from: side)
        let files = session.channels.values.map(\.track.file)
        // Room for one side means room for the other, which may not have tried again yet.
        if session.diskFailed, !track.file.isBehind { for file in files where file.isBehind { file.append([]) } }
        let isBehind = files.contains(where: \.isBehind)
        if isBehind, !session.diskFailed {
            session.diskFailed = true
            session.events.yield(.trouble(nil, "The recording can't be saved. Your Mac may be out of space. Free some space up. Until then, what's said is held in memory."))
        } else if !isBehind, session.diskFailed {
            session.diskFailed = false
            session.events.yield(.recovered(nil))
        }
    }

    /// Tries again to write whatever the disk had no room for.
    private func saveWaiting(in session: Session) {
        for side in Side.allCases where session.channels[side]!.track.file.isBehind { write(side, in: session) { $0.file.append([]); return [] } }
    }

    // MARK: - Watching over it

    private func check(_ session: Session, at now: Double) {
        for side in Side.allCases {
            var channel: Channel { session.channels[side]! }
            let source = ears.source(of: side, microphoneUID: session.microphoneUID)
            if channel.capture == nil || source != channel.source, now >= channel.tryAgainAt { open(side, in: session) }
            // The other side is only expected to make a sound while some app is playing one.
            if side == .them, now - channel.lastAlive > 1, !channel.inTrouble, !ears.othersArePlaying() { session.channels[side]!.lastAlive = now }
            if now - channel.lastAlive >= Self.patience, !channel.inTrouble || now >= channel.rebuildAt {
                report(side, Self.deadWords(side), in: session)
                session.channels[side]!.attempt += 1
                session.channels[side]!.rebuildAt = now + Self.retryWhileDead
                open(side, in: session)
            }
            // A device that sends nothing mustn't leave its track behind. A second is longer than sound ever takes to arrive.
            write(side, in: session) { $0.fill(to: now - session.origin - 1) }
        }
        let quiet = Int((now - session.lastTalk) / 60)
        if quiet > session.quietMinutes { session.quietMinutes = quiet; session.events.yield(.quiet(minutes: quiet)) }
    }

    private func report(_ side: Side, _ words: String, in session: Session) {
        guard !session.channels[side]!.inTrouble else { return }
        session.channels[side]!.inTrouble = true
        session.events.yield(.trouble(side, words))
    }

    private static func deadWords(_ side: Side) -> String {
        switch side {
        case .me: "Your microphone is sending no sound at all, so your side isn't being recorded. Trying to reconnect it. If this stays, check that it isn't muted and that this app is allowed under System Settings > Privacy & Security > Microphone."
        case .them: "Your Mac is playing sound but none of it is reaching the recording. Trying to reconnect. If people are talking and this stays, check that this app is allowed under System Settings > Privacy & Security > Screen & System Audio Recording."
        }
    }

    /// Starts a side, or replaces what it's recording from. The old capture runs until the new one has started, so nothing is missed.
    private func open(_ side: Side, in session: Session) {
        guard session.channels[side]!.opening == nil else { return }
        let source = ears.source(of: side, microphoneUID: session.microphoneUID)
        let attempt = session.channels[side]!.attempt, moments = session.moments, uid = session.microphoneUID
        session.channels[side]!.opening = Task {
            do {
                let new = try await ears.open(side, microphoneUID: uid, attempt: attempt) { moments.yield(.sound($0)) }
                await opened(side, new, source, in: session)
            } catch {
                session.channels[side]!.tryAgainAt = ears.now() + Self.retryAfterFailure
                session.channels[side]!.attempt += 1
                report(side, error.localizedDescription, in: session)
            }
            session.channels[side]!.opening = nil
        }
    }

    private func opened(_ side: Side, _ new: any Capture, _ source: String?, in session: Session) async {
        guard session.pausedAt == nil, !session.isStopping else { return await new.stop() }
        let old = session.channels[side]!.capture
        if source != session.channels[side]!.source { session.channels[side]!.lastAlive = max(session.channels[side]!.lastAlive, ears.now()) }
        session.channels[side]!.capture = new
        session.channels[side]!.source = source
        // Not waited for: a device that was just unplugged can take its time.
        if let old { Task { await old.stop() } }
    }

    private func closeCaptures(of session: Session) async {
        let running = Side.allCases.compactMap { session.channels[$0]!.capture }
        for side in Side.allCases { session.channels[side]!.capture = nil }
        await atMost(.seconds(2)) {
            await withDiscardingTaskGroup { group in
                for capture in running { group.addTask { await capture.stop() } }
            }
        }
    }

    /// Waits for devices being opened, so tests can look at the result.
    func openings() async {
        for side in Side.allCases { await session?.channels[side]?.opening?.value }
    }
}
