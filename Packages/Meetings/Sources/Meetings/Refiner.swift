import AVFoundation
import PillCore

/// Writes a cleaner transcript after the meeting, from the two recordings and any speech engine.
/// Wherever the engine fails, the live words stay, so the result never has less in it than before.
public struct Refiner: Sendable {
    public struct Result: Sendable {
        /// The whole transcript, in order.
        public var lines: [Line]
        public var stretches: Int
        /// How many stretches the engine couldn't do, so their live words were kept.
        public var failed: Int
        /// Why, in words ready to show.
        public var problem: String?
    }

    /// After this many failures in a row the engine is taken to be down, not just struggling with a stretch.
    private static let giveUpAfter = 5

    private let transcriber: any Transcriber
    private let hints: [String]
    private let atOnce: Int

    /// `atOnce` is how many stretches to send to the engine together.
    public init(_ transcriber: any Transcriber, hints: [String] = [], atOnce: Int = 3) {
        self.transcriber = transcriber; self.hints = hints; self.atOnce = atOnce
    }

    /// `live` is the transcript made during the meeting. Throws only when cancelled.
    public func refine(_ recording: Recording, live: [Line], progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Result {
        let urls = [Side.me: recording.me, .them: recording.them]
        let me: Loudness, them: Loudness
        do {
            (me, them) = try (Self.loudness(of: recording.me), Self.loudness(of: recording.them))
        } catch {
            return Result(lines: live, stretches: 0, failed: 0, problem: "The recording couldn't be read, so the live transcript was kept.")
        }
        // Echo is left out before it costs anything to transcribe.
        var stretches = Self.split(me, side: .me) { Echo.isAll($0, $1, me: me, them: them) } + Self.split(them, side: .them) { _, _ in false }
        var problem: String?
        if case .ready = await transcriber.readiness() {
            problem = try await transcribe(&stretches, from: urls, live, progress)
        } else {
            problem = "\(transcriber.info.name) isn't ready, so the live transcript was kept."
        }

        var lines = Self.kept(live, stretches)
        for stretch in stretches { lines += Self.sentences(stretch, recording.meetingID) }
        lines = Self.withoutEcho(lines, live: live, me: me, them: them).sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        return Result(lines: lines, stretches: stretches.count, failed: stretches.count { $0.text == nil }, problem: problem)
    }

    // MARK: -

    /// One run of speech between silences.
    struct Stretch {
        var side: Side
        var start: Double
        var end: Double
        /// Nil until it's transcribed. Still nil at the end means the engine failed.
        var text: String?

        func distance(to time: Double) -> Double { max(0, start - time, time - end) }
    }

    /// Fills in the text of each stretch. Returns the last failure, if there was one.
    private func transcribe(_ stretches: inout [Stretch], from urls: [Side: URL], _ live: [Line], _ progress: @Sendable (Double) -> Void) async throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Meetings-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }

        let waiting = stretches.indices.filter { stretches[$0].text == nil }
        var next = waiting.makeIterator(), done = 0, failuresInARow = 0, problem: String?
        try await withThrowingTaskGroup(of: (Int, Swift.Result<String, any Error>).self) { group in
            func add() {
                guard failuresInARow < Self.giveUpAfter, let index = next.next() else { return }
                let stretch = stretches[index], url = urls[stretch.side]!
                group.addTask {
                    do {
                        let piece = folder.appending(path: "\(index).wav")
                        defer { try? FileManager.default.removeItem(at: piece) }
                        try Self.cut(url, from: stretch.start - 0.2, to: stretch.end + 0.2, into: piece)
                        return (index, .success(try await transcriber.transcribe(piece, hints: hints)))
                    } catch { return (index, .failure(error)) }
                }
            }
            for _ in 0 ..< max(1, atOnce) { add() }
            while let (index, outcome) = try await group.next() {
                try Task.checkCancellation()
                switch outcome {
                case .success(let text):
                    // An engine that heard nothing where there were live words has missed them.
                    let missed = !text.contains(where: \.isLetter) && live.contains {
                        $0.side == stretches[index].side && $0.start < stretches[index].end && $0.end > stretches[index].start
                    }
                    if !missed { stretches[index].text = text }
                    failuresInARow = 0
                case .failure(let error):
                    problem = error.localizedDescription
                    failuresInARow += 1
                }
                done += 1
                progress(Double(done) / Double(waiting.count))
                add()
            }
        }
        return problem
    }

    /// The live lines, or the parts of them, that no stretch has replaced.
    static func kept(_ live: [Line], _ stretches: [Stretch]) -> [Line] {
        live.compactMap { line in
            let words = Word.spread(line.text, from: line.start, to: line.end)
            let near = stretches.filter { $0.side == line.side && $0.start - 1 < line.end && $0.end + 1 > line.start }
            let left = words.filter { word in
                let middle = (word.start + word.end) / 2
                guard let nearest = near.min(by: { $0.distance(to: middle) < $1.distance(to: middle) }) else { return true }
                return nearest.text == nil || nearest.distance(to: middle) > 1
            }
            guard let first = left.first, let last = left.last else { return nil }
            if left.count == words.count { return line }
            return Line(meetingID: line.meetingID, voice: line.voice, start: first.start, end: last.end, text: left.map(\.text).joined(separator: " "))
        }
    }

    /// One line a sentence, so each stays close to the moment it was said.
    private static func sentences(_ stretch: Stretch, _ meetingID: UUID) -> [Line] {
        var lines: [Line] = [], sentence: [Word] = []
        let words = Word.spread(stretch.text ?? "", from: stretch.start, to: stretch.end)
        for (index, word) in words.enumerated() {
            sentence.append(word)
            let ends = word.text.last.map { ".?!".contains($0) } ?? false
            if index == words.count - 1 || (ends && sentence.count >= 3) {
                lines.append(Line(meetingID: meetingID, voice: stretch.side.voice, start: sentence[0].start, end: word.end, text: sentence.map(\.text).joined(separator: " ")))
                sentence = []
            }
        }
        return lines
    }

    /// Takes the other side's words out of lines where both were talking. Live lines have already been through this.
    private static func withoutEcho(_ lines: [Line], live: [Line], me: Loudness, them: Loudness) -> [Line] {
        let checked = Set(live.map(\.id))
        var theirs = lines.filter { $0.side == .them }.sorted { $0.start < $1.start }.flatMap { Word.spread($0.text, from: $0.start, to: $0.end) }
        return lines.sorted { $0.start < $1.start }.compactMap { line in
            guard line.side == .me, !checked.contains(line.id) else { return line }
            let words = Word.spread(line.text, from: line.start, to: line.end)
            let mine = Echo.remove(from: words, theirs: &theirs, me: me, them: them, blur: 1)
            guard mine.count < words.count else { return line }
            guard mine.contains(where: { !$0.key.isEmpty }) else { return nil }
            return Line(meetingID: line.meetingID, voice: .me, start: mine[0].start, end: mine.last!.end, text: mine.map(\.text).joined(separator: " "))
        }
    }

    /// Speech, split at silences into stretches an engine can take in one go. Stretches of nothing but echo come back already done, and empty.
    static func split(_ loudness: Loudness, side: Side, isEcho: (Double, Double) -> Bool) -> [Stretch] {
        let levels = loudness.levels, second = Int(1 / Loudness.step)
        guard !levels.isEmpty else { return [] }
        func time(_ frame: Int) -> Double { loudness.from + Double(frame) * Loudness.step }
        // Three times the room's own noise, kept within reason.
        let floor = levels.sorted()[levels.count / 5], threshold = min(0.01, max(0.001, floor * 3))

        // As finely as it goes first, because an echo can run straight into an answer.
        var pieces: [ClosedRange<Int>] = []
        for index in levels.indices where levels[index] > threshold {
            if let last = pieces.last, index - last.upperBound <= second / 5 { pieces[pieces.count - 1] = last.lowerBound ... index } else { pieces.append(index ... index) }
        }
        // A click is over in a tenth of a second.
        pieces.removeAll { $0.count <= second / 10 }

        var runs: [(frames: ClosedRange<Int>, isEcho: Bool)] = []
        for piece in pieces {
            let isEcho = isEcho(time(piece.lowerBound), time(piece.upperBound + 1))
            // Once a stretch is long, any small pause is a good place to stop.
            if let last = runs.last, last.isEcho == isEcho, last.frames.count < 12 * second, piece.lowerBound - last.frames.upperBound <= second * 6 / 10 {
                runs[runs.count - 1].frames = last.frames.lowerBound ... piece.upperBound
            } else { runs.append((piece, isEcho)) }
        }
        func halve(_ run: ClosedRange<Int>) -> [ClosedRange<Int>] {
            guard run.count > 25 * second else { return [run] }
            let quarter = run.count / 4, middle = run.lowerBound + quarter ..< run.upperBound - quarter
            let cut = middle.min { levels[$0] < levels[$1] }!
            return halve(run.lowerBound ... cut) + halve(cut + 1 ... run.upperBound)
        }
        return runs.flatMap { run in
            halve(run.frames).map { Stretch(side: side, start: time($0.lowerBound), end: time($0.upperBound + 1), text: run.isEcho ? "" : nil) }
        }
    }

    // MARK: - Files

    private static func open(_ url: URL) throws -> AVAudioFile {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        guard file.processingFormat.sampleRate == Double(WaveFile.rate), file.processingFormat.channelCount == 1 else { throw Plain("This isn't a meeting recording.") }
        return file
    }

    private static func read(_ file: AVAudioFile, _ count: Int) throws -> [Int16] {
        let left = min(count, Int(file.length - file.framePosition))
        guard left > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(left)) else { return [] }
        try file.read(into: buffer, frameCount: AVAudioFrameCount(left))
        return Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
    }

    private static func loudness(of url: URL) throws -> Loudness {
        let file = try open(url)
        var loudness = Loudness()
        while case let samples = try read(file, 60 * WaveFile.rate), !samples.isEmpty { loudness.add(samples) }
        return loudness
    }

    private static func cut(_ url: URL, from start: Double, to end: Double, into piece: URL) throws {
        let file = try open(url)
        file.framePosition = max(0, AVAudioFramePosition(start * Double(WaveFile.rate)))
        let out = try WaveFile(piece)
        out.append(try read(file, Int(end * Double(WaveFile.rate)) - Int(file.framePosition)))
        try out.close()
    }
}
