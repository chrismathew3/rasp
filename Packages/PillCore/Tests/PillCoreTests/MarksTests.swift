import Foundation
import PillCore
import Testing

struct MarksTests {
    private let meeting = UUID()
    private func line(_ voice: Line.Voice, _ start: Double, _ end: Double) -> Line { Line(meetingID: meeting, voice: voice, start: start, end: end, text: "Words.") }
    private func mark(_ line: Line) -> String { "[[line:\(line.id.uuidString)]]" }

    @Test func `a marker follows the same moment, on the same side`() {
        let old = [line(.me, 0, 4), line(.other(number: nil, name: nil), 10, 14)]
        let new = [line(.me, 0.3, 4.2), line(.me, 10, 14), line(.other(number: nil, name: "Ana"), 10.4, 13)]
        #expect(Marks.move("- A \(mark(old[0]))\n- B \(mark(old[1])) \(mark(old[0]))", from: old, to: new) == "- A \(mark(new[0]))\n- B \(mark(new[2])) \(mark(new[0]))")
    }

    @Test func `the line that overlaps most wins over one that only touches`() {
        let old = line(.me, 10, 20), touching = line(.me, 5, 11), covering = line(.me, 11, 20)
        #expect(Marks.move(mark(old), from: [old], to: [touching, covering]) == mark(covering))
    }

    @Test func `markers that are still right, unknown or typed by hand stay put`() {
        let kept = line(.me, 0, 1), stranger = "[[line:\(UUID().uuidString)]]", typed = "[[line:soon]] [[Plan]]"
        let notes = "\(mark(kept)) \(stranger) \(typed)"
        #expect(Marks.move(notes, from: [kept], to: [kept, line(.me, 0, 1)]) == notes)
        #expect(Marks.move(mark(kept), from: [kept], to: []) == mark(kept))
    }
}
