import Accelerate

/// How loud one side was, fifty times a second. Two hours take about a megabyte.
struct Loudness: Sendable {
    static let step = 0.02
    private static let size = Int(step * Double(WaveFile.rate))
    /// About -50 dB. Below this nobody is talking.
    static let quiet: Float = 0.003

    let from: Double
    private(set) var levels: [Float] = []
    private var rest: [Float] = []

    init(from: Double = 0) { self.from = from }

    var end: Double { from + Double(levels.count) * Self.step }

    mutating func add(_ samples: [Int16]) {
        rest += vDSP.multiply(1 / 32_768, vDSP.integerToFloatingPoint(samples, floatingPointType: Float.self))
        var at = 0
        while at + Self.size <= rest.count {
            levels.append(vDSP.rootMeanSquare(rest[at ..< at + Self.size]))
            at += Self.size
        }
        rest.removeFirst(at)
    }

    func frames(_ start: Double, _ end: Double) -> Range<Int> {
        let first = min(levels.count, max(0, Int(((start - from) / Self.step).rounded(.down))))
        return first ..< min(levels.count, max(first, Int(((end - from) / Self.step).rounded(.up))))
    }

    func isLoud(_ start: Double, _ end: Double) -> Bool { levels[frames(start, end)].contains { $0 > Self.quiet } }

    /// The level that tells speech in a stretch from the pauses in it and the room's own noise.
    private func speech(in range: Range<Int>) -> Float {
        let loudest = levels[range].max() ?? 0
        let lately = levels[max(0, range.lowerBound - 1500) ..< range.upperBound].sorted()
        return max(loudest / 8, min(loudest / 2, (lately.isEmpty ? 0 : lately[lately.count / 5]) * 2.5))
    }

    /// Where the sound in a stretch really begins and ends. Speech engines stretch words into the pauses beside them.
    func snap(_ start: Double, _ end: Double) -> (start: Double, end: Double) {
        let range = frames(start, end), speech = speech(in: range)
        guard let first = range.first(where: { levels[$0] > speech }), let last = range.last(where: { levels[$0] > speech }) else { return (start, end) }
        return (max(start, from + Double(first) * Self.step), min(end, from + Double(last + 1) * Self.step))
    }

    /// How one side's sound turns up in the other's track.
    struct Likeness {
        /// From -1 to 1: how closely the two rise and fall together. An echo follows closely; a second voice doesn't.
        var score: Float
        var lag: Int
        /// How loud the echo is next to the original.
        var gain: Float
    }

    /// Compares this side to `other` in the moments `other` was talking, allowing for up to 0.4 s of lag.
    /// Nil when they talked for less than `atLeast` frames.
    func likeness(to other: Loudness, _ start: Double, _ end: Double, atLeast: Int) -> Likeness? {
        let range = frames(start, end)
        return (0 ... 20).compactMap { lag -> Likeness? in
            let talking = range.filter { other.levels.indices.contains($0 - lag) && other.levels[$0 - lag] > Self.quiet }
            guard talking.count >= atLeast else { return nil }
            let a = talking.map { log10(max(levels[$0], 1e-5)) }, b = talking.map { log10(other.levels[$0 - lag]) }
            let da = vDSP.add(-vDSP.mean(a), a), db = vDSP.add(-vDSP.mean(b), b)
            let spread = (vDSP.sumOfSquares(da) * vDSP.sumOfSquares(db)).squareRoot()
            return Likeness(score: spread > 0 ? vDSP.dot(da, db) / spread : 0, lag: lag, gain: pow(10, vDSP.subtract(a, b).sorted()[talking.count / 2]))
        }.max { $0.score < $1.score }
    }

    /// Frames too loud to be an echo of `other`, and frames where `other` was talking.
    func own(besides other: Loudness, _ likeness: Likeness, _ start: Double, _ end: Double) -> (own: Int, theirs: Int) {
        let range = frames(start, end), speech = speech(in: range)
        var own = 0, theirs = 0
        for index in range {
            // The original at that moment, and just before it for the room's reverb.
            let last = min(other.levels.count, max(0, index - likeness.lag + 3)), first = max(0, last - 12)
            let source = other.levels[first ..< last].max() ?? 0
            if levels[index] > max(speech, source * likeness.gain * 3.2) { own += 1 } else if source > Self.quiet { theirs += 1 }
        }
        return (own, theirs)
    }
}
