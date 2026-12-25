import AppKit

/// Two quiet notes, made here so there's nothing to license: up when it starts listening, down when it stops.
enum Cue {
    case start, stop

    private static let up = made(from: 587.33, to: 880), down = made(from: 880, to: 587.33)
    var sound: NSSound? { self == .start ? Self.up : Self.down }

    private static func made(from first: Double, to second: Double) -> NSSound? {
        let sound = NSSound(data: wave(from: first, to: second))
        sound?.volume = 0.3
        return sound
    }

    /// Two soft strikes, the second 70 ms after the first, each fading like a felt mallet on a bar. 16-bit mono WAV.
    static func wave(from first: Double, to second: Double) -> Data {
        let rate = 44_100.0, count = Int(rate * 0.34)
        var samples = Data(capacity: count * 2)
        for index in 0 ..< count {
            let time = Double(index) / rate
            func strike(_ pitch: Double, at start: Double, _ level: Double) -> Double {
                let since = time - start
                guard since > 0 else { return 0 }
                // The rise is slow enough not to click, and the overtone dies first.
                return level * min(1, since / 0.004) * (sin(2 * .pi * pitch * since) * exp(-since * 22) + 0.18 * sin(2 * .pi * pitch * 4 * since) * exp(-since * 70))
            }
            let end = min(1, Double(count - index) / (rate * 0.02))
            let value = Int16((strike(first, at: 0, 0.42) + strike(second, at: 0.07, 0.5)) * end * 32_000)
            withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
        }
        var file = Data()
        func put(_ text: String) { file.append(contentsOf: text.utf8) }
        func put<T: FixedWidthInteger>(_ number: T) { withUnsafeBytes(of: number.littleEndian) { file.append(contentsOf: $0) } }
        put("RIFF"); put(UInt32(36 + samples.count)); put("WAVEfmt "); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16)); put("data"); put(UInt32(samples.count))
        return file + samples
    }
}
