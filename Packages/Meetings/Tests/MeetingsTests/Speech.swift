import AVFoundation
import Foundation
import PillCore
import Speech
import Testing
@testable import Meetings

/// A made-up conversation, spoken into files by the Mac's own voices. Nothing is ever played.
struct Conversation {
    struct Turn { var side: Side; var at: Double; var text: String }
    var turns: [Turn]
    var voices: [Side: String] = [.me: "Daniel", .them: "Samantha"]
    /// How loudly the microphone hears the other side, and how late. Zero is headphones.
    var echo: Float = 0
    var delay = 0.12
    /// Background noise in the microphone.
    var noise: Float = 0.001

    func text(_ side: Side) -> String { turns.filter { $0.side == side }.map(\.text).joined(separator: " ") }

    func tracks() async throws -> [Side: [Int16]] {
        let spoken = try await withThrowingTaskGroup { group in
            for (index, turn) in turns.enumerated() { group.addTask { (index, try await Voices.shared.say(turn.text, voices[turn.side]!)) } }
            return try await group.reduce(into: [Int: [Float]]()) { $0[$1.0] = $1.1 }
        }
        let length = turns.indices.map { Int(turns[$0].at * 16_000) + spoken[$0]!.count }.max()! + 16_000
        var sound: [Side: [Float]] = [.me: Array(repeating: 0, count: length), .them: Array(repeating: 0, count: length)]
        for (index, turn) in turns.enumerated() {
            for (offset, sample) in spoken[index]!.enumerated() { sound[turn.side]![Int(turn.at * 16_000) + offset] += sample }
        }
        if echo > 0 {
            // The direct sound, one bounce off a wall, and the dullness of a small speaker.
            let late = Int(delay * 16_000), bounce = late + 480
            var dull: Float = 0
            for index in late ..< length {
                let heard = sound[.them]![index - late] + (index >= bounce ? 0.4 * sound[.them]![index - bounce] : 0)
                dull += 0.6 * (heard - dull)
                sound[.me]![index] += echo * dull
            }
        }
        var random = SplitMix(seed: 7)
        for index in 0 ..< length { sound[.me]![index] += noise * Float.random(in: -1 ... 1, using: &random) }
        return sound.mapValues { $0.map { Int16(max(-1, min(1, $0)) * 32_767) } }
    }
}

/// Speaks each sentence once, however many tests use it.
actor Voices {
    static let shared = Voices()
    private var spoken: [String: Task<[Float], any Error>] = [:]

    func say(_ text: String, _ voice: String) async throws -> [Float] {
        if spoken[voice + text] == nil { spoken[voice + text] = Task.detached { try await Self.speak(text, voice) } }
        return try await spoken[voice + text]!.value
    }

    private static func speak(_ text: String, _ voice: String) async throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appending(path: "MeetingsTests-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-o", url.path, "--data-format=LEI16@16000", "-v", voice, text]
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { process.terminationHandler = nil; done.resume(throwing: error) }
        }
        let file = try AVAudioFile(forReading: url), buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
}

struct SplitMix: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Runs both tracks through a live transcript as fast as it will go.
func transcribe(_ tracks: [Side: [Int16]], meetingID: UUID = UUID()) async -> [Line] {
    let live = LiveTranscript(meetingID: meetingID)
    let length = tracks.values.map(\.count).max()!
    for start in stride(from: 0, to: length, by: 1600) {
        for side in Side.allCases { live.hear(Array(tracks[side]![start ..< min(length, start + 1600)]), from: side) }
    }
    async let lines = live.events.reduce(into: [Line]()) { switch $1 { case .line(let line): $0.append(line); case .trouble(_, let words), .wordsMissing(let words): print("trouble:", words); default: break } }
    await live.finish()
    return await lines.sorted { $0.start < $1.start }
}

extension [Line] {
    func text(_ side: Side) -> String { filter { $0.side == side }.map(\.text).joined(separator: " ") }
    var script: String { map { String(format: "%5.1f–%5.1f %@: %@", $0.start, $0.end, $0.side.rawValue, $0.text) }.joined(separator: "\n") }
}

/// The share of words that are wrong, missing or extra. Numbers count as right however they're written.
func wordErrors(_ heard: String, against truth: String) -> Double {
    let numbers = ["2": "two", "3": "three", "4": "four", "9th": "ninth", "10": "ten", "20": "twenty", "1st": "first", "2nd": "second", "okay": "ok"]
    func words(_ text: String) -> [String] {
        text.lowercased().replacing("$400", with: "four hundred dollars").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map { numbers[String($0)] ?? String($0) }
    }
    let a = words(heard), b = words(truth)
    var row = Array(0 ... b.count)
    for (i, word) in a.enumerated() {
        var corner = row[0]
        row[0] = i + 1
        for (j, other) in b.enumerated() {
            let next = Swift.min(row[j] + 1, row[j + 1] + 1, corner + (word == other ? 0 : 1))
            corner = row[j + 1]
            row[j + 1] = next
        }
    }
    return Double(row[b.count]) / Double(max(1, b.count))
}

/// What these tests need that a new Mac may not have yet. Without it they're skipped, because nothing is wrong with Rasp.
extension Trait where Self == ConditionTrait {
    static var speaks: Self { .enabled("this Mac doesn’t have the voices") { Voices.areHere } }
    static var listens: Self {
        .enabled("this Mac doesn’t have the voices, or Apple’s English speech model") {
            guard Voices.areHere, SpeechTranscriber.isAvailable else { return false }
            return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-US" }
        }
    }
}

extension Voices {
    static let areHere: Bool = {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", "?"]
        process.standardOutput = output
        guard (try? process.run()) != nil else { return false }
        let list = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n")
        return ["Daniel", "Samantha", "Karen", "Rishi", "Moira", "Tessa"].allSatisfy { name in list.contains { $0.hasPrefix(name + " ") } }
    }()
}
