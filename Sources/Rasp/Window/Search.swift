import PillCore
import Press
import SwiftUI

/// ⌘K. Any word ever said, in a meeting or a dictation. The words come first, where they're from second.
struct SearchPanel: View {
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale
    @State private var chosen = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .top) {
            Palette.paper.opacity(0.82).contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
            VStack(spacing: 0) {
                HintedField(hint: "Search everything you’ve said or heard", text: $model.query, role: TextRole(size: 18))
                    .focused($isFocused)
                    .padding(.horizontal, 22).frame(height: 58 * scale)
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onSubmit(open)
                if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Hairline()
                    if model.hits.isEmpty { nothing } else { results }
                }
            }
            .frame(maxWidth: 620)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .edge(RoundedRectangle(cornerRadius: 20, style: .continuous), Shade.edge)
            .padding(.horizontal, 32).padding(.top, 104).padding(.bottom, 40)
        }
        .onExitCommand(perform: close)
        .onAppear { isFocused = true }
        .onChange(of: model.query) { _, words in
            chosen = 0
            model.actions.search(words)
        }
        .accessibilityAddTraits(.isModal)
    }

    private var results: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                        HitRow(hit: hit, isChosen: index == chosen) { chosen = index; open() }
                            .id(index)
                    }
                }
                .padding(8)
            }
            .scrollEdgeEffectHidden()
            .frame(maxHeight: 440)
            .fixedSize(horizontal: false, vertical: model.hits.count < 6)
            .onChange(of: chosen) { reader.scrollTo(chosen) }
        }
    }

    private var nothing: some View {
        Text("Nobody has said “\(model.query.trimmingCharacters(in: .whitespaces))” yet.")
            .type(.body).foregroundStyle(Palette.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.vertical, 20)
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard !model.hits.isEmpty else { return .ignored }
        chosen = min(max(chosen + step, 0), model.hits.count - 1)
        return .handled
    }

    private func open() {
        guard model.hits.indices.contains(chosen) else { return }
        let hit = model.hits[chosen]
        close()
        model.actions.open(hit)
    }

    private func close() {
        model.isSearching = false
        model.query = ""
    }
}

private struct HitRow: View {
    let hit: Hit
    let isChosen: Bool
    let open: () -> Void
    @Environment(WindowModel.self) private var model
    @State private var isOver = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                Text(words).type(.body).fixedSize(horizontal: false, vertical: true)
                Text("\(hit.title), \(Say.day(hit.date, now: model.now).midSentence) at \(Say.clock(hit.date))").type(.small).foregroundStyle(isChosen ? Shade.written : Palette.dim).lineLimit(1)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isChosen ? Shade.chosen : isOver ? Shade.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .onHover { isOver = $0 }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// The match in full ink, its surroundings quieter.
    private var words: AttributedString {
        var all = AttributedString()
        for (index, piece) in hit.excerpt.components(separatedBy: "⟦").enumerated() {
            let halves = index == 0 ? ["", piece] : piece.components(separatedBy: "⟧")
            var match = AttributedString(halves[0]), rest = AttributedString(halves.dropFirst().joined().settledEnd)
            match.foregroundColor = Palette.ink
            match.inlinePresentationIntent = .stronglyEmphasized
            rest.foregroundColor = Shade.written
            all += match + rest
        }
        return all
    }
}
