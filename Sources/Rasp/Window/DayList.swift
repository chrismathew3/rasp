import PillCore
import Press
import SwiftUI

/// A long list grouped by day, flattened so thousands of rows cost no more than the ones on screen.
enum DayRow<Item: Identifiable & Hashable>: Identifiable, Hashable where Item.ID == UUID {
    case day(String, Date)
    case item(Item)

    var id: DayRowID {
        switch self {
        case .day(_, let date): .day(date)
        case .item(let item): .item(item.id)
        }
    }

    /// `items` come newest first.
    static func rows(_ items: [Item], now: Date, date: (Item) -> Date) -> [Self] {
        let calendar = Calendar.current
        var rows: [Self] = []
        rows.reserveCapacity(items.count + items.count / 8)
        var start = Date.distantFuture, end = Date.distantFuture
        for item in items {
            let when = date(item)
            if when < start || when >= end {
                start = calendar.startOfDay(for: when)
                end = calendar.date(byAdding: .day, value: 1, to: start) ?? .distantFuture
                rows.append(.day(Say.day(when, now: now), start))
            }
            rows.append(.item(item))
        }
        return rows
    }
}

nonisolated enum DayRowID: Hashable, Sendable { case day(Date), item(UUID) }

/// The page both histories share: a title, then days. Arrow keys move, Return opens, ⌘C copies, Delete removes.
struct DayListPage<Item: Identifiable & Hashable, Head: View, Row: View>: View where Item.ID == UUID {
    let items: [Item]
    let place: WindowModel.Place
    let date: (Item) -> Date
    /// What floats over the end of the list. A chosen row stops above it.
    var bottom: CGFloat = 20
    /// The row being typed in. It's kept in view, and the arrow keys come back to the list when it's done.
    var editing: UUID?
    /// A row to go to and mark, such as one found by searching.
    var show: UUID?
    let open: (Item) -> Void
    var copy: ((Item) -> Void)?
    let delete: (Item) -> Void
    @ViewBuilder let head: Head
    @ViewBuilder let row: (Item, Bool) -> Row

    @Environment(WindowModel.self) private var model
    @Environment(\.isCompact) private var isCompact
    @State private var rows: [DayRow<Item>] = []
    @State private var cursor: UUID?
    @State private var scroll = ScrollPosition()
    @State private var isReturning = false
    /// Going to a row from somewhere else puts it in the middle. Moving to one by keyboard only brings it into view.
    @State private var isJumping = false
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                head.padding(.top, isCompact ? 20 : 40).id("head")
                ForEach(rows) { entry in
                    Group {
                        switch entry {
                        case .day(let name, let start):
                            SectionName(name).padding(.top, start == firstDay ? 28 : 36).padding(.bottom, 8)
                        case .item(let item):
                            row(item, isFocused && cursor == item.id)
                                .onAppear { if item.id == items.last?.id { model.actions.reachedEnd(place) } }
                        }
                    }
                    .frame(maxWidth: Measure.column, alignment: .leading)
                }
            }
            .scrollTargetLayout()
            .frame(maxWidth: Measure.column)
            .padding(.horizontal, isCompact ? 32 : 48)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 52)
        }
        .contentMargins(.bottom, bottom, for: .scrollContent)
        .scrollPosition($scroll, anchor: isJumping ? .center : nil)
        .underStrip()
        // Beside the rows, not around them: a control inside a focused view thinks it has the focus itself.
        .background { Color.clear.focusable().focused($isFocused).focusEffectDisabled().accessibilityHidden(true) }
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            guard isFocused else { return .ignored }
            move(press.key == .downArrow ? 1 : -1)
            return .handled
        }
        .onKeyPress(.return) { act { open($0) } }
        // The Delete key on a Mac sends the last of these, which isn't what `.delete` stands for.
        .onKeyPress(keys: [.delete, .deleteForward, "\u{7F}"]) { _ in
            act(delete)
        }
        .onCopyCommand {
            guard let copy, let item = chosen else { return [] }
            copy(item)
            return []
        }
        .onAppear { isFocused = true }
        .onChange(of: isFocused) { _, now in
            // Coming back with Tab shows where you are. Opening the page doesn't, so nothing is lit that you didn't ask for.
            if now, isReturning, cursor == nil { cursor = items.first?.id }
            isReturning = true
        }
        .onChange(of: editing) { _, now in
            guard let now else { return }
            // Once the row has grown.
            Task { scroll.scrollTo(id: DayRowID.item(now)) }
        }
        .onChange(of: model.isSearching || editing != nil) { _, now in
            if !now { isReturning = false; isFocused = true }
        }
        .onChange(of: show, initial: true) { _, id in
            guard let id else { return }
            cursor = id
            isJumping = true
            Task {
                // More than once, because the first is measured from guesses about rows that haven't been drawn yet.
                for pause in [30, 100, 250, 0] {
                    scroll.scrollTo(id: DayRowID.item(id), anchor: .center)
                    try? await Task.sleep(for: .milliseconds(pause))
                }
                isJumping = false
                isReturning = false
                isFocused = true
            }
        }
        .onChange(of: items, initial: true) { was, items in
            // What was chosen is gone, so its neighbour takes its place and the arrow keys carry on from there.
            if let cursor, !items.contains(where: { $0.id == cursor }) {
                let index = was.firstIndex { $0.id == cursor } ?? 0
                self.cursor = items.isEmpty ? nil : items[min(index, items.count - 1)].id
            }
            rows = DayRow.rows(items, now: model.now, date: date)
        }
    }

    private var firstDay: Date? {
        if case .day(_, let start)? = rows.first { start } else { nil }
    }

    private var chosen: Item? { cursor.flatMap { id in items.first { $0.id == id } } }

    /// Only while the list has the keys. Delete in a field on the page must never delete a row.
    private func act(_ run: (Item) -> Void) -> KeyPress.Result {
        guard isFocused, let chosen else { return .ignored }
        run(chosen)
        return .handled
    }

    /// Instant, because it's held down.
    private func move(_ step: Int) {
        guard !items.isEmpty else { return }
        let index = cursor.flatMap { id in items.firstIndex { $0.id == id } }
        let next = index.map { min(max($0 + step, 0), items.count - 1) } ?? 0
        cursor = items[next].id
        // The first row brings the title back with it.
        if next == 0 { scroll.scrollTo(edge: .top) } else { scroll.scrollTo(id: DayRowID.item(items[next].id)) }
    }
}
