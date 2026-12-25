import Testing
@testable import PillCore

@Suite struct GestureTests {
    @Test func holdTalksAndReleaseFinishes() {
        var g = Gesture()
        #expect(g.fnDown(at: 0) == .begin)
        #expect(g.tick(at: 0.05) == nil)
        #expect(g.tick(at: 0.12) == .reveal)
        #expect(g.tick(at: 5) == nil)
        #expect(g.fnUp(at: 6) == .finish)
        #expect(!g.isRecording)
    }

    @Test func singleTapIsDroppedSilently() {
        var g = Gesture()
        _ = g.fnDown(at: 0)
        #expect(g.fnUp(at: 0.08) == nil)
        #expect(g.isRecording)
        #expect(g.tick(at: 0.4) == nil)
        #expect(g.tick(at: 0.5) == .discard)
        #expect(!g.isRecording)
    }

    /// The timings of a real double tap that another app read as start, stop, nothing.
    @Test func aRealDoubleTapLocks() {
        var g = Gesture()
        #expect(g.fnDown(at: 44.861) == .begin)
        #expect(g.fnUp(at: 44.954) == nil)
        #expect(g.fnDown(at: 45.161) == .lock)
        #expect(g.fnUp(at: 45.171) == nil)
        #expect(g.tick(at: 60) == nil)
        #expect(g.isRecording)
        #expect(g.fnDown(at: 70) == .finish)
        #expect(g.fnUp(at: 70.1) == nil)
        #expect(!g.isRecording)
        #expect(g.fnDown(at: 71) == .begin)
    }

    @Test func rapidThirdTapCancels() {
        var g = Gesture()
        _ = g.fnDown(at: 0); _ = g.fnUp(at: 0.05)
        #expect(g.fnDown(at: 0.2) == .lock)
        _ = g.fnUp(at: 0.25)
        #expect(g.fnDown(at: 0.4) == .cancel)
        #expect(g.fnUp(at: 0.45) == nil)
        #expect(!g.isRecording)
    }

    @Test func fnSpaceLocks() {
        var g = Gesture()
        _ = g.fnDown(at: 0)
        #expect(g.space(at: 0.1) == .lock)
        #expect(g.fnUp(at: 0.3) == nil)
        #expect(g.isRecording)
        #expect(g.space(at: 1) == nil, "Space types normally once hands-free is on")
    }

    @Test func fnDeleteIsNotSpeech() {
        var g = Gesture()
        _ = g.fnDown(at: 0)
        #expect(g.otherKey(at: 0.1) == .discard)
        #expect(g.otherKey(at: 0.2) == nil)
        #expect(g.fnUp(at: 0.3) == nil)
        #expect(g.fnDown(at: 1) == .begin)
    }

    @Test func aBumpedKeyMidSentenceKeepsRecording() {
        var g = Gesture()
        _ = g.fnDown(at: 0)
        #expect(g.otherKey(at: 2) == nil)
        #expect(g.fnUp(at: 3) == .finish)
    }

    @Test func typingAfterATapDropsIt() {
        var g = Gesture()
        _ = g.fnDown(at: 0); _ = g.fnUp(at: 0.1)
        #expect(g.otherKey(at: 0.2) == .discard)
        #expect(g.tick(at: 0.5) == nil)
    }

    @Test func escapeCancelsHoldAndHandsFree() {
        var g = Gesture()
        #expect(g.escape() == nil, "Esc belongs to the app when nothing is recording")
        _ = g.fnDown(at: 0)
        #expect(g.escape() == .cancel)
        #expect(g.fnUp(at: 1) == nil)
        _ = g.fnDown(at: 2); _ = g.fnUp(at: 2.05); _ = g.fnDown(at: 2.2); _ = g.fnUp(at: 2.25)
        #expect(g.escape() == .cancel)
        #expect(g.fnDown(at: 3) == .begin)
    }

    @Test func pillButtonsAndKeyAgree() {
        var g = Gesture()
        #expect(g.clickStart(at: 0) == .begin)
        #expect(g.clickStart(at: 0.1) == nil)
        #expect(g.fnDown(at: 4) == .finish)
        _ = g.fnUp(at: 4.1)
        _ = g.clickStart(at: 5)
        g.ended()
        #expect(g.fnDown(at: 6) == .begin)
        g.ended()
        #expect(g.fnUp(at: 7) == nil, "the time limit already finished this hold")
        #expect(!g.isRecording)
    }

    @Test func lateTimerNeverLosesTheNextPress() {
        var g = Gesture()
        _ = g.fnDown(at: 0); _ = g.fnUp(at: 0.1)
        #expect(g.fnDown(at: 0.9) == nil)
        #expect(g.isRecording)
        #expect(g.fnUp(at: 2) == .finish)
    }
}

@Suite struct TextRuleTests {
    @Test func shortTextStaysWhole() {
        #expect(TextRules.pieces(of: "Yes. Send it.") == ["Yes. Send it."])
        #expect(TextRules.pieces(of: "  ").isEmpty)
    }

    @Test func longTextSplitsWithoutLosingAWord() {
        let text = (0 ..< 400).map { "Sentence number \($0) says something plain." }.joined(separator: " ")
        let pieces = TextRules.pieces(of: text)
        #expect(pieces.allSatisfy { $0.count <= 900 })
        #expect(pieces.joined(separator: " ") == text)
    }

    @Test func runOnSpeechSplitsWithoutLosingAWord() {
        let text = (0 ..< 1000).map { "word\($0)" }.joined(separator: " ")
        let pieces = TextRules.pieces(of: text)
        #expect(pieces.allSatisfy { $0.count <= 900 })
        #expect(pieces.joined(separator: " ") == text)
    }

    @Test func badCleanupFallsBackToTheRawWords() {
        let raw = String(repeating: "real words here ", count: 40)
        #expect(TextRules.trusted(cleaned: "Real.", raw: raw) == raw)
        #expect(TextRules.trusted(cleaned: "", raw: "hello") == "hello")
        #expect(TextRules.trusted(cleaned: "Friday at 3.", raw: "Um, Thursday, no, Friday at 3.") == "Friday at 3.")
    }

    @Test func spacing() {
        #expect(TextRules.spaced("Hi", after: ".") == " Hi")
        #expect(TextRules.spaced("Hi", after: " ") == "Hi")
        #expect(TextRules.spaced("Hi", after: "\n") == "Hi")
        #expect(TextRules.spaced("Hi", after: "(") == "Hi")
        #expect(TextRules.spaced("Hi", after: nil) == "Hi")
        #expect(TextRules.spaced(", and", after: "x") == ", and")
    }
}
