import PillCore
import Press
import SwiftUI

/// One person talking until someone else does.
nonisolated struct Turn: Identifiable, Equatable {
    var voice: Line.Voice
    var lines: [Line]
    /// The same person was already talking, so their name isn't said again.
    var isMore = false
    /// The line that's still being worked out, when this turn has one.
    var coming: UUID?
    var id: UUID { lines[0].id }
    var start: Double { lines[0].start }

    /// A long monologue is broken up so it can be scanned, and so scrolling to a line lands near it.
    /// Words still coming are put where they belong from the start, so nothing moves when they settle.
    static func turns(_ settled: [Line], coming: [Line] = []) -> [Turn] {
        var turns: [Turn] = [], lines = settled
        for line in coming { lines.insert(line, at: lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0) }
        for line in lines {
            if let last = turns.last, last.voice == line.voice, line.start - last.start < 45 {
                turns[turns.count - 1].lines.append(line)
            } else {
                turns.append(Turn(voice: line.voice, lines: [line], isMore: turns.last?.voice == line.voice))
            }
            if coming.contains(where: { $0.id == line.id }) { turns[turns.count - 1].coming = line.id }
        }
        return turns
    }
}

struct TranscriptPanel: View {
    let meeting: Meeting
    let live: WindowModel.Live?
    let pointer: Pointer
    let close: () -> Void
    @Environment(WindowModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.textScale) private var scale
    @State private var turns: [Turn] = []
    @State private var isAtEnd = true
    /// The turn being brought into view.
    @State private var aim: UUID?
    @State private var hasAimed = false
    /// The turn with a word being put right.
    @State private var fixing: UUID?

    private struct Reach: Equatable { var end, whole: CGFloat }
    private static let end = "end"

    var body: some View {
        ScrollViewReader { reader in
            panel(reader)
                .task(id: aim) { await show(aim, reader) }
                .onChange(of: fixing) { _, turn in
                    // Once the fields are there, so none of them starts out of sight.
                    if turn != nil { Task { withAnimation(reduceMotion ? nil : Motion.room) { reader.scrollTo(FixWord.fields) } } }
                }
        }
    }

    private func show(_ turn: UUID?, _ reader: ScrollViewProxy) async {
        guard let turn else { return }
        // Opening the page at a line isn't a journey, so only later ones move.
        let motion = reduceMotion || !hasAimed ? nil : Motion.room
        let pauses = hasAimed ? [350, 0] : [30, 100, 250, 0]
        hasAimed = true
        // More than once, because the first is measured from guesses about rows that haven't been drawn yet.
        for pause in pauses {
            withAnimation(motion) { reader.scrollTo(turn, anchor: .center) }
            try? await Task.sleep(for: .milliseconds(pause))
            if Task.isCancelled { return }
        }
    }

    private func panel(_ reader: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Transcript").type(.label).foregroundStyle(Palette.dim).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.icon).accessibilityLabel("Close the transcript")
            }
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 44)
            if turns.isEmpty { nothing } else { words(reader) }
            // What happens to the recording can wait while a word is being put right.
            if live == nil, fixing == nil { footer }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .edge(RoundedRectangle(cornerRadius: 16, style: .continuous), Palette.rule)
        .onChange(of: model.lines, initial: true) {
            turns = Turn.turns(model.lines, coming: live?.coming ?? [])
            // Opened from search, the line is known before its transcript has been read.
            if live == nil { aim = turn(of: pointer.lines.first) }
        }
        .onChange(of: live?.coming) { turns = Turn.turns(model.lines, coming: live?.coming ?? []) }
        .onChange(of: pointer.lines, initial: true) { _, lines in
            if let turn = turn(of: lines.first) { aim = turn }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transcript")
    }

    private func turn(of line: UUID?) -> UUID? {
        line.flatMap { line in turns.first { $0.lines.contains { $0.id == line } }?.id }
    }

    private func words(_ reader: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(turns) { turn in
                    TurnView(turn: turn, meeting: meeting, lit: turn.lines.map(\.id).filter(pointer.lines.contains), isFixing: fixing == turn.id,
                             offersFix: pointer.pinned != nil,
                             isLive: live != nil,
                             // Words still arriving settle first.
                             fix: live == nil ? { fixing = $0 ? turn.id : nil } : nil)
                        .equatable()
                        .padding(.top, turn.id == turns.first?.id ? 14 : turn.isMore ? 10 : 18)
                }
                // Room at both ends belongs to the rows: scrolling lines up with them, and would hide any put around them.
                Color.clear.frame(height: 24).accessibilityHidden(true).id(Self.end)
            }
            .padding(.horizontal, 18)
        }
        .defaultScrollAnchor(live == nil ? .top : .bottom, for: .initialOffset)
        .scrollEdgeEffectHidden()
        .onScrollGeometryChange(for: Reach.self) { Reach(end: $0.contentOffset.y + $0.containerSize.height, whole: $0.contentSize.height) } action: { was, now in
            // New words keep the end in view, unless you've scrolled up to read. Following only ever goes down, so going up is you.
            if now.whole != was.whole {
                if live != nil, isAtEnd { withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) { reader.scrollTo(Self.end, anchor: .bottom) } }
            } else if now.end > now.whole - 24 {
                if !isAtEnd { isAtEnd = true }
            } else if now.end < was.end - 0.5, isAtEnd {
                isAtEnd = false
            }
        }
        .overlay(alignment: .top) { EdgeFade(surface: Palette.card, edge: .top, height: 12) }
        .overlay(alignment: .bottom) { EdgeFade(surface: Palette.card, edge: .bottom, height: 24) }
        .overlay(alignment: .bottom) {
            if live != nil, !isAtEnd {
                Button("Latest") { withAnimation(reduceMotion ? nil : Motion.room) { reader.scrollTo(Self.end, anchor: .bottom) } }
                    .buttonStyle(.edged).background(Palette.card, in: Capsule(style: .circular))
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .animation(Motion.tick, value: isAtEnd)
    }

    private var nothing: some View {
        Text(live != nil ? "Listening. Words appear here as people talk." : model.isReadingLines ? "Opening the transcript" : meeting.origin == .here ? "No words were heard." : "This meeting came across without a transcript.")
            .type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18).padding(.top, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The recording behind it

    @ViewBuilder private var footer: some View {
        if let done = model.transcribing[meeting.id] {
            VStack(alignment: .leading, spacing: 10) {
                Text(meeting.notes == nil ? "Finishing the transcript" : "Transcribing again").type(.small).foregroundStyle(Palette.ink)
                ProgressLine(done: done)
            }
            .footed()
        } else if model.recordings.contains(meeting.id) {
            let again = Button("Transcribe again") { model.actions.transcribeAgain(meeting.id) }.buttonStyle(.edged)
            let words = Text(kept).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
            Group {
                if scale > 1.15 {
                    VStack(alignment: .leading, spacing: 12) { words; again }
                } else {
                    HStack(spacing: 12) { words; Spacer(minLength: 0); again }
                }
            }
            .footed()
        }
    }

    private var kept: String {
        switch model.keepRecordings {
        case .always: return "Recording kept"
        case .untilNotes: return "Recording kept until the notes are done"
        case .week:
            let last = Calendar.current.date(byAdding: .day, value: 7, to: meeting.end ?? meeting.start) ?? meeting.start
            return "Recording kept until " + last.formatted(.dateTime.day().month(.wide))
        }
    }
}

private extension View {
    func footed() -> some View {
        padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Hairline() }
    }
}

/// Theirs run flush with the page. Yours are set in on a raised block, so whose words they are is a shape.
private struct TurnView: View, Equatable {
    let turn: Turn
    let meeting: Meeting
    let lit: [UUID]
    let isFixing: Bool
    /// A note was clicked and this is what it came from, so a word that looks wrong can be put right here.
    let offersFix: Bool
    let isLive: Bool
    /// Starts putting a word right, or stops.
    let fix: ((Bool) -> Void)?
    @State private var isOver = false

    /// So a new word only redraws the turn it's in. `fix` follows from `isLive`.
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.turn == b.turn && a.meeting.id == b.meeting.id && a.meeting.people == b.meeting.people && a.lit == b.lit
            && a.isFixing == b.isFixing && a.offersFix == b.offersFix && a.isLive == b.isLive
    }

    var body: some View {
        let isMine = turn.voice == .me
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !turn.isMore { VoiceName(voice: turn.voice, meeting: meeting) }
                Text(Say.elapsed(turn.start)).type(.clock).foregroundStyle(Palette.dim)
            }
            if isFixing {
                FixWord(text: turn.lines.map(\.text).joined(separator: " "), spot: .meeting(meeting.id), role: .small) { fix?(false) }
                    .padding(.top, 2).padding(.bottom, 14)
            } else if isLive, lit.isEmpty {
                LiveWords(turn: turn, ink: isMine ? Palette.ink : Shade.written).type(.small).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(words).type(.small).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .placed(isMine: isMine)
        .overlay(alignment: .topTrailing) {
            if let fix, !isFixing {
                Button("Fix a word") { fix(true) }.buttonStyle(.quiet)
                    // Over a long name, but never over the words under it.
                    .background { Palette.card.padding(.vertical, 6) }
                    .tucked(unless: isOver || (offersFix && !lit.isEmpty))
                    .padding(.top, isMine ? 2 : -8).padding(.trailing, isMine ? -4 : -10)
            }
        }
        .contentShape(.rect)
        .onHover { isOver = $0 }
        .accessibilityElement(children: isFixing ? .contain : .combine)
        .accessibilityAction(named: "Fix a word") { fix?(true) }
    }

    private var words: AttributedString {
        turn.lines.enumerated().reduce(into: AttributedString()) { all, next in
            if next.offset > 0 { all += AttributedString(" ") }
            var piece = AttributedString(next.offset == turn.lines.count - 1 ? next.element.text.settled : next.element.text)
            let isLit = lit.contains(next.element.id)
            piece.foregroundColor = isLit ? Palette.paper : turn.voice == .me ? Palette.ink : Shade.written
            if isLit { piece.backgroundColor = Palette.ink }
            all += piece
        }
    }
}

private extension View {
    @ViewBuilder func placed(isMine: Bool) -> some View {
        if isMine {
            padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.leading, 36).padding(.trailing, -6)
        } else {
            frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 20)
        }
    }
}

/// Who's talking. A voice without a name is a button, so naming it once names it everywhere.
private struct VoiceName: View {
    let voice: Line.Voice
    let meeting: Meeting
    @Environment(WindowModel.self) private var model
    @State private var isNaming = false
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if case .other(let number?, let known) = voice {
            if isNaming {
                HintedField(hint: "Name", text: $name, role: .label)
                    .focused($isFocused).frame(width: 120)
                    .onAppear { isFocused = true }
                    .onSubmit { give(number, name) }
                    .onExitCommand { isNaming = false }
            } else {
                Menu {
                    ForEach(meeting.people, id: \.self) { person in Button(person.name) { give(number, person.name) } }
                    if !meeting.people.isEmpty { Divider() }
                    Button("Someone else") { name = known ?? ""; isNaming = true }
                } label: {
                    Text(known ?? "Voice \(number)").type(.label).foregroundStyle(Palette.ink)
                        .underline(known == nil, pattern: .dot, color: Palette.dim)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityHint("Names this voice")
            }
        } else {
            Text(Say.name(voice)).type(.label).foregroundStyle(Palette.ink)
        }
    }

    private func give(_ number: Int, _ name: String) {
        isNaming = false
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { model.actions.nameVoice(meeting.id, number, clean) }
    }
}
