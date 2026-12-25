import PillCore
import Press
import SwiftUI

/// What somebody is saying, while they're still saying it.
///
/// The speech engine hands words over in lumps, a few every half second or so. Here each one fades in just after the one before,
/// so it reads the way it was said. Words that may still change are lighter, and come up to full strength where they stand.
struct LiveWords: View {
    let turn: Turn
    let ink: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pace = Pace()
    @State private var isStill = false

    var body: some View {
        let words = pace.words(of: turn, at: Date.now.timeIntervalSinceReferenceDate, inTurn: !reduceMotion)
        Group {
            if isStill, turn.coming == nil {
                Text(turn.lines.map(\.text).joined(separator: " ")).textSelection(.enabled)
            } else {
                let text = Self.text(words)
                TimelineView(.animation(paused: isStill)) { time in
                    text.textRenderer(Arriving(now: time.date.timeIntervalSinceReferenceDate))
                }
            }
        }
        .foregroundStyle(ink)
        .task(id: pace.end) {
            isStill = false
            try? await Task.sleep(for: .seconds(max(0, pace.end - Date.now.timeIntervalSinceReferenceDate) + 0.05))
            if !Task.isCancelled { isStill = true }
        }
        .accessibilityElement()
        .accessibilityLabel(words.map(\.text).joined(separator: " "))
    }

    private static func text(_ words: [Pace.Word]) -> Text {
        var all = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: words.count)
        for (index, word) in words.enumerated() {
            all.appendInterpolation(Text(verbatim: (index > 0 ? " " : "") + word.text).customAttribute(word.arrival))
        }
        return Text(LocalizedStringKey(stringInterpolation: all))
    }
}

/// When each word of a turn shows up, and when it stopped being able to change.
final class Pace {
    struct Word: Equatable {
        var text: String
        var arrival: Arrival
    }

    static let fade = 0.2, settle = 0.35
    /// The gap between two words of one lump. The next lump is about half a second away, so a few words fill the time until then,
    /// and a big one goes faster, so the last word is never more than this far behind.
    static let step = 0.1, longest = 0.4

    private var arrivals: [Arrival] = []
    private var hasBegun = false
    /// When everything has stopped moving.
    private(set) var end = 0.0

    /// Asking twice about the same turn changes nothing.
    func words(of turn: Turn, at now: Double, inTurn: Bool = true) -> [Word] {
        let words = turn.lines.flatMap { line in
            line.text.split(whereSeparator: \.isWhitespace).map { (text: String($0), isComing: line.id == turn.coming) }
        }
        if arrivals.count > words.count { arrivals.removeLast(arrivals.count - words.count) }
        let new = words.count - arrivals.count, step = min(Self.step, Self.longest / Double(max(1, new)))
        // Words still on their way in go first.
        var at = max(now, min(arrivals.last?.at ?? now, now + Self.longest))
        for word in words[arrivals.count...] {
            // What was said before this came on screen is simply there.
            let isOld = !inTurn || (!hasBegun && !word.isComing)
            arrivals.append(Arrival(at: isOld ? -.infinity : at, settled: word.isComing ? nil : isOld ? -.infinity : at))
            if !isOld { at += step }
        }
        hasBegun = true
        for (index, word) in words.enumerated() where word.isComing != (arrivals[index].settled == nil) {
            arrivals[index].settled = word.isComing ? nil : inTurn ? now : -.infinity
        }
        end = arrivals.map { max($0.at + Self.fade, ($0.settled ?? -.infinity) + Self.settle) }.max().map { max($0, 0) } ?? 0
        return zip(words, arrivals).map { Word(text: $0.text, arrival: $1) }
    }
}

struct Arrival: TextAttribute, Equatable {
    /// Seconds on the clock everything else here uses. Long ago for words that were already there.
    var at: Double
    /// Nil while it may still change.
    var settled: Double?

    func opacity(at now: Double) -> Double {
        func ease(_ done: Double) -> Double { let x = min(1, max(0, done)); return x * x * (3 - 2 * x) }
        let isHere = ease((now - at) / Pace.fade)
        return isHere * (Shade.coming + (1 - Shade.coming) * (settled.map { ease((now - $0) / Pace.settle) } ?? 0))
    }
}

private struct Arriving: TextRenderer {
    var now: Double

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for run in layout.flatMap(\.self) {
            guard let arrival = run[Arrival.self] else { context.draw(run); continue }
            var word = context
            word.opacity = arrival.opacity(at: now)
            word.draw(run)
        }
    }
}
