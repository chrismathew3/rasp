import AVFoundation

/// Puts one side's sound on the meeting's clock, whatever device it came from.
/// Every device runs slightly fast or slow, so sound is placed by when it was heard, not by how much came before it.
final class Track {
    /// How far a track may slip before it's nudged back.
    private static let slack = WaveFile.rate / 25
    /// Given more than 4096 samples at once, the converter holds some back and they come out late.
    private static let part: AVAudioFrameCount = 2048

    let file: WaveFile
    private var converter: AVAudioConverter?

    init(_ file: WaveFile) { self.file = file }

    /// Adds a chunk whose first sample belongs `seconds` into the meeting. Returns everything added, including any silence before it.
    func add(_ chunk: Chunk, at seconds: Double) -> [Int16] {
        var samples = resample(chunk)
        let slip = Int((seconds * Double(WaveFile.rate)).rounded()) - file.frames
        if slip > Self.slack {
            samples.insert(contentsOf: repeatElement(0, count: slip), at: 0)
        } else if slip < -Self.slack {
            samples.removeFirst(min(samples.count, -slip))
        }
        file.append(samples)
        return samples
    }

    /// Adds silence until the track is `seconds` long, for when a device sends nothing.
    func fill(to seconds: Double) -> [Int16] {
        let missing = Int(seconds * Double(WaveFile.rate)) - file.frames
        guard missing > 0 else { return [] }
        let silence = [Int16](repeating: 0, count: missing)
        file.append(silence)
        return silence
    }

    private func resample(_ chunk: Chunk) -> [Int16] {
        let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(WaveFile.rate), channels: 1, interleaved: true)!
        if converter?.inputFormat.sampleRate != chunk.rate {
            converter = AVAudioFormat(standardFormatWithSampleRate: chunk.rate, channels: 1).flatMap { AVAudioConverter(from: $0, to: to) }
        }
        guard let converter, let heard = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: Self.part),
              let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(Self.part) * to.sampleRate / chunk.rate) + 64) else { return [] }
        var samples: [Int16] = []
        for start in stride(from: 0, to: chunk.samples.count, by: Int(Self.part)) {
            let part = chunk.samples[start ..< min(chunk.samples.count, start + Int(Self.part))]
            heard.frameLength = AVAudioFrameCount(part.count)
            part.withUnsafeBufferPointer { heard.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
            // The converter calls this before `convert` returns, on this thread.
            nonisolated(unsafe) var next: AVAudioPCMBuffer? = heard
            converter.convert(to: out, error: nil) { _, status in
                defer { next = nil }
                status.pointee = next == nil ? .noDataNow : .haveData
                return next
            }
            samples += UnsafeBufferPointer(start: out.int16ChannelData![0], count: Int(out.frameLength))
        }
        return samples
    }
}
