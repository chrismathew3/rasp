import PillCore
import Press
import SwiftUI

struct WordsPage: View {
    @Environment(WindowModel.self) private var model
    @State private var words: [Spelled] = []
    @State private var snippets: [Term] = []
    @State private var width: CGFloat = 0
    @State private var covered: CGFloat = 0
    @Environment(\.textScale) private var scale

    var body: some View {
        PageColumn(bottom: max(72, covered)) {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageTitle("Words")
                heading("Names and spellings", "Add the right spelling, and what it types instead if it gets it wrong.").padding(.top, 32)
                NewPair(first: "Name or word", second: "What it types instead (optional)", isSecondOptional: true) { model.teach($0, insteadOf: $1.spellings) }
                ForEach(words) { WordRow(word: $0).id($0.id) }
                heading("Snippets", "Say the short thing and the long one is typed.").padding(.top, 52)
                NewPair(first: "When I say", second: "Type this") { model.actions.save(Term(kind: .snippet, said: $0, written: $1)) }
                ForEach(snippets) { SnippetRow(term: $0).id($0.id) }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            // Side by side, both halves need room for a few words.
            .environment(\.isStacked, width > 0 && width < 520 * scale)
        }
        .dock(covering: $covered) { WordNotices() }
        .onChange(of: model.terms, initial: true) {
            words = Spelled.words(model.terms)
            snippets = model.terms.filter { $0.kind == .snippet }.sorted { $0.said.localizedStandardCompare($1.said) == .orderedAscending }
        }
    }

    private func heading(_ name: String, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).type(.heading).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(key).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 16)
    }
}

private extension EnvironmentValues {
    /// The second half of a pair goes under the first, because the text is large for the room there is.
    @Entry var isStacked = false
}

/// Text you can change where it stands. It saves when you leave it or press Return.
private struct Editable: View {
    let value: String
    let hint: String
    let label: String
    var role: TextRole = .body
    var ink = Palette.ink
    /// Show the hint only while the row is being used.
    var isShy = false
    let save: (String) -> Void
    @Environment(\.isRowActive) private var isRowActive
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HintedField(hint: isShy && !isRowActive && !isFocused ? "" : hint, text: $draft, role: role, ink: ink, label: label, wraps: true)
            .focused($isFocused)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(isFocused ? Palette.card : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .edge(RoundedRectangle(cornerRadius: 7, style: .continuous), isFocused ? Palette.dim : .clear)
            .padding(.horizontal, -8)
            .onSubmit { isFocused = false }
            .onExitCommand { draft = value; isFocused = false }
            .onChange(of: value, initial: true) { draft = value }
            .onChange(of: isFocused) { _, now in
                let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !now, clean != value { save(clean) }
            }
    }
}

/// What every row on this page shares: a highlight, and a way to take it out.
private struct TermRow<Content: View>: View {
    let name: String
    /// One half under the other.
    let isStacked: Bool
    let remove: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.textScale) private var scale
    @State private var isOver = false

    var body: some View {
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 20))
        layout { content }
            .padding(.trailing, 40)
            .padding(.vertical, isStacked ? 5 : 0)
            .frame(maxWidth: .infinity, minHeight: 36 * scale, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.icon).tucked(unless: isOver, isSpoken: true)
                    .accessibilityLabel("Remove \(name)")
                    // On the first line, however many there are.
                    .padding(.top, (isStacked ? 8 : 3) * scale)
            }
            .contentShape(.rect)
            .background(isOver ? Shade.hover : .clear, in: RowShape())
            .onHover { isOver = $0 }
            .environment(\.isRowActive, isOver)
            .contextMenu { Button("Remove", role: .destructive, action: remove) }
    }
}

private struct WordRow: View {
    let word: Spelled
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale
    @Environment(\.isCompact) private var isCompact
    @Environment(\.isStacked) private var isStacked

    var body: some View {
        let wrong = word.wrong.joined(separator: ", ")
        // With nothing wrong yet there's only a hint, and that fits beside the name.
        let isStacked = isStacked && !wrong.isEmpty
        TermRow(name: word.written, isStacked: isStacked, remove: remove) {
            Editable(value: word.written, hint: "Name or word", label: "Right spelling", role: .name) { new in
                if new.isEmpty { remove() } else { model.teach(new, insteadOf: word.wrong, was: word.terms) }
            }
            .frame(width: isStacked ? nil : (isCompact ? 180 : 230) * scale)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if !wrong.isEmpty { Text("instead of").type(.small).foregroundStyle(Palette.dim).fixedSize().accessibilityHidden(true) }
                Editable(value: wrong, hint: self.isStacked ? "Instead of" : "Add what it types instead", label: "What it types instead, with commas between", role: .small, ink: Shade.written, isShy: true) { new in
                    model.teach(word.written, insteadOf: new.spellings, was: word.terms)
                }
            }
        }
    }

    private func remove() { model.remove(word.terms) }
}

private struct SnippetRow: View {
    let term: Term
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale
    @Environment(\.isCompact) private var isCompact
    @Environment(\.isStacked) private var isStacked

    var body: some View {
        TermRow(name: term.said, isStacked: isStacked, remove: { model.remove([term]) }) {
            Editable(value: term.said, hint: "When you say", label: "When you say", role: .name) { new in
                guard !new.isEmpty else { return model.remove([term]) }
                var next = term
                next.said = new
                model.actions.save(next)
            }
            .frame(width: isStacked ? nil : (isCompact ? 180 : 230) * scale)
            Editable(value: term.written, hint: "Type this", label: "Types", role: .small, ink: Shade.written) { new in
                guard !new.isEmpty else { return model.remove([term]) }
                var next = term
                next.written = new
                model.actions.save(next)
            }
        }
    }
}

/// Two fields that make one entry. Return goes from the first to the second, then adds it and starts again.
private struct NewPair: View {
    let first, second: String
    var isSecondOptional = false
    let add: (String, String) -> Void
    @Environment(\.isCompact) private var isCompact
    @Environment(\.textScale) private var scale
    @Environment(\.isStacked) private var isStacked
    @State private var one = ""
    @State private var two = ""
    @FocusState private var focus: Part?
    private enum Part { case one, two }

    var body: some View {
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HintedField(hint: first, text: $one)
                .focused($focus, equals: .one)
                .modifier(BoxedField(isFocused: focus == .one))
                .frame(width: isStacked ? nil : (isCompact ? 180 : 230) * scale)
                .onSubmit { if !one.trimmed.isEmpty { focus = .two } }
            HintedField(hint: second, text: $two)
                .focused($focus, equals: .two)
                .padding(.trailing, isReady ? 44 * scale : 0)
                .modifier(BoxedField(isFocused: focus == .two))
                .overlay(alignment: .trailing) { if isReady { Button("Add", action: finish).buttonStyle(.bare).padding(.trailing, 4) } }
                .onSubmit(finish)
        }
        .padding(.bottom, 12)
    }

    private var isReady: Bool { !one.trimmed.isEmpty && (isSecondOptional || !two.trimmed.isEmpty) }

    private func finish() {
        guard isReady else { focus = one.trimmed.isEmpty ? .one : .two; return }
        add(one.trimmed, two.trimmed)
        one = ""; two = ""
        focus = .one
    }
}
