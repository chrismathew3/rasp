import PillCore
import Press
import SwiftUI

/// What just happened, and how to take it back. It floats where the docks do, for as long as it can still be undone.
struct Notice<Buttons: View>: View {
    let first: String
    var then: String?
    var isQuote = false
    @ViewBuilder var buttons: Buttons

    var body: some View {
        DockShell {
            Beside {
                TwoLines(first: first, then: then, isQuote: isQuote)
            } buttons: {
                buttons
            }
            .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 11)
        }
        .transition(.opacity)
        .onAppear { AccessibilityNotification.Announcement([first, then].compactMap(\.self).joined(separator: " ")).post() }
    }
}

/// Long enough to decide, then out of the way. It waits while the pointer is on it, and stays longer for someone listening.
private struct Passing: ViewModifier {
    /// Nil keeps it there.
    let seconds: Int?
    let clear: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var isSpoken
    @State private var isOver = false

    func body(content: Content) -> some View {
        let patience = isOver ? nil : seconds.map { isSpoken ? 60 : $0 }
        content.onHover { isOver = $0 }
            .task(id: patience) {
                guard let patience else { return }
                try? await Task.sleep(for: .seconds(patience))
                if !Task.isCancelled { clear() }
            }
    }
}

/// The same button everywhere: outlined when it's the only one.
private struct UndoButton: View {
    var isAlone = true
    let undo: () -> Void

    var body: some View { Button("Undo", action: undo).buttonStyle(PlainStyle(dress: isAlone ? .edged : .bare)).help("⌘Z") }
}

extension WindowModel {
    /// Takes a word or a snippet out, and keeps it at hand in case that was a slip.
    func remove(_ terms: [Term]) {
        terms.forEach { actions.deleteTerm($0.id) }
        removed = terms
        // The field you were in lets go, so ⌘Z is about this.
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func putBack() {
        // Oldest last, because each one goes to the front.
        removed.reversed().forEach(actions.save)
        removed = []
    }

    /// The newest thing with an Undo on screen.
    private var undoOnScreen: Undoable? {
        undoable.last { kind in
            switch kind {
            case .deletion: place == .dictations
            case .removal: place == .words
            case .fix:
                switch fixed?.spot {
                case .dictation: place == .dictations
                case .meeting(let id): place == .meeting(id)
                case nil: false
                }
            }
        }
    }

    var canUndo: Bool { undoOnScreen != nil }

    /// Does what the Undo on screen does. False when there isn't one.
    func undoLatest() -> Bool {
        switch undoOnScreen {
        case .deletion: actions.undoDelete()
        case .fix: actions.undoFix()
        case .removal: putBack()
        case nil: return false
        }
        return true
    }
}

/// A word was put right here. This says where else it's wrong.
struct FixedNotice: View {
    let fixed: WindowModel.Fixed
    @Environment(WindowModel.self) private var model

    var body: some View {
        let hasMore = (fixed.elsewhere ?? 0) > 0 && !fixed.isEverywhere
        Notice(first: "Fixed. From now on it types \(fixed.right).", then: elsewhere) {
            UndoButton(isAlone: !hasMore) { model.actions.undoFix() }
            if hasMore { Button("Fix those too") { model.actions.fixEverywhere() }.buttonStyle(.edged) }
        }
        // It stays while the others are still being counted.
        .modifier(Passing(seconds: fixed.elsewhere == nil ? nil : hasMore ? 25 : 10) { if model.fixed == fixed { model.fixed = nil } })
    }

    private var elsewhere: String {
        if fixed.isEverywhere { return "Every “\(fixed.wrong)” is now \(fixed.right)." }
        return switch fixed.elsewhere {
        case nil: "Looking for “\(fixed.wrong)” everywhere else."
        case 0?: "“\(fixed.wrong)” isn’t anywhere else."
        case 1?: "1\u{A0}other place still says “\(fixed.wrong)”."
        case let count?: "\(count.formatted())\u{A0}other places still say “\(fixed.wrong)”."
        }
    }
}

/// What floats over the dictations: a deletion that can come back, or a word that was fixed.
struct DictationNotices: View {
    @Environment(WindowModel.self) private var model

    var body: some View {
        // Always here, so the list knows when nothing covers it.
        VStack(spacing: 8) {
            if model.deletedDictation != nil || isFixed {
                Docked(isBare: true) {
                    VStack(spacing: 8) {
                        if isFixed, let fixed = model.fixed { FixedNotice(fixed: fixed) }
                        if let gone = model.deletedDictation {
                            Notice(first: "Deleted", then: String(gone.text.prefix(200)).replacingOccurrences(of: "\n", with: " "), isQuote: true) {
                                UndoButton { model.actions.undoDelete() }
                            }
                        }
                    }
                }
                .held()
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.deletedDictation)
        .animation(.easeOut(duration: 0.18), value: model.fixed)
    }

    private var isFixed: Bool { if case .dictation? = model.fixed?.spot { true } else { false } }
}

/// What floats over Words: something taken out that can come back.
struct WordNotices: View {
    @Environment(WindowModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if let gone = model.removed.first {
                Docked(isBare: true) {
                    Notice(first: "Removed", then: gone.kind == .snippet ? gone.said : gone.written, isQuote: true) { UndoButton { model.putBack() } }
                        .modifier(Passing(seconds: 10) { model.removed = [] })
                        .id(model.removed)
                }
                .held()
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.removed)
        // Only while you're here, so coming back never offers something long gone.
        .onDisappear { model.removed = [] }
    }
}

/// What a meeting's dock can have over it: a way back into a recording stopped too soon, and a word that was fixed.
struct MeetingNotices: View {
    let id: UUID
    @Environment(WindowModel.self) private var model

    var body: some View {
        Group { lines }.held()
    }

    @ViewBuilder private var lines: some View {
        if model.justStopped == id, model.live == nil {
            HStack(spacing: 12) {
                Text("The recording has stopped.").type(.small).foregroundStyle(Shade.written).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Keep recording") { model.actions.keepRecording(id) }.buttonStyle(.edged)
            }
            .padding(.leading, 20).padding(.trailing, 10)
            .transition(.opacity)
        }
        if let fixed = model.fixed, fixed.spot == .meeting(id) { FixedNotice(fixed: fixed) }
    }
}
