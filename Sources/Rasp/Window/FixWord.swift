import PillCore
import Press
import SwiftUI

/// Putting a mistake right where it's noticed: click the wrong word, type the right one, press Return.
struct FixWord: View {
    let text: String
    let spot: WindowModel.Fixed.Spot
    var role: TextRole = .body
    /// Room kept clear beside the words, so they stay where they were read.
    var side: CGFloat = 0
    let done: () -> Void
    @Environment(\.textScale) private var scale
    @State private var words: [Word] = []
    @State private var picked: ClosedRange<Int>?
    @State private var wrong = ""
    @State private var right = ""
    @FocusState private var focus: FixFields.Part?
    /// For scrolling to the part you type in, when the words over it are taller than what's in view.
    static let fields = "fields"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The same width and the same breaks as before, so no word moves from where it was read.
            WordFlow(leading: role.leading * role.size * scale) {
                ForEach(words) { word in
                    Button { pick(word.id) } label: { Text(word.whole) }
                        .buttonStyle(PickStyle(word: word, role: role, isPicked: holds(word.id), isNextPicked: holds(word.id) && holds(word.id + 1)))
                        .layoutValue(key: WordFlow.After.self, value: word.after)
                }
            }
            .padding(.trailing, side)
            FixFields(wrong: $wrong, right: $right, focus: $focus, spot: spot, first: "Click the wrong word. If it’s two words, click both.", done: done).id(Self.fields)
        }
        .onAppear { words = Word.words(in: text.settled) }
        .onChange(of: wrong) { if wrong != picked.map(phrase) ?? "" { picked = place(of: wrong.trimmed) } }
    }

    private func holds(_ index: Int) -> Bool { picked?.contains(index) == true }

    /// The picked words as they were typed, without what follows the last one.
    private func phrase(_ range: ClosedRange<Int>) -> String {
        (range.map { words[$0].text + ($0 == range.upperBound ? "" : words[$0].gap) }).joined().spaced
    }

    /// Where words that were typed stand in the text, so they light up as if they'd been clicked.
    private func place(of wrong: String) -> ClosedRange<Int>? {
        guard !wrong.isEmpty else { return nil }
        for start in words.indices {
            for end in start ..< min(start + 4, words.count) where phrase(start ... end).isSame(as: wrong) { return start ... end }
        }
        return nil
    }

    /// A neighbour joins what's picked, and anything else starts over.
    private func pick(_ index: Int) {
        if picked == index ... index {
            picked = nil
        } else if let now = picked, index == now.upperBound + 1, words[now.upperBound].isJoined {
            picked = now.lowerBound ... index
        } else if let now = picked, index == now.lowerBound - 1, words[index].isJoined {
            picked = index ... now.upperBound
        } else {
            picked = index ... index
        }
        wrong = picked.map(phrase) ?? ""
        focus = picked == nil ? .wrong : .right
    }
}

/// The wrong word and the right one. On its own, it fixes a word anywhere in a meeting without finding it first.
struct FixFields: View {
    enum Part { case wrong, right }
    @Binding var wrong: String
    @Binding var right: String
    let focus: FocusState<Part?>.Binding
    let spot: WindowModel.Fixed.Spot
    /// What to do before anything is typed.
    let first: String
    let done: () -> Void
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale
    @State private var width: CGFloat = 0

    private var isReady: Bool { !wrong.trimmed.isEmpty && !right.trimmed.isEmpty && wrong.trimmed != right.trimmed }

    var body: some View {
        // Both hints in full and both buttons, or one field under the other.
        let isStacked = width > 0 && width < 255 * scale + 128
        VStack(alignment: .leading, spacing: 10) {
            next
            let fields = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            fields {
                HintedField(hint: "Wrong word", text: $wrong)
                    .focused(focus, equals: .wrong)
                    .modifier(BoxedField(isFocused: focus.wrappedValue == .wrong))
                    .onSubmit { if !wrong.trimmed.isEmpty { focus.wrappedValue = .right } }
                HintedField(hint: "Right spelling", text: $right)
                    .focused(focus, equals: .right)
                    .modifier(BoxedField(isFocused: focus.wrappedValue == .right))
                    .onSubmit(save)
                HStack(spacing: 2) {
                    Button("Save", action: save).buttonStyle(.edged).disabled(!isReady)
                    Button("Cancel", action: done).buttonStyle(.quiet)
                }
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onExitCommand(perform: done)
        // A moment later, because a field can't take the keys until it's in the window.
        .task { focus.wrappedValue = .wrong }
    }

    /// What to do now, between the words and the fields. Always there, so nothing below it moves.
    private var next: some View {
        Text(isReady ? "From now on “\(wrong.trimmed)” is typed as \(right.trimmed)." : wrong.trimmed.isEmpty ? first : "Now type it the right way.")
            .type(.small).foregroundStyle(isReady ? Palette.ink : Palette.dim).fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        guard isReady else { focus.wrappedValue = wrong.trimmed.isEmpty ? .wrong : .right; return }
        model.actions.fixWord(wrong.trimmed, right.trimmed, spot)
        done()
    }
}

/// One word, with the signs and the space around it.
private struct Word: Identifiable, Equatable {
    var id: Int
    var before = "", text: String
    /// Everything up to the next word.
    var gap = ""

    var after: WordFlow.Break {
        let lines = gap.filter(\.isNewline).count
        return lines > 0 ? .line(lines) : gap.contains("\u{A0}") || (gap.isEmpty && !text.isEmpty) ? .never : .maybe
    }

    /// Whether only a space or a hyphen stands before the next word.
    var isJoined: Bool { gap.allSatisfy { " \u{A0}-".contains($0) } }
    /// Ordinary spaces at the end of a text aren't measured, so they're drawn as the kind that are.
    var whole: String { before + text + gap.filter { !$0.isNewline }.replacingOccurrences(of: " ", with: "\u{A0}") }

    static func words(in text: String) -> [Word] {
        var words: [Word] = [], end = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, range, _, _ in
            let gap = text[end ..< range.lowerBound]
            // An opening bracket or quote belongs to the word after it.
            let split = gap.lastIndex(where: \.isWhitespace).map { gap.index(after: $0) } ?? (words.isEmpty ? gap.startIndex : gap.endIndex)
            if !words.isEmpty { words[words.count - 1].gap = String(gap[..<split]) }
            words.append(Word(id: words.count, before: String(gap[split...]), text: word ?? ""))
            end = range.upperBound
        }
        if !words.isEmpty { words[words.count - 1].gap = String(text[end...]) }
        return words
    }
}

private struct PickStyle: ButtonStyle {
    let word: Word
    let role: TextRole
    let isPicked, isNextPicked: Bool

    func makeBody(configuration _: Configuration) -> some View { Face(style: self) }

    private struct Face: View {
        let style: PickStyle
        @State private var isOver = false

        var body: some View {
            Text(words).type(style.role).fixedSize()
                // Over the seam between two words, which fall on parts of a pixel.
                .background(alignment: .trailing) { if style.isNextPicked { Rectangle().fill(Palette.ink).frame(width: 2).padding(.vertical, 1).offset(x: 1) } }
                .contentShape(.rect)
                .focusRing(RoundedRectangle(cornerRadius: 4, style: .continuous).inset(by: 2))
                .onHover { isOver = $0 }
                .accessibilityElement()
                .accessibilityLabel(style.word.text)
                .accessibilityAddTraits(style.isPicked ? [.isButton, .isSelected] : .isButton)
        }

        private var words: AttributedString {
            var word = AttributedString(style.word.text), rest = AttributedString(String(style.word.whole.dropFirst(style.word.before.count + style.word.text.count)))
            var before = AttributedString(style.word.before)
            before.foregroundColor = Shade.written
            word.foregroundColor = style.isPicked ? Palette.paper : isOver ? Palette.ink : Shade.written
            rest.foregroundColor = style.isNextPicked ? Palette.paper : Shade.written
            if style.isPicked { word.backgroundColor = Palette.ink } else if isOver { word.backgroundColor = Shade.chosen }
            // The space between two picked words belongs to them.
            if style.isNextPicked { rest.backgroundColor = Palette.ink }
            return before + word + rest
        }
    }
}

/// Words set one after another, breaking where text would.
private struct WordFlow: Layout {
    enum Break: Equatable { case maybe, never, line(Int) }
    struct After: LayoutValueKey { static let defaultValue = Break.maybe }
    let leading: CGFloat

    func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let width = proposal.width ?? .infinity
        let spots = spots(width, subviews, cache)
        return CGSize(width: width.isFinite ? width : (spots.map(\.x).max() ?? 0), height: (spots.last?.y ?? 0) + (cache.last?.height ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        for (index, spot) in spots(bounds.width, subviews, cache).enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + spot.x, y: bounds.minY + spot.y), proposal: .unspecified)
        }
    }

    private func spots(_ width: CGFloat, _ subviews: Subviews, _ sizes: [CGSize]) -> [CGPoint] {
        var spots: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0
        for index in subviews.indices {
            // Words held together move to the next line together.
            var run = sizes[index].width, last = index
            while subviews[last][After.self] == .never, last + 1 < subviews.count { last += 1; run += sizes[last].width }
            // The space at the end of a line hangs over its edge.
            if x > 0, x + run - 4 > width, index == 0 || subviews[index - 1][After.self] != .never { x = 0; y += sizes[index].height + leading }
            spots.append(CGPoint(x: x, y: y))
            x += sizes[index].width
            if case .line(let count) = subviews[index][After.self] { x = 0; y += (sizes[index].height + leading) * CGFloat(count) }
        }
        return spots
    }
}
