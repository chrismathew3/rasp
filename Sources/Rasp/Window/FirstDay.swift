import PillCore
import Press
import SwiftUI

/// The first time it opens: what it does, the few things that needs, then a place to try it. One of those leads at a time.
struct FirstDay: View {
    @Environment(WindowModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCompact) private var isCompact

    private var talking: [WindowModel.Step] { model.steps.filter { !$0.isForMeetings } }
    private var meetings: [WindowModel.Step] { model.steps.filter(\.isForMeetings) }
    /// The first thing still waiting for the person. A download looks after itself.
    private var next: WindowModel.Step.Kind? {
        talking.first { if case .downloading = $0.state { false } else { $0.state != .done } }?.kind
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            if model.canDictate { TryIt().padding(.top, 26) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(talking) { StepRow(step: $0, isNext: $0.kind == next) }
                if model.rival != nil { RivalRow(isNext: next == nil && !model.hasDictated) }
            }
            .padding(.top, isCompact ? 18 : 26)
            // Nothing to offer until they've been checked, which takes a moment.
            if !meetings.isEmpty { VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    SectionName("For meetings, if you want them")
                    Spacer(minLength: 12)
                    // Once it works this moves up beside Done.
                    if !model.hasDictated { Button("Record now") { model.actions.record(nil) }.buttonStyle(.bare).padding(.trailing, -10) }
                }
                .frame(minHeight: 30)
                ForEach(meetings) { StepRow(step: $0, isNext: false) }
            }
            .padding(.top, 30) }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.room, value: model.steps)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.room, value: model.hasDictated)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : Motion.room, value: model.rival)
    }

    @ViewBuilder private var hero: some View {
        if model.hasDictated {
            Hero("It works.", "Hold fn in any app and talk.") {
                Button("Done") { model.actions.finishSetup() }.buttonStyle(.bone)
                Button("Record now") { model.actions.record(nil) }.buttonStyle(.bare)
            }
        } else {
            Hero("Hold fn and talk.", model.canDictate ? "Try it here." : "Let go, and it’s typed.")
        }
    }
}

extension WindowModel {
    /// Everything talking needs is in place.
    var canDictate: Bool { hasDictated || (!steps.isEmpty && steps.allSatisfy { $0.isForMeetings || $0.state == .done }) }
}

/// A real field, so what's said lands here the way it will everywhere else.
private struct TryIt: View {
    @Environment(\.textScale) private var scale
    @State private var words = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if words.isEmpty {
                Text(isFocused ? "Hold fn, say anything, then let go." : "Click here, then hold fn and say anything.")
                    .type(.reading).foregroundStyle(Palette.dim).allowsHitTesting(false).accessibilityHidden(true)
            }
            TextField("", text: $words, axis: .vertical)
                .textFieldStyle(.plain).type(.reading).foregroundStyle(Palette.ink).tint(Palette.platinum)
                .lineLimit(3 ... 6)
                .focused($isFocused).focusEffectDisabled()
                .accessibilityLabel("A place to try dictating")
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .edge(RoundedRectangle(cornerRadius: 18, style: .continuous), isFocused ? Palette.dim : Shade.edge)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .task { isFocused = true }
        .transition(.opacity)
    }
}

/// One thing to allow or fetch: a ring that fills while it downloads and turns into a tick.
struct StepRow: View {
    let step: WindowModel.Step
    let isNext: Bool
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    private var isDone: Bool { step.state == .done }
    /// Why the download stopped, until it's running again.
    private var problem: String? { step.kind == .speech && step.state == .todo ? model.downloadProblem : nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            StepSign(state: step.state).frame(width: 30 * scale, alignment: .leading)
            Beside(least: 260, below: .leading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).type(.name).foregroundStyle(isDone ? Palette.dim : Palette.ink)
                    if let problem { Text(problem.settled).type(.small).foregroundStyle(Palette.ink) } else if !isDone { Text(purpose.settled).type(.small).foregroundStyle(Palette.dim) }
                }
                .fixedSize(horizontal: false, vertical: true)
            } buttons: {
                button
            }
        }
        .padding(.vertical, isDone ? 5 : 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityValue(isDone ? "Done" : "Not done yet")
    }

    @ViewBuilder private var button: some View {
        switch step.state {
        case .done: EmptyView()
        case .downloading(let done): Text("\(Int(done * 100))%").type(.elapsed).foregroundStyle(Palette.ink).accessibilityLabel("\(Int(done * 100)) percent")
        case .waiting: dressed("Open System Settings")
        case .todo:
            switch step.kind {
            case .speech: dressed(problem != nil ? "Try again" : "Download")
            case .calendar: dressed("Connect")
            case .google: dressed("Add Google")
            case .microphone, .keys, .callSound: dressed("Allow")
            }
        }
    }

    @ViewBuilder private func dressed(_ words: String) -> some View {
        let button = Button(words) { model.actions.takeStep(step.kind) }.accessibilityLabel("\(words), \(name)")
        if isNext { button.buttonStyle(.smallBone) } else { button.buttonStyle(.edged) }
    }

    /// The names macOS uses, because those are what it asks about and what its settings are called.
    private var name: String {
        switch step.kind {
        case .microphone: "Microphone"
        case .keys: "Accessibility"
        case .speech: "Speech model"
        case .callSound: "Sound from calls"
        case .calendar: "Calendar"
        case .google: "Google Calendar"
        }
    }

    private var purpose: String {
        if step.state == .waiting, step.kind == .google { return SignIn.steps }
        if step.state == .waiting { return "Switch on \(Brand.name) under \(switchName) in System Settings." }
        return switch step.kind {
        case .microphone: "So it can hear you. It only listens while you hold fn or record."
        case .keys: "So it notices when you hold fn, and can type for you."
        case .speech: "Turns your voice into text on this Mac.\(size.map { " " + $0.sentenceStart + "." } ?? "")"
        case .callSound: "So the other side of a call is in your notes too."
        case .calendar: "So your next meeting is here, ready to join and record."
        case .google: "Not on this Mac yet. Sign in once and your meetings are here."
        }
    }

    private var switchName: String {
        switch step.kind {
        case .microphone: "Microphone"
        case .keys: "Accessibility"
        case .callSound: "Screen & System Audio Recording"
        case .calendar: "Calendars"
        case .speech, .google: ""
        }
    }

    private var size: String? { model.transcribers.first { $0.id == model.transcriberID }?.downloadSize }
}

private struct StepSign: View {
    let state: WindowModel.Step.State
    @Environment(\.textScale) private var scale

    var body: some View {
        ZStack {
            switch state {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 11.5 * scale, weight: .bold)).foregroundStyle(Palette.dim)
            case .downloading(let done):
                Circle().inset(by: 0.75).stroke(Palette.faint, lineWidth: 1.5)
                Circle().inset(by: 0.75).trim(from: 0, to: max(0.03, done)).stroke(Palette.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90))
            case .todo, .waiting:
                Circle().inset(by: 0.75).stroke(Palette.quiet, lineWidth: 1.5)
            }
        }
        .frame(width: 15 * scale, height: 15 * scale)
        .alignmentGuide(.firstTextBaseline) { [scale] in $0[.bottom] - 2.5 * scale }
        .accessibilityHidden(true)
    }
}

// MARK: Two apps, one key

/// Another app that also answers fn, and the button that ends the argument. The same words wherever it's said.
struct Rival {
    let name: String
    var line: String { "Quit \(name) so only one app answers fn." }
    var notice: Toast { Toast(title: "\(name) answers fn too", detail: "One press starts both apps. Quit \(name), or pick another key in its settings.") }
}

extension WindowModel {
    var otherApp: Rival? { rival.map(Rival.init) }
}

struct QuitRival: View {
    let rival: Rival
    var isMain = false
    @Environment(WindowModel.self) private var model

    var body: some View {
        let button = Button("Quit it") { model.actions.quitRival() }.accessibilityLabel("Quit \(rival.name)")
        if isMain { button.buttonStyle(.smallBone) } else { button.buttonStyle(.edged) }
    }
}

/// It sits in the checklist, because until it's gone holding fn does two things at once.
private struct RivalRow: View {
    let isNext: Bool
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    var body: some View {
        if let rival = model.otherApp {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                StepSign(state: .todo).frame(width: 30 * scale, alignment: .leading)
                Beside(least: 260, below: .leading) {
                    Text(rival.line).type(.name).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                } buttons: {
                    QuitRival(rival: rival, isMain: isNext)
                }
            }
            .padding(.vertical, 10)
            .transition(.opacity)
        }
    }
}
