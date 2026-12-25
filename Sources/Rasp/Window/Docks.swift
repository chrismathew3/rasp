import PillCore
import Press
import SwiftUI

/// The bottom of a meeting: one object, the pill grown up. It records, then writes the notes, then answers questions.
struct DockShell<Content: View>: View {
    var isBone = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isBone ? Palette.ink : Palette.card, in: RoundedRectangle(cornerRadius: 24, style: .circular))
            .edge(RoundedRectangle(cornerRadius: 24, style: .circular), isBone ? .clear : Shade.edge)
    }
}

extension View {
    /// Floats a dock over the end of a page and says how much of the page it covers, so everything can still scroll clear of it.
    func dock(covering height: Binding<CGFloat>, @ViewBuilder _ dock: () -> some View) -> some View {
        overlay(alignment: .bottom) { dock().onGeometryChange(for: CGFloat.self, of: \.size.height) { height.wrappedValue = $0 } }
    }
}

/// Places a dock over a scrolling page, with paper behind it so words never show through its edges.
struct Docked<Content: View>: View {
    /// What's in it brings its own surface.
    var isBare = false
    /// The meeting whose notices sit over the dock.
    var meeting: UUID?
    @ViewBuilder var content: Content
    @Environment(\.isCompact) private var isCompact

    var body: some View {
        VStack(spacing: 10) {
            if let meeting { MeetingNotices(id: meeting) }
            if isBare { content } else { DockShell { content } }
        }
        .frame(maxWidth: Measure.column + 24)
        .padding(.horizontal, isCompact ? 20 : 36)
        .padding(.bottom, 20).padding(.top, 36)
        .frame(maxWidth: .infinity)
        .background {
            // Gone before the dock's edge, however tall the dock is.
            VStack(spacing: 0) {
                EdgeFade(surface: Palette.paper, edge: .bottom, height: 30)
                Palette.paper
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: Recording

/// Says it's recording, that both sides are being heard, and for how long. When a side goes silent the whole bar turns to
/// bone: nothing else in the window is that bright, and it takes its own room instead of covering what you type.
struct RecordingBar: View {
    let live: WindowModel.Live
    /// Show the last thing said, for when the transcript is closed.
    var showsLatest = false
    @Environment(WindowModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.textScale) private var scale
    @State private var isBack = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsLatest, live.trouble == nil, let latest { LatestWords(voice: latest.0, words: latest.1) }
            DockShell(isBone: live.trouble != nil) {
                if let trouble = live.trouble { bad(trouble) } else { good }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.room, value: live.trouble)
        .animation(Motion.tick, value: isBack)
        .onChange(of: live.trouble) { was, now in
            isBack = was != nil && now == nil
            AccessibilityNotification.Announcement(now.map { $0.title + " " + $0.advice } ?? (live.isPaused ? "The recording is paused." : "Back to normal. Both sides are being recorded.")).post()
        }
        .task(id: isBack) {
            guard isBack else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { isBack = false }
        }
    }

    private var good: some View {
        // The two sides step aside before anything is squeezed.
        ViewThatFits(in: .horizontal) {
            row(showsSides: !live.isPaused)
            row(showsSides: false)
        }
        .frame(minHeight: 48 * scale)
        .transition(.opacity)
    }

    private func row(showsSides: Bool) -> some View {
        HStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(live.isPaused ? "Paused" : isBack ? "Back to normal" : "Recording").type(.name).foregroundStyle(Palette.ink)
                clock.foregroundStyle(isBack ? Palette.dim : Palette.ink)
            }
            .fixedSize()
            Spacer(minLength: 0)
            if showsSides {
                HStack(spacing: 14) {
                    side("You", .me)
                    side("Them", .them)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Both sides are being heard")
            }
            controls
        }
        .padding(.leading, 20).padding(.trailing, 9)
    }

    private func side(_ name: String, _ side: WindowModel.Side) -> some View {
        HStack(spacing: 6) {
            VoiceBars(showing: .voice(side))
            Text(name).type(.label).foregroundStyle(Palette.dim)
        }
        .fixedSize()
    }

    private var clock: some View {
        TimelineView(.periodic(from: live.started, by: 1)) { time in
            Text(Say.elapsed(live.elapsed(at: max(time.date, model.now)))).type(.elapsed)
        }
        .accessibilityLabel("Time recorded")
    }

    private var controls: some View {
        HStack(spacing: 2) {
            Button(live.isPaused ? "Resume" : "Pause") { model.actions.pause() }.buttonStyle(.bare)
            Button("Stop") { model.actions.stop() }.buttonStyle(.smallBone)
        }
        .fixedSize()
    }

    /// The same two at the same end, so the hand finds them where it left them.
    private var controlsOnBone: some View {
        HStack(spacing: 8) {
            Button(live.isPaused ? "Resume" : "Pause") { model.actions.pause() }.buttonStyle(.onBone)
            Button("Stop") { model.actions.stop() }.buttonStyle(.onBone)
        }
        .fixedSize()
    }

    /// Both parts in full, and the switch that puts it right. The buttons go underneath before any words are squeezed.
    private func bad(_ trouble: WindowModel.Trouble) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(trouble.title).type(.heading)
                    Text(trouble.advice.settled).type(.small).opacity(0.78)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 250 * scale, maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                stopped
                HStack(spacing: 8) { remedy(trouble); controlsOnBone }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(trouble.title).type(.heading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    stopped
                }
                Text(trouble.advice.settled).type(.small).opacity(0.78).fixedSize(horizontal: false, vertical: true)
                // What puts it right belongs to the words over it.
                HStack(spacing: 8) { remedy(trouble); Spacer(minLength: 0); controlsOnBone }.padding(.top, 9)
            }
        }
        .foregroundStyle(Palette.paper)
        .padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 14)
        .transition(.opacity)
    }

    private var stopped: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if live.isPaused { Text("Paused").type(.small) }
            clock
        }
        .fixedSize()
    }

    @ViewBuilder private func remedy(_ trouble: WindowModel.Trouble) -> some View {
        if let fix = trouble.fix { Button("Open System Settings") { model.actions.openPrivacy(fix) }.buttonStyle(.mainOnBone) }
    }

    private var latest: (Line.Voice, String)? {
        (live.coming.last ?? model.lines.last).map { ($0.voice, $0.text) }
    }
}

/// The last thing said, on one line, newest words always in view.
private struct LatestWords: View {
    let voice: Line.Voice, words: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Say.name(voice)).type(.label).foregroundStyle(Palette.dim).fixedSize()
            Text(words).type(.small).foregroundStyle(Shade.written).lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Writing notes

/// After a meeting ends and before there are notes.
struct WriteDock: View {
    let meeting: Meeting
    @Environment(WindowModel.self) private var model
    @State private var template: Template?

    var body: some View {
        VStack(spacing: 10) {
            MeetingNotices(id: meeting.id)
            DockShell {
                if let done = model.transcribing[meeting.id], model.lines.isEmpty, model.notesState != .writing {
                    HStack(spacing: 16) {
                        Text("Turning the recording into words").type(.name).foregroundStyle(Palette.ink)
                        ProgressLine(done: done)
                    }
                    .padding(.horizontal, 20).frame(minHeight: 56)
                } else {
                    switch model.notesState {
                    case .writing: WritingLine(meeting: meeting)
                    case .failed(let reason): FailedNotes(meeting: meeting, reason: reason)
                    case .idle: ready
                    }
                }
            }
        }
    }

    private var ready: some View {
        Group {
            if model.lines.isEmpty, !model.isReadingLines {
                let hasRecording = model.recordings.contains(meeting.id)
                Beside {
                    TwoLines(first: "No words were heard in this meeting.", then: hasRecording ? "The recording is still here." : "There’s nothing to write notes from.")
                } buttons: {
                    if hasRecording { Button("Transcribe again") { model.actions.transcribeAgain(meeting.id) }.buttonStyle(.bone) }
                }
            } else if let step = model.writerNeeds {
                // Said before anything is clicked, with the way out beside it.
                Beside {
                    TwoLines(first: model.writer.map { "\($0.info.name) can’t write the notes yet." } ?? "No AI is chosen to write the notes.", then: step)
                } buttons: {
                    OtherAI(title: "Who writes the notes", dress: .bone) { model.write(with: $0) }
                }
            } else {
                Beside {
                    VStack(alignment: .leading, spacing: 1) {
                        PickMenu(name: (template ?? model.templates.first)?.name ?? "Notes", label: "Kind of notes") {
                            ForEach(model.templates) { option in Button(option.name) { template = option } }
                        }
                        if let writer = model.writer {
                            Text("\(writer.info.name) writes them. \(writer.whereWordsGo)").type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } buttons: {
                    Button("Write notes") {
                        if let chosen = template ?? model.templates.first { model.actions.writeNotes(meeting.id, chosen) }
                    }
                    .buttonStyle(.bone)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.templates.isEmpty)
                }
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 12)
    }
}

// MARK: Which AI

extension WindowModel {
    var writer: Choice? { writers.first { $0.id == noteWriterID } }

    /// What has to happen before anything can be written or answered, as a sentence. Nil when nothing does.
    var writerNeeds: String? {
        // Nothing has been checked yet, so there's nothing to say.
        guard !writers.isEmpty else { return nil }
        guard let writer else { return "Pick one here, or set one up in Settings." }
        return writer.blocker
    }

    func write(with choice: Choice) {
        noteWriterID = choice.id
        actions.settingsChanged()
    }
}

/// Another AI, picked where you are. It lists the ones that can start now and where each sends your words. The rest are in Settings.
struct OtherAI: View {
    enum Dress { case bone, edged, bare }
    let title: String
    var dress = Dress.bare
    let pick: (WindowModel.Choice) -> Void
    @Environment(WindowModel.self) private var model

    var body: some View {
        let ready = model.writers.filter { $0.readiness == .ready && $0.id != model.noteWriterID }
        if ready.isEmpty {
            dressed(Button("Choose another AI") { model.place = .settings }).accessibilityHint("Opens Settings")
        } else {
            dressed(Menu("Choose another AI") {
                Section(title) {
                    ForEach(ready) { option in
                        Button { pick(option) } label: {
                            Text(option.info.name)
                            Text(option.menuDetail)
                        }
                    }
                }
                Button("More in Settings") { model.place = .settings }
            }
            .menuStyle(.button).menuIndicator(.hidden).fixedSize())
        }
    }

    @ViewBuilder private func dressed(_ button: some View) -> some View {
        switch dress {
        case .bone: button.buttonStyle(.bone)
        case .edged: button.buttonStyle(.edged)
        case .bare: button.buttonStyle(.bare)
        }
    }
}

extension WindowModel {
    /// Whether the same thing would only fail the same way: no credit, a key that's refused, nobody signed in, an AI that
    /// said no. The engines always end a failure with what to do about it, so the sentence itself is what's asked.
    func isStuck(_ failure: String) -> Bool {
        let words = failure.lowercased()
        if words.contains("try again, or pick another") { return false }
        return writerNeeds != nil || ["credit", "limit", "api key", "sign in", "declined", "another ai", "an ai that", "in settings"].contains(where: words.contains)
    }
}

/// Notes on their way. Asked for right after a meeting, they wait for its transcript, so this shows how far that is.
struct WritingLine: View {
    let meeting: Meeting
    @Environment(WindowModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            if let done = model.transcribing[meeting.id] {
                Text("Finishing the transcript, then the notes").type(.name).foregroundStyle(Palette.ink).lineLimit(1).fixedSize()
                ProgressLine(done: done)
            } else {
                VoiceBars(showing: .working)
                Text("Writing the notes").type(.name).foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20).frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

struct FailedNotes: View {
    let meeting: Meeting
    let reason: String
    @Environment(WindowModel.self) private var model

    var body: some View {
        Beside(least: 200) {
            TwoLines(first: "The notes weren’t written.", then: reason)
        } buttons: {
            // The bright one is always the one that can work.
            if model.isStuck(reason) {
                Button("Try again", action: again).buttonStyle(.bare)
                OtherAI(title: "Try again with", dress: .bone) { model.write(with: $0); again() }
            } else {
                OtherAI(title: "Try again with") { model.write(with: $0); again() }
                Button("Try again", action: again).buttonStyle(.bone)
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 12)
    }

    private func again() {
        if let template = model.templates.first(where: { $0.id == meeting.templateID }) ?? model.templates.first { model.actions.writeNotes(meeting.id, template) }
    }
}

/// A word in a sentence that you can change: the choice in ink, with the usual two arrows.
struct PickMenu<Options: View>: View {
    let name: String
    /// What's being picked, for VoiceOver, when the words around it aren't enough.
    var label: String?
    var role: TextRole = .name
    @ViewBuilder var options: Options
    @Environment(\.textScale) private var scale
    @State private var isOver = false

    var body: some View {
        // A menu's own label doesn't say where its baseline is, so the words are drawn here and the menu lies over them.
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(name).type(role).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: max(8, role.size * 0.5) * scale, weight: .semibold))
                .foregroundStyle(isOver ? Palette.ink : Palette.dim)
                .baselineOffset(role.size * 0.1 * scale)
        }
        .accessibilityHidden(true)
        .overlay {
            Menu { options } label: { Color.clear.contentShape(.rect) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .outerFocusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityLabel(label ?? name)
                .accessibilityValue(label == nil ? "" : name)
        }
        .onHover { isOver = $0 }
    }
}

extension WindowModel.Choice {
    /// What has to happen before it can start, as a sentence. Nil when it's ready.
    var blocker: String? {
        switch readiness {
        case .ready: nil
        case .needs(let what), .unavailable(let what): what.hasSuffix(".") ? what : what + "."
        }
    }

    /// Where words go, for the end of a field.
    var goes: String { info.isLocal ? "Stays on this Mac" : sentTo.map { "Sent to \($0)" } ?? info.detail }

    /// What a menu says under its name.
    var menuDetail: String {
        switch readiness {
        case .needs where downloadSize != nil: "Needs a download, \(downloadSize ?? "")"
        case .ready where id == "none": info.detail
        case .unavailable(let why): why
        case .needs(let what): what
        case .ready: goes
        }
    }

    /// Where your words go, in one sentence.
    var whereWordsGo: String {
        // Not an engine at all, so what it does says more than where it runs.
        if id == "none" { return "Ums are still removed. Your words stay on this Mac." }
        if info.isLocal { return "Your words stay on this Mac." }
        return sentTo.map { "Your words are sent to \($0)." } ?? info.detail
    }
}

// MARK: Asking

/// A question at the bottom of the page, and its answer above it in the same object. The field says where the question goes.
struct AskDock: View {
    /// Nil asks across every meeting.
    let meeting: UUID?
    let hint: String
    let pointer: Pointer?
    @Environment(WindowModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isShort) private var isShort
    @State private var question = ""
    @State private var answerHeight: CGFloat = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        Docked(meeting: meeting) {
            VStack(spacing: 0) {
                if let answer = model.answer {
                    reply(answer)
                    Hairline()
                }
                Group { if let step = model.writerNeeds { blocked(step) } else { field } }.held()
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.tick, value: model.answer?.question)
        .onExitCommand { model.answer = nil; isFocused = false }
    }

    private var field: some View {
        HStack(spacing: 12) {
            HintedField(hint: hint, text: $question)
                .focused($isFocused)
                .onSubmit(send)
            if let writer = model.writer { Text(writer.goes).type(.small).foregroundStyle(Palette.dim).fixedSize() }
            if !question.isEmpty {
                Button("Ask", action: send).buttonStyle(.smallBone)
            }
        }
        .padding(.leading, 20).padding(.trailing, question.isEmpty ? 20 : 9)
        .frame(minHeight: 48)
        .padding(.vertical, 2)
        // The whole bar is the field, not just its words.
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
    }

    private func blocked(_ step: String) -> some View {
        Beside {
            TwoLines(first: model.writer.map { "\($0.info.name) can’t answer yet." } ?? "No AI is chosen to answer.", then: step)
        } buttons: {
            OtherAI(title: "Who answers") { model.write(with: $0) }
        }
        .padding(.leading, 20).padding(.trailing, 9).padding(.vertical, 11)
    }

    private func send() {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return }
        model.actions.ask(meeting, asked)
        question = ""
    }

    /// The tallest an answer gets before it scrolls.
    private var most: CGFloat { isShort ? 200 : 260 }

    private func reply(_ answer: WindowModel.Answer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(answer.question).type(.label).foregroundStyle(Palette.dim).lineLimit(2)
                Spacer(minLength: 12)
                Button { model.answer = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.icon)
                    .accessibilityLabel("Close the answer")
            }
            if let failure = answer.failure {
                Beside {
                    Text(failure.settled).type(.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                } buttons: {
                    let isStuck = model.isStuck(failure)
                    let again = Button("Ask again") { model.actions.ask(meeting, answer.question) }
                    let other = OtherAI(title: "Ask again with", dress: isStuck ? .edged : .bare) { model.write(with: $0); model.actions.ask(meeting, answer.question) }
                    if isStuck { again.buttonStyle(.bare); other } else { other; again.buttonStyle(.edged) }
                }
            } else if answer.text.isEmpty {
                HStack(spacing: 12) {
                    VoiceBars(showing: .working)
                    Text(meeting == nil ? "Reading your meetings" : "Reading the transcript").type(.body).foregroundStyle(Palette.dim)
                }
            } else {
                ScrollView {
                    said(answer)
                        .padding(.leading, 20).padding(.trailing, 12).padding(.bottom, answerHeight > most ? 12 : 0)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { answerHeight = $0 }
                }
                .frame(height: min(answerHeight, most))
                .scrollBounceBehavior(.basedOnSize)
                .overlay(alignment: .bottom) { if answerHeight > most { EdgeFade(surface: Palette.card, edge: .bottom, height: 24) } }
                .padding(.leading, -20).padding(.trailing, -12)
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.top, 10).padding(.bottom, 16)
        .transition(.opacity)
    }

    @ViewBuilder private func said(_ answer: WindowModel.Answer) -> some View {
        let page = NotePage(notes: answer.text, jotted: "", isGrowing: answer.isWriting)
        if answer.sources.isEmpty {
            NoteLines(page: page, pointer: pointer) { model.showsTranscript = true }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(page.lines) { line in CitedLine(line: line, sources: answer.sources).padding(.top, line.id > 0 ? 8 : 0) }
            }
        }
    }
}

/// A point in an answer that came from more than one meeting, with the meeting it came from under it.
private struct CitedLine: View {
    let line: NoteLine
    let sources: [UUID: WindowModel.Source]
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    private struct Cited: Identifiable { var id: UUID; var source: WindowModel.Source }

    /// Each meeting once, at the first thing that was said.
    private var cited: [Cited] {
        var seen: Set<UUID> = []
        return line.sources.compactMap { id in sources[id].flatMap { seen.insert($0.meetingID).inserted ? Cited(id: id, source: $0) : nil } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoteLineView(line: line).textSelection(.enabled)
            ForEach(cited) { cite in
                Button {
                    model.actions.open(Hit(place: .line(meeting: cite.source.meetingID, line: cite.id), title: cite.source.title, excerpt: line.plain, date: cite.source.date))
                } label: {
                    HStack(spacing: 6) {
                        Text("\(cite.source.title), \(Say.day(cite.source.date, now: model.now).midSentence)").lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.system(size: 9 * scale, weight: .semibold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(CiteStyle())
                .padding(.leading, line.kind.isListed ? 22 * scale : 0)
                .accessibilityHint("Opens the meeting where it was said")
            }
        }
    }

    /// Small words that light up. A long meeting name is cut in the middle instead of pushing the page wider.
    private struct CiteStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

        private struct Face: View {
            let configuration: Configuration
            @State private var isOver = false

            var body: some View {
                configuration.label.type(.small).foregroundStyle(isOver ? Palette.ink : Palette.dim)
                    .padding(.vertical, 4)
                    .contentShape(.rect)
                    .focusRing(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .onHover { isOver = $0 }
            }
        }
    }
}
