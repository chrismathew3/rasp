import PillCore
import Press
import SwiftUI

/// The moment being pointed at. Kept apart from the page so moving the pointer redraws only what lights up.
@Observable final class Pointer {
    var lines: [UUID] = []
    /// The note that was clicked. It stays lit until another is, or until it's clicked again.
    var pinned: Int?
}

struct MeetingPage: View {
    let id: UUID
    @Environment(WindowModel.self) private var model
    @Environment(\.isCompact) private var isCompact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isShort) private var isShort
    @Environment(\.textScale) private var scale
    @State private var pointer = Pointer()
    @State private var opensOver = false
    @State private var asksToDelete = false
    /// The dock has turned into two fields for fixing a word anywhere in the meeting.
    @State private var isFixing = false
    /// How much of the page the bar at the bottom takes, so the transcript can end above it in a small window.
    @State private var barHeight: CGFloat = 0

    private var meeting: Meeting? { model.meetings.first { $0.id == id } }
    private var live: WindowModel.Live? { model.live?.meetingID == id ? model.live : nil }
    private var hasNotes: Bool { meeting?.notes?.isEmpty == false }

    var body: some View {
        if let meeting {
            page(meeting)
        } else {
            PageColumn(bottom: 0) {
                if model.isLoading {
                    Waiting("Opening your library")
                } else {
                    EmptyNote(first: "This meeting isn’t here any more.", then: "It was deleted. Everything else is still in Meetings.")
                }
            }
            .overlay(alignment: .topLeading) { back.padding(.leading, isCompact ? 22 : 14).frame(height: Measure.strip) }
        }
    }

    private func page(_ meeting: Meeting) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if hasNotes, live == nil { NotesView(meeting: meeting, pointer: pointer, isFixing: $isFixing, barHeight: $barHeight, showTranscript: { setTranscript(true) }) } else { typing(meeting) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { strip(meeting) }
            if model.showsTranscript, hasTranscript, !isCompact {
                panel(meeting).transition(slide)
            }
        }
        .overlay(alignment: .trailing) {
            if opensOver, hasTranscript, isCompact {
                panel(meeting)
                    // Words it lies over fade out instead of being sliced.
                    .background(alignment: .leading) { EdgeFade(surface: Palette.paper, edge: .trailing, height: 28).offset(x: -28) }
                    // Pause, Stop and the voices stay in reach. A tall answer is something being read, so the panel may cover that.
                    .padding(.bottom, barHeight < 240 ? max(0, barHeight + 12 - 10) : 0)
                    .transition(slide)
            }
        }
        // The menu's ⌘T speaks to the wide layout; in a narrow window it opens the panel over the page.
        .onChange(of: model.showsTranscript) { if isCompact { setTranscript(!opensOver) } }
        .onChange(of: model.lineToShow, initial: true) { _, line in
            guard let line else { return }
            pointer.lines = [line]
            setTranscript(true)
        }
        .confirmationDialog("Delete “\(meeting.name)”?", isPresented: $asksToDelete) {
            Button("Delete", role: .destructive) { model.actions.delete(.meeting(id)) }
        } message: { Text(Say.deletes(alsoFromHub: model.isInLife(id))) }
    }

    private var slide: AnyTransition { reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity) }

    private func panel(_ meeting: Meeting) -> some View {
        TranscriptPanel(meeting: meeting, live: live, pointer: pointer) { setTranscript(false) }
            // Over the page it can grow with the text. Beside it, the notes need the room.
            .frame(width: isCompact ? 330 * (1 + (scale - 1) * 0.6) : 330)
            .padding([.vertical, .trailing], 10)
    }

    /// An empty panel would only say there's nothing in it.
    private var hasTranscript: Bool { live != nil || !model.lines.isEmpty || model.isReadingLines }
    private var isTranscriptOpen: Bool { isCompact ? opensOver : model.showsTranscript }

    private func setTranscript(_ isOpen: Bool) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.room) {
            if isCompact { opensOver = isOpen } else { model.showsTranscript = isOpen }
        }
    }

    private func strip(_ meeting: Meeting) -> some View {
        HStack(spacing: 4) {
            if isTight {
                Button { model.place = .meetings } label: { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.icon).accessibilityLabel("Meetings")
                MeetingName(meeting: meeting, role: .heading)
            } else {
                back
                Spacer()
            }
            if !isTranscriptOpen, hasTranscript { Button("Transcript") { setTranscript(true) }.buttonStyle(.bare) }
            if live == nil {
                Menu {
                    Button("Copy notes") { model.actions.copy(NoteMarks.strip(meeting.notes ?? meeting.jotted).text) }
                    Button("Save as Markdown") { model.actions.export(id) }
                    if hasNotes, !model.lines.isEmpty {
                        Menu("Write the notes again as") {
                            ForEach(model.templates) { template in Button(template.name) { model.actions.writeNotes(id, template) } }
                        }
                    }
                    if hasNotes || !model.lines.isEmpty { Button("Fix a word") { isFixing = true } }
                    if model.recordings.contains(id) { Button("Transcribe again") { model.actions.transcribeAgain(id) } }
                    if case .on = model.life {
                        Toggle("Keep only on this Mac", isOn: Binding { model.keptHere.contains(id) } set: { model.actions.keepHere(id, $0) })
                    }
                    Divider()
                    Button("Delete", role: .destructive) { asksToDelete = true }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.icon).fixedSize()
                .accessibilityLabel("More")
            }
        }
        .padding(.leading, isCompact ? 22 : 14).padding(.trailing, 14)
        .frame(height: Measure.strip)
    }

    /// Recording in a small window. The name moves up into the strip, so what's left is for typing.
    private var isTight: Bool { live != nil && isCompact && isShort }

    private var back: some View {
        Button { model.place = .meetings } label: { Label("Meetings", systemImage: "chevron.left").labelStyle(BackLabel()) }.buttonStyle(.bare)
    }

    private struct BackLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                configuration.icon.font(.system(size: 10, weight: .semibold))
                configuration.title
            }
            .foregroundStyle(Palette.dim)
        }
    }

    // MARK: While you type, and until notes are written

    @ViewBuilder private func typing(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if isTight {
                Color.clear.frame(height: Measure.strip)
            } else {
                MeetingHead(meeting: meeting, isLive: live != nil)
                    .frame(maxWidth: Measure.column, alignment: .leading)
                    .padding(.horizontal, isCompact ? 32 : 48)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Measure.strip + (isCompact ? 20 : 40))
                    .padding(.bottom, 14)
            }
            Editor(id: id, text: meeting.jotted, hint: live == nil ? "Add anything you want in the notes" : "Type what matters. It stays exactly as you write it.") { model.actions.jot(id, $0) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { EdgeFade(surface: Palette.paper, edge: .top, height: PageTextView.edge) }
                .overlay(alignment: .bottom) { EdgeFade(surface: Palette.paper, edge: .bottom, height: 20) }
            Group {
                if let live {
                    RecordingBar(live: live, showsLatest: !isTranscriptOpen)
                } else if isFixing {
                    FixDock(id: id) { isFixing = false }
                } else {
                    WriteDock(meeting: meeting)
                }
            }
            .held()
            .frame(maxWidth: Measure.column + 24)
            .padding(.horizontal, isCompact ? 20 : 36)
            .padding(.top, isTight ? 8 : 14).padding(.bottom, isTight ? 14 : 20)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { barHeight = $0 - (isTight ? 8 : 14) }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Its name, changed where it stands.
private struct MeetingName: View {
    let meeting: Meeting
    var role: TextRole = .title
    @Environment(WindowModel.self) private var model
    @State private var title = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        TextField("Name this meeting", text: $title, axis: role.size < 20 ? .horizontal : .vertical)
            .textFieldStyle(.plain).type(role).foregroundStyle(Palette.ink).tint(Palette.platinum)
            .lineLimit(1 ... (role.size < 20 ? 1 : 3))
            .focused($isNaming)
            .focusEffectDisabled()
            .onSubmit { isNaming = false }
            .accessibilityLabel("Meeting name")
            .onChange(of: meeting.title, initial: true) { title = meeting.title }
            .onChange(of: isNaming) { _, isNaming in
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if isNaming { return }
                if name.isEmpty { title = meeting.title } else if name != meeting.title { model.actions.rename(meeting.id, name) }
            }
    }
}

struct MeetingHead: View {
    let meeting: Meeting
    var isLive = false
    @Environment(WindowModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeetingName(meeting: meeting)
            Text(facts).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var facts: String {
        let people = meeting.people.isEmpty ? nil : "with " + Say.people(meeting.people, atMost: 5)
        if isLive { return ["Started at \(Say.clock(meeting.start))", people].compactMap(\.self).joined(separator: ", ") }
        let day = Say.day(meeting.start, now: model.now)
        let length = meeting.length.map { "for " + Say.length($0) }
        return ["\(day) at \(Say.clock(meeting.start))", length, people].compactMap(\.self).joined(separator: ", ")
    }
}

// MARK: Finished notes

/// Fixing a word that isn't in front of you: the dock becomes the two fields.
private struct FixDock: View {
    let id: UUID
    let done: () -> Void
    @State private var wrong = ""
    @State private var right = ""
    @FocusState private var focus: FixFields.Part?

    var body: some View {
        DockShell {
            FixFields(wrong: $wrong, right: $right, focus: $focus, spot: .meeting(id), first: "It’s put right in the transcript and the notes. What you typed stays as it is.", done: done)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 14)
        }
    }
}

private struct NotesView: View {
    let meeting: Meeting
    let pointer: Pointer
    @Binding var isFixing: Bool
    @Binding var barHeight: CGFloat
    let showTranscript: () -> Void
    @Environment(WindowModel.self) private var model
    @State private var page = NotePage()
    @State private var covered: CGFloat = 104
    /// The line being put right.
    @State private var fixing: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            notes.onChange(of: fixing) { _, line in
                // Once the fields are there, so none of them starts behind the dock.
                if line != nil { Task { withAnimation(reduceMotion ? nil : Motion.room) { reader.scrollTo(NoteLines.fixing) } } }
            }
        }
    }

    private var notes: some View {
        PageColumn(bottom: covered + 26) {
            VStack(alignment: .leading, spacing: 0) {
                MeetingHead(meeting: meeting)
                if let key {
                    Text(key).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                }
                NoteLines(page: page, pointer: pointer, spot: .meeting(meeting.id), fixing: $fixing, showTranscript: showTranscript).padding(.top, 26)
                if !page.waiting.isEmpty {
                    // Nothing typed ever leaves the page: it waits here until the notes reach it.
                    VStack(alignment: .leading, spacing: 0) { ForEach(page.waiting) { NoteLineView(line: $0) } }.padding(.top, page.lines.isEmpty ? 0 : 26)
                }
            }
        }
        .dock(covering: $covered) { dock }
        // The dock's own edge, without the fade above it.
        .onChange(of: covered, initial: true) { barHeight = covered - 36 }
        .onChange(of: [meeting.notes ?? "", meeting.jotted, isWriting ? "…" : ""], initial: true) {
            page = NotePage(notes: meeting.notes ?? "", jotted: meeting.jotted, isGrowing: isWriting)
        }
    }

    private var isWriting: Bool { model.notesState == .writing }

    @ViewBuilder private var dock: some View {
        switch model.notesState {
        case .idle where isFixing: Docked(isBare: true) { FixDock(id: meeting.id) { isFixing = false } }.held()
        case .idle: AskDock(meeting: meeting.id, hint: "Ask about this meeting", pointer: pointer)
        case .writing: Docked(meeting: meeting.id) { WritingLine(meeting: meeting) }.held()
        case .failed(let reason): Docked(meeting: meeting.id) { FailedNotes(meeting: meeting, reason: reason) }.held()
        }
    }

    /// How to read the page, in one line.
    private var key: AttributedString? {
        switch meeting.origin {
        case .wispr: return AttributedString("These notes came from Wispr Flow\(model.lines.isEmpty && !model.isReadingLines ? ", without a transcript" : "").")
        case .granola: return AttributedString("These notes came from Granola\(model.lines.isEmpty && !model.isReadingLines ? ", without a transcript" : "").")
        case .here: break
        }
        // Settled before the first word arrives, so it doesn't change as the notes are written.
        let hasTyped = isWriting ? !meeting.jotted.trimmed.isEmpty : page.hasTyped
        guard page.hasWritten || isWriting else { return nil }
        let writer = (isWriting ? model.writers.first { $0.id == model.noteWriterID }?.info.name : meeting.writer) ?? "AI"
        // It doesn't write. It shows the lines that mattered.
        let verb = writer == "Apple Intelligence" ? (now: "picking", then: "picked") : (now: "writing", then: "wrote")
        guard hasTyped else { return AttributedString("\(writer) \(isWriting ? "is \(verb.now)" : verb.then) these notes from what was said.") }
        var bright = AttributedString("What you typed is bright."), rest = AttributedString(" \(writer) \(isWriting ? "is \(verb.now)" : verb.then) the rest.")
        bright.foregroundColor = Palette.ink
        rest.foregroundColor = Shade.written
        return bright + rest
    }
}

/// Lines you can point at. Pointing shows when it was said; a click keeps it there and opens the transcript.
struct NoteLines: View {
    let page: NotePage
    let pointer: Pointer?
    /// Where a word put right here belongs. Nil for words that aren't kept, such as an answer.
    var spot: WindowModel.Fixed.Spot?
    var fixing: Binding<Int?> = .constant(nil)
    static let fixing = "fixing"
    let showTranscript: () -> Void
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    var body: some View {
        let times = page.hasSources ? Dictionary(model.lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        VStack(alignment: .leading, spacing: 0) {
            ForEach(page.lines) { line in
                Group {
                    if let spot, fixing.wrappedValue == line.id {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            NoteSign(line: line)
                            FixWord(text: line.plain, spot: spot, role: line.role, side: 60 * scale) { fixing.wrappedValue = nil }
                        }
                        .padding(.leading, CGFloat(line.kind.depth) * 22 * scale)
                        .padding(.top, 4.5).padding(.bottom, 10)
                        .background(Shade.hover, in: RowShape())
                        .id(Self.fixing)
                    } else {
                        NoteLineRow(line: line, said: line.sources.compactMap { times[$0] }, pointer: pointer, showTranscript: showTranscript,
                                    // What you typed is yours, so it's never offered.
                                    fix: spot == nil || line.isTyped ? nil : { fixing.wrappedValue = line.id })
                    }
                }
                .padding(.top, above(line))
            }
        }
    }

    private func above(_ line: NoteLine) -> CGFloat {
        guard line.id > 0 else { return 0 }
        if case .heading = line.kind { return 22 }
        return line.startsGroup ? 8 : 0
    }
}

private struct NoteLineRow: View {
    let line: NoteLine
    let said: [Line]
    let pointer: Pointer?
    let showTranscript: () -> Void
    let fix: (() -> Void)?
    @Environment(WindowModel.self) private var model
    @Environment(\.isCompact) private var isCompact
    @State private var isOver = false
    @State private var showsQuote = false

    var body: some View {
        line(fixable: fix)
    }

    /// The same line, with a word to fix behind a right click and in VoiceOver's actions.
    @ViewBuilder private func line(fixable fix: (() -> Void)?) -> some View {
        if let fix {
            words
                .contextMenu {
                    Button("Fix a word", action: fix)
                    Button("Copy") { model.actions.copy(line.plain.spaced) }
                }
                .accessibilityAction(named: "Fix a word", fix)
        } else {
            words
        }
    }

    @ViewBuilder private var words: some View {
        if let first = said.first, let pointer {
            let isPinned = pointer.pinned == line.id
            // Lit from the other end too: a line opened from search lights the note it became.
            let isFound = pointer.pinned == nil && !isOver && said.contains { pointer.lines.first == $0.id }
            Button {
                pointer.pinned = isPinned ? nil : line.id
                pointer.lines = isPinned ? [] : said.map(\.id)
                showsQuote = false
                if !isPinned { showTranscript() }
            } label: {
                NoteLineView(line: line, moment: Say.elapsed(first.start), isLit: isOver || isPinned || isFound)
                    .multilineTextAlignment(.leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .outerFocusRing(RowShape.line.inset(by: 3))
            .onHover { isOver = $0 }
            .task(id: isOver) { await point(pointer) }
            .overlay {
                if showsQuote {
                    GeometryReader { row in
                        // Under the line, or over it when there isn't room above the dock.
                        Quote(line: first).visualEffect { [height = row.size.height] quote, place in
                            // Where the page ends for reading: the room kept for the dock is already taken off.
                            let floor = place.bounds(of: .scrollView)?.maxY ?? .infinity
                            return quote.offset(y: height + 6 + place.size.height < floor ? height + 6 : -place.size.height - 6)
                        }
                    }
                }
            }
            .zIndex(showsQuote ? 1 : 0)
            .accessibilityLabel(line.plain)
            .accessibilityValue("From \(Say.elapsed(first.start)). \(Say.name(first.voice)) said: \(first.text)")
            .accessibilityHint("Shows it in the transcript")
        } else {
            NoteLineView(line: line)
                .textSelection(.enabled)
        }
    }

    /// A short rest on the line counts as pointing, so crossing the page doesn't set the transcript scrolling.
    private func point(_ pointer: Pointer) async {
        guard isOver else {
            showsQuote = false
            if pointer.pinned == nil, pointer.lines == said.map(\.id) { pointer.lines = [] }
            return
        }
        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled, isOver, pointer.pinned == nil else { return }
        pointer.lines = said.map(\.id)
        showsQuote = isCompact || !model.showsTranscript
    }
}

/// What was said, shown under the line when the transcript is closed.
struct Quote: View {
    let line: Line

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Say.name(line.voice)) at \(Say.elapsed(line.start))").type(.label).foregroundStyle(Palette.dim)
            Text(line.text.settled).type(.small).foregroundStyle(Palette.ink).lineLimit(5).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
        .background {
            // A soft dark edge, so the words it lies over fade out instead of being sliced.
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.card)
                .shadow(color: Palette.paper, radius: 7).shadow(color: Palette.paper, radius: 7)
        }
        .edge(RoundedRectangle(cornerRadius: 14, style: .continuous), Shade.edge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
