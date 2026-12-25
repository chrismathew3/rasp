import PillCore
import Press
import SwiftUI

struct DictationsPage: View {
    @Environment(WindowModel.self) private var model
    @State private var opened: Set<UUID> = []
    @State private var fixing: UUID?
    @State private var covered: CGFloat = 0
    @Environment(\.textScale) private var scale

    var body: some View {
        DayListPage(items: model.dictations, place: .dictations, date: \.date, bottom: max(20, covered), editing: fixing, show: model.dictationToShow,
                    open: { toggle($0.id) }, copy: { model.actions.copy($0.text) }, delete: { model.actions.deleteDictation($0.id) }) {
            VStack(alignment: .leading, spacing: 28) {
                PageTitle("Dictations")
                if model.dictations.isEmpty {
                    if model.isLoading {
                        Waiting("Opening your library")
                    } else {
                        EmptyNote(first: "Hold fn and talk.", then: "Let go, and what you said is typed wherever your cursor is. It’s kept here too, so nothing you say gets lost.")
                    }
                }
            }
        } row: { dictation, isChosen in
            if fixing == dictation.id {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(Say.clock(dictation.date)).type(.clock).foregroundStyle(Palette.dim).frame(width: Measure.clock * scale, alignment: .leading)
                    FixWord(text: dictation.text, spot: .dictation(dictation.id), side: 76 * scale) { fixing = nil }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 11).padding(.bottom, 12)
                .background(Shade.hover, in: RowShape())
            } else {
                DictationRow(dictation: dictation, isOpen: opened.contains(dictation.id), isChosen: isChosen,
                             toggle: { toggle(dictation.id) }, fix: { fixing = dictation.id })
            }
        }
        .dock(covering: $covered) { DictationNotices() }
        // Opened, so the words that were searched for are never behind the last line shown.
        .onChange(of: model.dictationToShow, initial: true) { _, id in
            guard let id else { return }
            opened.insert(id)
            // Handed over to the list, which goes there and marks it.
            Task { if model.dictationToShow == id { model.dictationToShow = nil } }
        }
    }

    private func toggle(_ id: UUID) {
        if opened.remove(id) == nil { opened.insert(id) }
    }
}

private struct DictationRow: View {
    let dictation: PillCore.Dictation
    let isOpen: Bool
    let isChosen: Bool
    let toggle, fix: () -> Void
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale
    @State private var isOver = false
    @State private var copied = 0
    @State private var showsCopied = false

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(Say.clock(dictation.date)).type(.clock).foregroundStyle(Palette.dim).frame(width: Measure.clock * scale, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(dictation.text.settled).type(.body).foregroundStyle(Palette.ink)
                        .lineLimit(isOpen ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    if isOpen, dictation.heard != dictation.text {
                        Text("What you said").type(.label).foregroundStyle(Palette.dim).padding(.top, 8)
                        Text(dictation.heard).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    if hasLastLine { Text(dictation.app?.name ?? " ").type(.small).foregroundStyle(Palette.dim).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Room for Copy, so it never sits on the words.
                Color.clear.frame(width: 76 * scale, height: 1)
            }
            .padding(.vertical, 11)
        }
        .buttonStyle(RowStyle(isChosen: isChosen))
        .overlay(alignment: .topTrailing) {
            Button(showsCopied ? "Copied" : "Copy") {
                model.actions.copy(dictation.text)
                copied += 1
                showsCopied = true
            }
            .buttonStyle(.edged)
            .tucked(unless: isOver || isChosen || showsCopied)
            .padding(.top, 5)
        }
        .overlay(alignment: .bottomLeading) {
            // Beside the app's name, because a button can't sit inside the button that is the row.
            if hasLastLine {
                HStack(spacing: 2) {
                    if let app = dictation.app { Text(app.name).type(.small).lineLimit(1).hidden() }
                    Button("Fix a word", action: fix).buttonStyle(.quiet).tucked(unless: isOver || isChosen || isOpen).padding(.leading, dictation.app == nil ? -10 : 0)
                }
                .frame(height: 30 * scale)
                .padding(.leading, Measure.clock * scale).padding(.bottom, 4)
            }
        }
        .onHover { isOver = $0 }
        .task(id: copied) {
            guard copied > 0 else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { showsCopied = false }
        }
        .contextMenu {
            Button("Copy") { model.actions.copy(dictation.text) }
            Button("Fix a word", action: fix)
            Button("Delete", role: .destructive) { model.actions.deleteDictation(dictation.id) }
        }
        .accessibilityHint("Shows all of it")
        .accessibilityAction(named: "Copy") { model.actions.copy(dictation.text) }
        .accessibilityAction(named: "Fix a word", fix)
        .accessibilityAction(named: "Delete") { model.actions.deleteDictation(dictation.id) }
    }

    private var hasLastLine: Bool { dictation.app != nil || isOpen }
}
