import PillCore
import Press
import SwiftUI

/// The whole window: a slim list of places, and the one you're in.
struct MainWindow: View {
    let model: WindowModel

    var body: some View {
        // The window decides the layout. Measuring the page instead would let a page that's too wide call itself roomy.
        GeometryReader { window in
            let isCompact = window.size.width < Measure.roomy * (1 + (model.textScale - 1) * 0.6)
            HStack(spacing: 0) {
                Sidebar(isCompact: isCompact)
                place.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: window.size.width, height: window.size.height)
            .environment(\.isCompact, isCompact)
            .environment(\.isShort, window.size.height < Measure.tall)
        }
        // Opened and closed from the keyboard all day, so it doesn't animate.
        .overlay { if model.isSearching { SearchPanel() } }
        .background(Palette.paper)
        .ignoresSafeArea()
        .environment(model)
        .environment(\.textScale, model.textScale)
        .tint(Palette.steel)
        .toggleStyle(SwitchStyle())
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var place: some View {
        if let problem = model.libraryProblem, model.place != .settings {
            LibraryProblem(message: problem)
        } else {
            switch model.place {
            case .today: TodayPage()
            case .meetings: MeetingsPage()
            case .meeting(let id): MeetingPage(id: id).id(id)
            case .dictations: DictationsPage()
            case .words: WordsPage()
            case .settings: SettingsPage()
            }
        }
    }
}

private struct LibraryProblem: View {
    let message: String
    @Environment(WindowModel.self) private var model
    @Environment(\.isCompact) private var isCompact

    var body: some View {
        PageColumn {
            Hero("Your library didn’t open.", "Nothing has been deleted.", detail: message) {
                Button("Try again") { model.actions.retryLibrary() }.buttonStyle(.bone)
            }
            .padding(.top, isCompact ? 0 : 28)
        }
    }
}

private struct Sidebar: View {
    let isCompact: Bool
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { model.isSearching = true } label: {
                HStack {
                    Text("Search")
                    Spacer(minLength: 4)
                    Text("⌘K").foregroundStyle(Palette.quiet)
                }
            }
            .buttonStyle(SidebarStyle())
            .accessibilityLabel("Search everything")
            .padding(.bottom, 14)
            row("Today", .today)
            row("Meetings", .meetings)
            row("Dictations", .dictations)
            row("Words", .words)
            Spacer(minLength: 16)
            // Once is enough: Today leads with the trouble, in the largest words there are.
            if let live = model.live, model.place != .meeting(live.meetingID), model.place != .today || live.trouble == nil || model.libraryProblem != nil {
                LiveChip(live: live).padding(.bottom, 10)
            }
            row("Settings", .settings)
        }
        .padding(.horizontal, 10)
        .padding(.top, Measure.strip + 14)
        .padding(.bottom, 14)
        .frame(width: (isCompact ? 146 : 172) * max(1, 1 + (scale - 1) * 0.7))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Places")
    }

    private func row(_ name: String, _ place: WindowModel.Place) -> some View {
        Button(name) { model.place = place }
            .buttonStyle(SidebarStyle(isHere: isHere(place)))
            .accessibilityAddTraits(isHere(place) ? .isSelected : [])
    }

    private func isHere(_ place: WindowModel.Place) -> Bool {
        if case .meeting = model.place { return place == .meetings }
        return model.place == place
    }
}

private struct SidebarStyle: ButtonStyle {
    var isHere = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isHere: isHere) }

    private struct Face: View {
        let configuration: Configuration
        let isHere: Bool
        @Environment(\.textScale) private var scale
        @State private var isOver = false

        var body: some View {
            configuration.label.type(.action)
                .foregroundStyle(isHere || isOver ? Palette.ink : Palette.dim)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30 * scale)
                .background(isHere ? Shade.chosen : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(.rect)
                .focusRing(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .onHover { isOver = $0 }
        }
    }
}

/// Recording is always visible, wherever you are in the window. It turns to bone when something isn't being heard.
private struct LiveChip: View {
    let live: WindowModel.Live
    @Environment(WindowModel.self) private var model

    var body: some View {
        let isBad = live.trouble != nil
        Button { model.place = .meeting(live.meetingID) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if !isBad { VoiceBars(showing: live.isPaused ? .still : .voice(.them)) }
                    Text(live.isPaused ? "Paused" : "Recording").type(.label).foregroundStyle(isBad ? Palette.paper : Palette.ink)
                    Spacer(minLength: 0)
                }
                if let trouble = live.trouble {
                    Text(trouble.title).type(.label).fixedSize(horizontal: false, vertical: true)
                } else {
                    TimelineView(.periodic(from: live.started, by: 1)) { time in
                        Text(Say.elapsed(live.elapsed(at: max(time.date, model.now)))).type(.clock).foregroundStyle(Palette.dim)
                    }
                }
            }
            .foregroundStyle(isBad ? Palette.paper : Palette.ink)
            .multilineTextAlignment(.leading)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isBad ? Palette.ink : Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .edge(RoundedRectangle(cornerRadius: 14, style: .continuous), isBad ? .clear : Shade.edge)
        }
        .buttonStyle(PressStyle())
        .outerFocusRing(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHint("Goes to the meeting being recorded")
    }
}
