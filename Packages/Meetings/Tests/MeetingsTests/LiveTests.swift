import AVFoundation
import Foundation
import PillCore
import Speech
import Synchronization
import Testing
@testable import Meetings

/// Overlapping turns, a long pause, a real repeat and two short agreements.
let planning: [Conversation.Turn] = [
    .init(side: .them, at: 0.5, text: "Good morning. I wanted to walk through the launch plan for the spring release, and then talk about hiring."),
    .init(side: .me, at: 7.2, text: "Sounds good. Let me share the numbers from last week before we start."),
    .init(side: .them, at: 12.0, text: "We are about two weeks behind on testing. The payment screen still fails when the network drops, so I would like to move the date to the ninth of April."),
    .init(side: .me, at: 20.8, text: "The ninth of April works for me. I will tell the design team this afternoon."),
    .init(side: .them, at: 25.2, text: "Perfect. Do you agree that we need another engineer?"),
    .init(side: .me, at: 28.7, text: "Yes, we need another engineer."),
    .init(side: .them, at: 45.0, text: "Then I will write the job description tonight and send it around."),
    .init(side: .me, at: 47.3, text: "Please copy the finance people as well."),
    .init(side: .them, at: 50.5, text: "Of course. Anything else?"),
    .init(side: .me, at: 53.0, text: "Nothing from my side. Thank you."),
]

/// Apple's speech engine as an after-the-meeting `Transcriber`, so the tests need nothing else installed.
struct FileSpeech: Transcriber {
    var info: EngineInfo { EngineInfo(id: "test", name: "Test speech", detail: "On this Mac", isLocal: true) }
    func readiness() async -> Readiness { .ready }

    /// Every word with its time, from sound already in memory.
    static func words(_ samples: [Int16]) async throws -> [Word] {
        let url = FileManager.default.temporaryDirectory.appending(path: "MeetingsTests-\(UUID()).wav"), file = try WaveFile(url)
        defer { try? FileManager.default.removeItem(at: url) }
        file.append(samples)
        try file.close()
        let transcriber = SpeechTranscriber(locale: Locale(identifier: "en-US"), transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let words = transcriber.results.reduce(into: [Word]()) { words, result in
            for run in result.text.runs {
                let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty, let time = run.audioTimeRange { words.append(Word(text, time.start.seconds, time.end.seconds)) }
            }
        }
        try await Turns.speech.take { try await analyzer.prepareToAnalyze(in: nil) }
        _ = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url))
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await words
    }

    func transcribe(_ recording: URL, hints: [String]) async throws -> String {
        let transcriber = SpeechTranscriber(locale: Locale(identifier: "en-US"), preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        try await Turns.speech.take { try await analyzer.prepareToAnalyze(in: nil) }
        _ = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: recording))
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await text
    }
}

/// Fails on the stretches it's told to, by the order they're asked for.
final class Flaky: Transcriber {
    let fails: @Sendable (Int) -> Bool
    let asked = Mutex(0)
    let ready: Readiness
    init(ready: Readiness = .ready, fails: @escaping @Sendable (Int) -> Bool) { self.fails = fails; self.ready = ready }
    var info: EngineInfo { EngineInfo(id: "flaky", name: "Flaky", detail: "", isLocal: true) }
    func readiness() async -> Readiness { ready }
    func transcribe(_ recording: URL, hints: [String]) async throws -> String {
        let turn = asked.withLock { $0 += 1; return $0 - 1 }
        if fails(turn) { throw Plain("No connection.") }
        return "Rewritten."
    }
}

/// Written after the echo rules were settled, so it wasn't what they were fitted to.
let unseen: [Conversation.Turn] = [
    .init(side: .them, at: 0.6, text: "Hi there, thanks for making the time today."),
    .init(side: .me, at: 3.6, text: "Of course, happy to help."),
    .init(side: .them, at: 5.6, text: "We looked at three different suppliers, and honestly the cheapest one had the best samples, which surprised everybody in the room."),
    .init(side: .me, at: 9.5, text: "Which one was that?"),
    .init(side: .them, at: 13.6, text: "The small family company near the coast. They can start in June."),
    .init(side: .me, at: 17.0, text: "June would be perfect. Can they handle bigger orders later on?"),
    .init(side: .them, at: 20.6, text: "They think so, but they want a deposit up front."),
    .init(side: .me, at: 22.8, text: "How big is the deposit?"),
    .init(side: .them, at: 24.6, text: "Half of the first order."),
    .init(side: .me, at: 26.3, text: "Half of the first order. That sounds steep, maybe we can ask for a third."),
    .init(side: .them, at: 31.2, text: "I will ask them tomorrow morning and let you know what they say."),
    .init(side: .me, at: 33.6, text: "Yes please."),
    .init(side: .me, at: 36.0, text: "And could you also send me the photos from the visit?"),
    .init(side: .them, at: 39.2, text: "Sure, I will send them right after this call."),
    .init(side: .me, at: 42.0, text: "Great, bye for now."),
    .init(side: .them, at: 43.0, text: "Bye."),
]

/// Interruptions, both people saying the same thing at once, and one-word repeats.
let messy: [Conversation.Turn] = [
    .init(side: .me, at: 0.5, text: "Hello, can you hear me?"),
    .init(side: .them, at: 2.3, text: "Hello. Yes, I can hear you clearly."),
    .init(side: .them, at: 5.5, text: "So the warehouse called yesterday, and they told me that the second shipment is stuck at the border until Monday."),
    .init(side: .me, at: 8.6, text: "Really?"),
    .init(side: .me, at: 12.6, text: "Monday? That is too late for the store opening."),
    .init(side: .them, at: 16.0, text: "I know. We could rent a van and drive it down ourselves."),
    .init(side: .me, at: 17.5, text: "How much would that cost?"),
    .init(side: .them, at: 20.5, text: "Around four hundred dollars."),
    .init(side: .me, at: 23.0, text: "Around four hundred dollars. Okay, let's do it."),
    .init(side: .them, at: 27.0, text: "Great."),
    .init(side: .me, at: 28.0, text: "Great."),
    .init(side: .them, at: 30.0, text: "Thank you, talk soon."),
    .init(side: .me, at: 30.2, text: "Thank you, talk soon."),
]

@Suite struct LiveTests {
    @Test(.listens) func `both sides come through cleanly on headphones, and nobody is dropped for agreeing`() async throws {
        for (turns, voices) in [(planning, [Side.me: "Daniel", .them: "Samantha"]), (messy, [.me: "Karen", .them: "Rishi"]), (unseen, [.me: "Moira", .them: "Tessa"])] {
            let conversation = Conversation(turns: turns, voices: voices)
            let lines = await transcribe(try await conversation.tracks())
            #expect(wordErrors(lines.text(.me), against: conversation.text(.me)) < 0.12, "\(lines.script)")
            #expect(wordErrors(lines.text(.them), against: conversation.text(.them)) < 0.12, "\(lines.script)")
        }
    }

    /// Apple's engine used to lose a whole side of some calls when both sides started at once, which they always do.
    @Test(.listens) func `neither side goes missing, call after call`() async throws {
        let tracks = try await Conversation(turns: Array(planning.prefix(4))).tracks()
        await LiveTranscript.warmUp()
        for call in 1 ... 12 {
            let lines = await transcribe(tracks)
            for side in Side.allCases { #expect(lines.contains { $0.side == side }, "call \(call): nothing from \(side.rawValue)") }
        }
    }

    @Test(.listens, arguments: [(0.3, 0.06), (0.04, 0.12)] as [(Float, Double)])
    func `on speakers, no line of theirs lands on my side, and real repeats stay`(echo: Float, delay: Double) async throws {
        let conversation = Conversation(turns: planning, echo: echo, delay: delay)
        let lines = await transcribe(try await conversation.tracks())
        #expect(wordErrors(lines.text(.me), against: conversation.text(.me)) < 0.08, "\(lines.script)")
        #expect(wordErrors(lines.text(.them), against: conversation.text(.them)) < 0.08, "\(lines.script)")
        #expect(lines.contains { $0.side == .me && $0.text.contains("April works for me") })
        #expect(lines.contains { $0.side == .me && $0.text.contains("we need another engineer") })
    }

    @Test(.listens) func `on speakers, voices and words it wasn't fitted to come out right too`() async throws {
        for (turns, voices, delay) in [(messy, [Side.me: "Karen", .them: "Rishi"], 0.2), (unseen, [.me: "Moira", .them: "Tessa"], 0.18)] {
            let conversation = Conversation(turns: turns, voices: voices, echo: 0.1, delay: delay, noise: 0.002)
            let lines = await transcribe(try await conversation.tracks())
            #expect(wordErrors(lines.text(.me), against: conversation.text(.me)) < 0.1, "\(lines.script)")
            #expect(wordErrors(lines.text(.them), against: conversation.text(.them)) < 0.12, "\(lines.script)")
        }
    }

    @Test(.listens) func `from the hardware's sound to a finished transcript`() async throws {
        let scratch = try Scratch(), conversation = Conversation(turns: Array(planning.prefix(4)), echo: 0.1, delay: 0.15)
        let tracks = try await conversation.tracks(), rig = try await Rig(scratch.url, live: true)
        await rig.play(tracks)
        let (recording, events) = try await rig.stop()
        let live = events.compactMap { if case .line(let line) = $0 { line } else { nil } }.sorted { $0.start < $1.start }
        #expect(live.allSatisfy { $0.meetingID == rig.id })
        #expect(events.alarms.isEmpty)
        let refined = try await Refiner(FileSpeech()).refine(recording, live: live)
        #expect(refined.failed == 0)
        for lines in [live, refined.lines] {
            for side in Side.allCases { #expect(wordErrors(lines.text(side), against: conversation.text(side)) < 0.12, "\(lines.script)") }
        }
        // The same sound, in the same place.
        for (side, url) in [(Side.me, recording.me), (.them, recording.them)] {
            let saved = try samples(url)
            #expect(zip(saved, tracks[side]!).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
            #expect(abs(saved.count - tracks[side]!.count) <= 8000)
        }
    }

    @Test(.listens) func `words show up while people talk`() async throws {
        let conversation = Conversation(turns: Array(planning.prefix(2)))
        let tracks = try await conversation.tracks(), spoken = try await FileSpeech.words(tracks[.them]!)
        let live = LiveTranscript(meetingID: UUID()), clock = ContinuousClock()
        // As the app does when a call looks likely.
        await LiveTranscript.warmUp()
        let start = clock.now
        let watcher = Task {
            var settled = 0, shown: [Double] = [], settleLags: [Double] = [], coming: [Side: UUID] = [:]
            for await event in live.events {
                let now = Double((clock.now - start) / .milliseconds(1)) / 1000 + 0.1
                func show(_ count: Int) { while shown.count < count { shown.append(now) } }
                switch event {
                case .settling(let side, let line):
                    coming[side] = line?.id
                    if side == .them, let line { show(settled + line.text.split(separator: " ").count) }
                case .line(let line):
                    // It takes the place of the words that were settling, so nothing on screen has to move.
                    if let id = coming[line.side] { #expect(id == line.id, "\(line.text)") }
                    coming[line.side] = nil
                    guard line.side == .them else { break }
                    settled += line.text.split(separator: " ").count
                    show(settled)
                    settleLags.append(now - line.end)
                default: break
                }
            }
            return (shown, settleLags)
        }
        for step in 0 ..< tracks[.me]!.count / 800 {
            try await clock.sleep(until: start + .milliseconds(50 * (step + 1)))
            for side in Side.allCases { live.hear(Array(tracks[side]![step * 800 ..< (step + 1) * 800]), from: side) }
        }
        await live.finish()
        let (shown, settleLags) = await watcher.value
        let lags = zip(shown, spoken).map { $0 - 0.1 - $1.end }.sorted()
        try #require(lags.count > 15)
        print("Words shown after \(lags[lags.count / 2]) s (middle), \(lags.last!) s (worst); lines settled after \(settleLags.sorted())")
        #expect(lags[lags.count / 2] < 2)
    }

    @Test func `without a speech model the recording carries on and says why`() async throws {
        let live = LiveTranscript(meetingID: UUID(), language: Locale(identifier: "tlh"))
        live.hear([Int16](repeating: 0, count: 1600), from: .me)
        try await Task.sleep(for: .milliseconds(500))
        await live.finish()
        let events = await live.events.reduce(into: [MeetingEvent]()) { $0.append($1) }
        #expect(events.contains { if case .wordsMissing(let words) = $0 { words.contains("isn't affected") } else { false } })
    }
}

@Suite struct RefinerTests {
    let scratch = try! Scratch()

    private func record(_ conversation: Conversation) async throws -> Recording {
        let tracks = try await conversation.tracks(), id = UUID(), recordings = Recordings(folder: scratch.url), files = try recordings.begin(id)
        files.me.append(tracks[.me]!)
        files.them.append(tracks[.them]!)
        try files.me.close()
        try files.them.close()
        return try #require(recordings.end(id))
    }
    private func line(_ side: Side, _ start: Double, _ end: Double, _ text: String) -> Line {
        Line(meetingID: UUID(), voice: side.voice, start: start, end: end, text: text)
    }
    /// Roughly when each turn was said, standing in for the live transcript.
    private let live = planning.map { Line(meetingID: UUID(), voice: $0.side.voice, start: $0.at, end: $0.at + Double($0.text.count) / 16, text: $0.text) }

    @Test(.listens, arguments: [0, 0.1] as [Float])
    func `writes the whole meeting again, in order and on the right sides`(echo: Float) async throws {
        let conversation = Conversation(turns: planning, echo: echo)
        let result = try await Refiner(FileSpeech()).refine(record(conversation), live: [])
        #expect(result.failed == 0 && result.problem == nil)
        #expect(wordErrors(result.lines.text(.me), against: conversation.text(.me)) < 0.12, "\(result.lines.script)")
        #expect(wordErrors(result.lines.text(.them), against: conversation.text(.them)) < 0.12, "\(result.lines.script)")
        #expect(result.lines.map(\.start) == result.lines.map(\.start).sorted())
        try expectEveryTurn(in: result.lines)
    }

    /// Everybody's words are there, on their own side, close to when they were said. An answer that starts over the end of
    /// the other side is timed from the length of the text, so how much of the echo was heard moves it a little.
    private func expectEveryTurn(in lines: [Line]) throws {
        for turn in planning {
            func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
            let said = words(turn.text), near = Set(lines.filter { $0.side == turn.side && $0.end > turn.at - 1 && $0.start < turn.at + Double(turn.text.count) / 10 + 1 }.flatMap { words($0.text) })
            #expect(said.count(where: near.contains) * 10 >= said.count * 7, "\(turn.text)\n\(lines.script)")
            #expect(lines.contains { $0.side == turn.side && abs($0.start - turn.at) < 1 }, "\(turn.text)\n\(lines.script)")
        }
    }

    /// Hears the end of the other side's sentence in the microphone as well, as the engine does now and then.
    private struct KeenEar: Transcriber {
        var info: EngineInfo { FileSpeech().info }
        func readiness() async -> Readiness { .ready }
        func transcribe(_ recording: URL, hints: [String]) async throws -> String {
            try await FileSpeech().transcribe(recording, hints: hints).replacing("job description tonight. Please", with: "job description tonight and send it around. Please")
        }
    }
    @Test(.listens) func `an echo heard in full takes none of my words with it`() async throws {
        let result = try await Refiner(KeenEar()).refine(record(Conversation(turns: planning, echo: 0.1)), live: [])
        try expectEveryTurn(in: result.lines)
        let mine = try #require(result.lines.first { $0.text.contains("finance") })
        #expect(mine.side == .me && mine.text == "Please copy the finance people as well.", "\(result.lines.script)")
        print("Answer over an echo timed at \(mine.start), said at 47.3")
    }

    @Test(.speaks) func `a stretch that fails keeps its live words`() async throws {
        let result = try await Refiner(Flaky { $0 % 3 == 0 }).refine(record(Conversation(turns: planning)), live: live)
        #expect(result.failed > 0 && result.failed < result.stretches)
        #expect(result.problem == "No connection.")
        #expect(result.lines.contains { $0.text == "Rewritten." })
        // Every turn is still there, one way or the other.
        for turn in planning {
            #expect(result.lines.contains { $0.side == turn.side && $0.start < turn.at + 1.5 && $0.end > turn.at + 0.5 }, "\(turn.text)")
        }
    }

    @Test(.speaks) func `an engine that's down is given up on, and nothing is lost`() async throws {
        let recording = try await record(Conversation(turns: planning)), down = Flaky { _ in true }
        let result = try await Refiner(down).refine(recording, live: live)
        #expect(result.lines == live)
        #expect(down.asked.withLock(\.self) < result.stretches)
        let notReady = try await Refiner(Flaky(ready: .needs("Add your API key")) { _ in false }).refine(recording, live: live)
        #expect(notReady.lines == live)
    }

    @Test(.listens) func `an unreadable recording keeps the live transcript`() async throws {
        let missing = scratch.url.appending(path: "nothing.wav")
        let recording = Recording(meetingID: UUID(), started: .now, seconds: 1, me: missing, them: missing, wasCutOff: false)
        #expect(try await Refiner(FileSpeech()).refine(recording, live: live).lines == live)
    }

    @Test func `a live line across two stretches keeps only the half that failed`() {
        let whole = line(.them, 0, 10, "one two three four five six seven eight nine ten")
        let kept = Refiner.kept([whole], [.init(side: .them, start: 0, end: 4.8, text: "One to five."), .init(side: .them, start: 5.2, end: 10)])
        #expect(kept.map(\.text) == ["six seven eight nine ten"])
        #expect(kept.first.map { $0.start > 4 } == true)
    }

    @Test func `long speech is split where it's quietest`() {
        var loudness = Loudness()
        loudness.add((0 ..< 60 * 16_000).map { $0 / 16_000 == 20 ? 200 : 3000 })
        let stretches = Refiner.split(loudness, side: .me) { _, _ in false }
        #expect(stretches.allSatisfy { $0.end - $0.start <= 25.1 })
        #expect(stretches.contains { abs($0.end - 20.5) < 0.6 })
        #expect(stretches.last?.end == 60)
    }
}
