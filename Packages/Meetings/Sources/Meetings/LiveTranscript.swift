import AVFoundation
import PillCore
import Speech
import Synchronization

/// Turns both sides into lines while people talk, using the Mac's own speech recognition.
/// It only wants 16 kHz sound, so a recording works as well as a microphone.
public final class LiveTranscript: Sendable {
    /// Lines and settling words. They arrive as they settle, so sort by `start` to show them in order. Ends after `finish`.
    public let events: AsyncStream<MeetingEvent>
    private let send: AsyncStream<MeetingEvent>.Continuation
    private let meetingID: UUID
    private let merge: Mutex<Merge>
    private let inputs = Mutex<[Side: Input]>([:])
    private let work = Mutex<Task<Void, Never>?>(nil)

    /// Where one side's sound goes right now, and how much of the meeting it has had.
    private struct Input {
        var sound: AsyncStream<AnalyzerInput>.Continuation
        var heard: Double
    }

    /// `hints` are names and words worth listening for. `start` is where in the meeting the first sound belongs.
    public init(meetingID: UUID, language: Locale = Locale(identifier: "en-US"), hints: [String] = [], from start: Double = 0) {
        self.meetingID = meetingID
        (events, send) = AsyncStream.makeStream()
        merge = Mutex(Merge(from: start))
        var sounds: [Side: AsyncStream<AnalyzerInput>] = [:]
        for side in Side.allCases { sounds[side] = open(side, at: start) }
        let first = sounds
        work.withLock {
            $0 = Task { [self] in
                await withDiscardingTaskGroup { group in
                    for side in Side.allCases { group.addTask { await self.listen(to: side, first[side]!, language, hints, from: start) } }
                }
            }
        }
    }

    /// Adds the next stretch of one side's sound, straight after the last. Returns at once.
    public func hear(_ samples: [Int16], from side: Side) {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.int16ChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        let input = AnalyzerInput(buffer: buffer)
        inputs.withLock {
            $0[side]!.heard += Double(samples.count) / Self.format.sampleRate
            $0[side]!.sound.yield(input)
        }
        report { $0.heard(samples, from: side) }
    }

    /// Settles every word heard so far, then ends `events`. Gives up after thirty seconds if the engine is stuck.
    public func finish() async {
        inputs.withLock { for input in $0.values { input.sound.finish() } }
        let work = work.withLock(\.self)
        await atMost(.seconds(30)) { await work?.value }
        report { $0.finish() }
        send.finish()
    }

    /// Whether the Mac can do this now. The speech model is a one-time download from Apple.
    public static func readiness(language: Locale = Locale(identifier: "en-US")) async -> Readiness {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else {
            return .unavailable("Your Mac can't transcribe this language live.")
        }
        // `AssetInventory.status` says "supported" even for a model that's here, until this app reserves it.
        let isHere = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
        return isHere ? .ready : .needs("Download Apple's speech model")
    }

    public static func download(language: Locale = Locale(identifier: "en-US")) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { throw Plain("Your Mac can't transcribe this language live.") }
        try await AssetInventory.assetInstallationRequest(supporting: [transcriber(locale)])?.downloadAndInstall()
    }

    /// Loads the speech model, which takes seconds, so the first words of a call don't have to wait for it. Worth doing as soon as a
    /// call looks likely. macOS lets go of it again when it goes unused.
    public static func warmUp(language: Locale = Locale(identifier: "en-US")) async {
        guard case .ready = await readiness(language: language), let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else { return }
        // Only sound makes it load everything, so it gets half a second of silence.
        let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 2))!
        silence.frameLength = silence.frameCapacity
        let analyzer = SpeechAnalyzer(modules: [transcriber(locale)], options: options)
        let (sound, feed) = AsyncStream<AnalyzerInput>.makeStream()
        feed.yield(AnalyzerInput(buffer: silence))
        feed.finish()
        try? await Turns.speech.take { try await analyzer.prepareToAnalyze(in: format) }
        _ = try? await analyzer.analyzeSequence(sound)
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
    }

    // MARK: -

    /// People are watching the words arrive, and there may well be another call soon.
    private static let options = SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .lingering)
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(WaveFile.rate), channels: 1, interleaved: true)!

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
    }

    private func open(_ side: Side, at start: Double) -> AsyncStream<AnalyzerInput> {
        let (stream, sound) = AsyncStream<AnalyzerInput>.makeStream()
        inputs.withLock { $0[side] = Input(sound: sound, heard: start) }
        return stream
    }

    private func listen(to side: Side, _ first: AsyncStream<AnalyzerInput>, _ language: Locale, _ hints: [String], from start: Double) async {
        var stream = first, start = start, warned = false
        while true {
            do {
                guard case .ready = await Self.readiness(language: language), let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) else {
                    throw Plain("Live words aren't available, because the speech model isn't on this Mac.")
                }
                return try await analyze(side, stream, locale, hints, from: start)
            } catch {
                report { $0.lost(side) }
                if !warned || error is Plain {
                    send.yield(.wordsMissing("\(error is Plain ? error.localizedDescription : "Live words stopped for a moment.") The recording isn't affected."))
                }
                // Without a model there's nothing to wait for, so let go of the sound instead of piling it up.
                if error is Plain { return inputs.withLock { $0[side]!.sound.finish() } }
                warned = true
                try? await Task.sleep(for: .seconds(1))
                start = inputs.withLock { $0[side]!.heard }
                stream = open(side, at: start)
            }
        }
    }

    private func analyze(_ side: Side, _ sound: AsyncStream<AnalyzerInput>, _ locale: Locale, _ hints: [String], from start: Double) async throws {
        let transcriber = Self.transcriber(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: Self.options)
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try await analyzer.setContext(context)
        }
        let reader = Task {
            for try await result in transcriber.results {
                if result.isFinal {
                    let words = result.text.runs.compactMap { run -> Word? in
                        let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines), time = run.audioTimeRange ?? result.range
                        return text.isEmpty ? nil : Word(text, start + time.start.seconds, start + time.end.seconds)
                    }
                    report { $0.settled(side, words, through: start + result.range.end.seconds) }
                } else {
                    report { $0.settling(side, String(result.text.characters), through: start + result.range.end.seconds) }
                }
            }
        }
        do {
            try await Turns.speech.take { try await analyzer.prepareToAnalyze(in: Self.format) }
            _ = try await analyzer.analyzeSequence(sound)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await reader.value
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    private func report(_ change: (inout Merge) -> [Merge.Change]) {
        // Sent inside the lock, so two sides reporting at once can't swap order.
        merge.withLock { merge in
            for change in change(&merge) {
                switch change {
                case .line(let side, let words, let id): send.yield(.line(line(side, words, id)))
                case .settling(let side, let words, let id): send.yield(.settling(side, words.isEmpty ? nil : line(side, words, id)))
                }
            }
        }
    }

    private func line(_ side: Side, _ words: [Word], _ id: UUID) -> Line {
        Line(id: id, meetingID: meetingID, voice: side.voice, start: words[0].start, end: words.last!.end, text: words.map(\.text).joined(separator: " "))
    }
}

/// Puts the two sides together. "Me" words wait until the other side is known for the same moment, so an echo never gets through.
struct Merge {
    enum Change: Equatable { case line(Side, [Word], UUID), settling(Side, [Word], UUID) }

    /// The longest "me" words wait for a long sentence, or music, on the other side to settle.
    private static let longestWait = Duration.seconds(12)

    private struct Voice {
        var loudness: Loudness
        var settling: [Word] = []
        var settlingThrough: Double
        var shown = ""
        /// What the line after this one will be called, already while its words are settling.
        var next = UUID()
        init(from start: Double) { loudness = Loudness(from: start); settlingThrough = start }
    }
    private var voices: [Side: Voice]
    private var theirs: [Word] = []
    private var theirsThrough: Double
    private var waiting: [(words: [Word], since: ContinuousClock.Instant)] = []

    init(from start: Double) {
        voices = [.me: Voice(from: start), .them: Voice(from: start)]
        theirsThrough = start
    }

    mutating func heard(_ samples: [Int16], from side: Side) -> [Change] {
        voices[side]!.loudness.add(samples)
        return waiting.isEmpty ? [] : release()
    }

    mutating func settling(_ side: Side, _ text: String, through end: Double) -> [Change] {
        let words = text.split(whereSeparator: \.isWhitespace), old = voices[side]!
        // Unsettled words have no times, so each is placed when it first turned up.
        let new = max(0, words.count - old.settling.count), step = max(0, end - old.settlingThrough) / Double(max(1, new))
        voices[side]!.settling = words.enumerated().map { index, word in
            if index < old.settling.count { return Word(String(word), old.settling[index].start, old.settling[index].end) }
            let start = old.settlingThrough + step * Double(index - old.settling.count)
            return Word(String(word), start, start + step)
        }
        voices[side]!.settlingThrough = end
        return show(side)
    }

    mutating func settled(_ side: Side, _ words: [Word], through end: Double) -> [Change] {
        voices[side]!.settling = []
        voices[side]!.settlingThrough = end
        var words = words, changes: [Change] = []
        if !words.isEmpty {
            words[0].start = voices[side]!.loudness.snap(words[0].start, words[0].end).start
            words[words.count - 1].end = voices[side]!.loudness.snap(words.last!.start, words.last!.end).end
        }
        // A cough can settle as a full stop.
        let isSpeech = words.contains { !$0.key.isEmpty }
        switch side {
        case .me: if isSpeech { waiting.append((words, .now)) }
        case .them:
            theirs = theirs.filter { $0.end > end - 60 } + words
            theirsThrough = max(theirsThrough, end)
            if isSpeech { changes.append(line(.them, words)) }
        }
        return changes + release() + show(.me) + show(.them)
    }

    /// The engine failed on this side. Keep what it had.
    mutating func lost(_ side: Side) -> [Change] {
        settled(side, voices[side]!.settling, through: voices[side]!.settlingThrough)
    }

    mutating func finish() -> [Change] {
        lost(.them) + lost(.me) + release(everything: true) + show(.me)
    }

    private mutating func release(everything: Bool = false) -> [Change] {
        var changes: [Change] = []
        let me = voices[.me]!.loudness, them = voices[.them]!.loudness
        while let (words, since) = waiting.first, let start = words.first?.start, let end = words.last?.end {
            // Anything the other side said up to now has settled, or they said nothing.
            let known = them.end >= end + 0.3 && !them.isLoud(max(theirsThrough + 0.2, start - 0.5), end + 0.2)
            guard known || everything || since.duration(to: .now) > Self.longestWait else { break }
            waiting.removeFirst()
            // Their unsettled words have no exact times, so they only count when there was no waiting for them.
            if !known { theirs += voices[.them]!.settling }
            let mine = Echo.remove(from: words, theirs: &theirs, me: me, them: them)
            if mine.contains(where: { !$0.key.isEmpty }) { changes.append(line(.me, mine)) }
        }
        return changes.isEmpty ? [] : changes + show(.me)
    }

    private mutating func line(_ side: Side, _ words: [Word]) -> Change {
        defer { voices[side]!.next = UUID(); voices[side]!.shown = "" }
        return .line(side, words, voices[side]!.next)
    }

    private mutating func show(_ side: Side) -> [Change] {
        var words = voices[side]!.settling
        if side == .me {
            var known = theirs + voices[.them]!.settling
            words = Echo.remove(from: waiting.flatMap(\.words) + words, theirs: &known, me: voices[.me]!.loudness, them: voices[.them]!.loudness, blur: 1)
        }
        let text = words.map(\.text).joined(separator: " ")
        guard text != voices[side]!.shown else { return [] }
        voices[side]!.shown = text
        return [.settling(side, words, voices[side]!.next)]
    }
}
