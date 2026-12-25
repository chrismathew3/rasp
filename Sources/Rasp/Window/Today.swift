import PillCore
import Press
import SwiftUI

/// What a screen exists to say, and the one thing to do about it. The second line is always quieter.
struct Hero<Actions: View>: View {
    let first: String, then: String
    var detail: String?
    @ViewBuilder var actions: Actions
    @Environment(\.isCompact) private var isCompact

    init(_ first: String, _ then: String, detail: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.first = first; self.then = then; self.detail = detail; self.actions = actions()
    }

    var body: some View {
        let role: TextRole = isCompact || first.count > 46 ? .heroCompact : .hero
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Say.short(first)).type(role).foregroundStyle(Palette.ink).balanced()
                if !then.isEmpty { Text(then).type(role).foregroundStyle(Palette.dim).balanced() }
            }
            .held()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail.settled).type(.body).foregroundStyle(Palette.dim)
                    .frame(maxWidth: 500, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            if Actions.self != EmptyView.self { Buttons { actions }.padding(.top, 26) }
        }
    }
}

extension Hero where Actions == EmptyView {
    init(_ first: String, _ then: String, detail: String? = nil) { self.init(first, then, detail: detail) { EmptyView() } }
}

/// A row of buttons that becomes a column when larger text leaves no room for the row.
private struct Buttons<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 8) { content }.environment(\.hasStackedButtons, true)
        }
    }
}

/// How a Google account gets onto a Mac. The same words wherever it's said, because they name what's on the screen there.
enum SignIn {
    static let steps = "In System Settings, choose Add Account, then Google. Leave Calendars switched on."
}

struct TodayPage: View {
    @Environment(WindowModel.self) private var model
    @Environment(\.isCompact) private var isCompact
    @State private var showsWholeWeek = false

    var body: some View {
        PageColumn {
            VStack(alignment: .leading, spacing: 0) {
                if isFirstDay {
                    FirstDay()
                } else {
                    hero
                    if !unfinished.isEmpty {
                        SectionName("Before you can talk").padding(.top, 44).padding(.bottom, 4)
                        ForEach(unfinished) { StepRow(step: $0, isNext: false) }
                    }
                }
                if model.showsImport, model.imports != .nothingFound, model.live == nil, model.cutOff == nil {
                    ImportCard().padding(.top, 44)
                }
                if model.lacksGoogle, !isFirstDay, !googleLeads, model.live == nil { AddGoogle().padding(.top, 44) }
                if !isFirstDay {
                    ForEach(days) { day in
                        SectionName(name(of: day)).padding(.top, day.start != days.first?.start ? 26 : isCompact ? 44 : 60).padding(.bottom, 8)
                        ForEach(day.events) { UpcomingRow(event: $0, isNext: heroIsTaken && $0.id == next?.id) }
                    }
                    if rest.count > shown.count {
                        Button("Show all \(rest.count) this week") { showsWholeWeek = true }.buttonStyle(.bare).padding(.leading, -10).padding(.top, 8)
                    }
                }
                if !latest.isEmpty, !isFirstDay {
                    SectionName("Latest notes").padding(.top, 44).padding(.bottom, 8)
                    ForEach(latest) { LatestRow(meeting: $0) }
                }
            }
            .padding(.top, isCompact ? 0 : 28)
        }
        .overlay(alignment: .topTrailing) {
            Group {
                if !isFirstDay {
                    Text(Say.longDay(model.now, now: model.now)).type(.label).foregroundStyle(Palette.dim).padding(.trailing, 24)
                } else if !model.hasDictated {
                    // Always in sight, so nobody has to finish. Once it works, Done is the button on the page.
                    Button(model.canDictate ? "Done" : "Skip setup") { model.actions.finishSetup() }.buttonStyle(.quiet).padding(.trailing, 14)
                }
            }
            .frame(height: Measure.strip)
        }
    }

    // MARK: What matters now

    private var next: Upcoming? { model.upcoming.first { $0.end > model.now } }
    /// Something more urgent than the next meeting leads, so the meeting moves to the list under it.
    private var heroIsTaken: Bool { model.live != nil || model.cutOff != nil || deafness != nil }
    private var isFirstDay: Bool { model.isNew && model.live == nil && model.cutOff == nil }
    /// Not hearing you is worse than not hearing them. The calendar has its own words.
    private var deafness: WindowModel.Permission? { [.microphone, .callSound].first(where: model.refused.contains) }
    /// What talking still needs, when setting up was skipped. A refused microphone already leads the page.
    private var unfinished: [WindowModel.Step] {
        model.live != nil ? [] : model.steps.filter { !$0.isForMeetings && $0.state != .done && !($0.kind == .microphone && deafness != nil) }
    }
    /// The meeting a recording started now would belong to.
    private var current: Upcoming? { next.flatMap { $0.start.timeIntervalSince(model.now) < 15 * 60 ? $0 : nil } }

    /// Everything ahead this week, apart from the one that leads the page.
    private var rest: [Upcoming] { model.upcoming.filter { $0.end > model.now && (heroIsTaken || !nextIsToday || $0.id != next?.id) } }
    /// All of today, then enough of the days after it to make six.
    private var shown: [Upcoming] {
        let today = rest.count { Calendar.current.isDate($0.start, inSameDayAs: model.now) || $0.start < model.now }
        // Hiding one or two would take as much room as showing them.
        return showsWholeWeek || rest.count <= max(today, 6) + 2 ? rest : Array(rest.prefix(max(today, 6)))
    }
    private struct Day: Identifiable {
        var start: Date
        var events: [Upcoming]
        var id: Date { start }
    }
    private var days: [Day] {
        Dictionary(grouping: shown) { Calendar.current.startOfDay(for: max($0.start, model.now)) }.map { Day(start: $0, events: $1) }.sorted { $0.start < $1.start }
    }

    private func name(of day: Day) -> String {
        if Calendar.current.isDate(day.start, inSameDayAs: model.now) { return heroIsTaken || day.events[0].start <= model.now ? "Today" : "Later today" }
        let ahead = Say.ahead(day.start, now: model.now)
        return ahead == "tomorrow" ? "Tomorrow" : Say.longDay(day.start, now: model.now)
    }

    private var nextIsToday: Bool { next.map { Calendar.current.isDate($0.start, inSameDayAs: model.now) || $0.start < model.now } ?? false }
    /// With nothing on today, the calendar that's missing is the likeliest reason.
    private var googleLeads: Bool { model.lacksGoogle && !heroIsTaken && !model.isLoading && !nextIsToday }

    private var latest: [Meeting] { Array(model.meetings.lazy.filter { $0.end != nil && $0.written != nil }.prefix(4)) }

    @ViewBuilder private var hero: some View {
        if let live = model.live {
            recording(live)
        } else if let cut = model.cutOff {
            Hero("Your \(Say.bareClock(cut.start)) meeting was cut off.", "\(Say.length(cut.safe).sentenceStart) \(cut.safe < 90 ? "is" : "are") safe.") {
                Button("Recover it") { model.actions.recover(cut.meetingID) }.buttonStyle(.bone)
            }
        } else if let ear = deafness {
            deaf(ear)
        } else if model.isLoading {
            Waiting("Opening your library")
        } else {
            switch model.calendar {
            case .off:
                Hero("Connect your calendar.", "Then joining and recording is one click.",
                     detail: "Google Calendar, iCloud and Outlook all come through the calendar accounts on this Mac. You allow it once.") {
                    Button("Connect calendar") { model.actions.connectCalendar() }.buttonStyle(.bone)
                }
            case .refused:
                Hero("macOS is keeping your calendar private.", "One switch turns it on.",
                     detail: "In System Settings, under Calendars, switch on \(Brand.name). You can still record any meeting without it.") {
                    Button("Open System Settings") { model.actions.openPrivacy(.calendar) }.buttonStyle(.bone)
                    Button("Record now") { model.actions.record(nil) }.buttonStyle(.bare)
                }
            case .on:
                if let next, nextIsToday {
                    meeting(next)
                } else if googleLeads {
                    Hero(model.isAddingGoogle ? "Sign in to Google." : "Add your Google Calendar.", model.isAddingGoogle ? "Then your meetings are here." : "It isn’t on this Mac yet.", detail: SignIn.steps) {
                        Button(model.isAddingGoogle ? "Open System Settings" : "Add Google") { model.actions.addGoogleAccount() }.buttonStyle(.bone)
                        Button("I don’t use Google") { model.actions.skipGoogle() }.buttonStyle(.bare)
                    }
                } else {
                    Hero("No more meetings today.", next.map { "Next is \(Say.short($0.title, atMost: 48)), \(Say.ahead($0.start, now: model.now)) at \(Say.clock($0.start))." } ?? "And none in the week ahead.") {
                        Button("Record now") { model.actions.record(nil) }.buttonStyle(.bone)
                    }
                }
            }
        }
    }

    private func meeting(_ event: Upcoming) -> some View {
        let minutes = Int((event.start.timeIntervalSince(model.now) / 60).rounded(.up))
        let when = switch minutes {
        case ..<0: "started \(Say.minutes(-minutes)) ago."
        case 0: "is starting now."
        case 1 ... 90: "starts in \(Say.minutes(minutes))."
        default: "is at \(Say.clock(event.start))."
        }
        let people = event.people.isEmpty ? "" : ", with " + Say.people(event.people)
        return Hero(event.title, when, detail: Say.span(event.start, event.end) + people) {
            if event.join != nil {
                Button("Join and record") { model.actions.join(event) }.buttonStyle(.bone)
                Button("Record now") { model.actions.record(event) }.buttonStyle(.bare)
            } else {
                Button("Record now") { model.actions.record(event) }.buttonStyle(.bone)
            }
        }
    }

    private func recording(_ live: WindowModel.Live) -> some View {
        let title = model.meetings.first { $0.id == live.meetingID }?.name ?? "This meeting"
        return Hero(live.trouble?.title ?? title, live.trouble?.advice ?? (live.isPaused ? "is paused." : "is being recorded."),
                    // The trouble takes the headline, so whether it's still recording is said under it.
                    detail: live.trouble == nil ? nil : live.isPaused ? "\(title) is paused." : "\(title) is still being recorded.") {
            if let fix = live.trouble?.fix {
                Button("Open System Settings") { model.actions.openPrivacy(fix) }.buttonStyle(.bone)
                Button("Open the meeting") { model.place = .meeting(live.meetingID) }.buttonStyle(.bare)
            } else {
                Button("Open the meeting") { model.place = .meeting(live.meetingID) }.buttonStyle(.bone)
            }
            Button("Stop") { model.actions.stop() }.buttonStyle(.bare)
        }
    }

    private func deaf(_ ear: WindowModel.Permission) -> some View {
        let isMicrophone = ear == .microphone
        return Hero(isMicrophone ? "macOS won’t let us hear you." : "macOS won’t let us hear your calls.", "One switch turns it on.",
                    detail: isMicrophone ? "In System Settings, under Microphone, switch on \(Brand.name). It listens only while you dictate or record."
                        : "In System Settings, under Screen & System Audio Recording, switch on \(Brand.name). Without it, only your side of a call is recorded.") {
            Button("Open System Settings") { model.actions.openPrivacy(ear) }.buttonStyle(.bone)
            Button("Record anyway") { model.actions.record(current) }.buttonStyle(.bare)
        }
    }
}

extension String {
    var sentenceStart: String { prefix(1).uppercased() + dropFirst() }
}

/// The missing calendar, when a meeting leads the page.
private struct AddGoogle: View {
    @Environment(WindowModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TwoLines(first: model.isAddingGoogle ? "Sign in, and your Google meetings show up here." : "Your Google Calendar isn’t on this Mac yet.", then: SignIn.steps)
            HStack(spacing: 6) {
                Button(model.isAddingGoogle ? "Open System Settings" : "Add Google") { model.actions.addGoogleAccount() }.buttonStyle(.edged)
                Button("I don’t use Google") { model.actions.skipGoogle() }.buttonStyle(.bare)
            }
        }
        .boxed()
    }
}

private extension View {
    func boxed() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .edge(RoundedRectangle(cornerRadius: 18, style: .continuous), Palette.rule)
    }
}

private struct UpcomingRow: View {
    let event: Upcoming
    /// The next one, when something else leads the page. It says how soon it is.
    var isNext = false
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale
    @State private var isOver = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let isActive = isOver || isFocused
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(Say.clock(event.start)).type(.clock).foregroundStyle(isNext ? Palette.ink : Palette.dim).frame(width: Measure.clock * scale, alignment: .leading)
            Text(event.title).type(.name).foregroundStyle(Palette.ink).lineLimit(1).layoutPriority(1)
            // All of their names or none of them.
            ViewThatFits(in: .horizontal) {
                Text(Say.people(event.people, atMost: 2)).type(.small).foregroundStyle(Palette.dim).lineLimit(1).padding(.leading, 10)
                Text("")
            }
            Spacer(minLength: 12)
            if isNext, let soon { Text(soon).type(.small).foregroundStyle(Palette.ink).fixedSize().opacity(isActive ? 0 : 1) }
        }
        .frame(height: 40 * scale)
        .overlay(alignment: .trailing) {
            // Nobody records tomorrow's meeting today.
            if Calendar.current.isDate(event.start, inSameDayAs: model.now) || event.start < model.now { Button(event.join == nil ? "Record now" : "Join and record") { event.join == nil ? model.actions.record(event) : model.actions.join(event) }
                .buttonStyle(.edged)
                .focused($isFocused)
                .background(Palette.paper, in: Capsule(style: .circular))
                .opacity(isActive ? 1 : Shade.unseen) }
        }
        .contentShape(.rect)
        .onHover { isOver = $0 }
        .background(isActive ? Shade.hover : .clear, in: RowShape())
        .accessibilityElement(children: .combine)
    }

    private var soon: String? {
        let minutes = Int((event.start.timeIntervalSince(model.now) / 60).rounded(.up))
        return switch minutes {
        case ..<0: "started \(Say.minutes(-minutes)) ago"
        case 0: "starting now"
        case 1 ... 90: "in \(Say.minutes(minutes))"
        default: nil
        }
    }
}

private struct LatestRow: View {
    let meeting: Meeting
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    var body: some View {
        Button { model.actions.openMeeting(meeting.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.name).type(.name).foregroundStyle(Palette.ink).lineLimit(1)
                    if let gist = meeting.gist { Text(gist).type(.small).foregroundStyle(Palette.dim).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Text(Say.day(meeting.start, now: model.now)).type(.small).foregroundStyle(Palette.dim).fixedSize()
            }
            .padding(.vertical, 10)
        }
        .buttonStyle(RowStyle())
    }
}

/// Moving in from Wispr Flow. Calm on Today, and always in Settings.
struct ImportCard: View {
    var isInSettings = false
    @Environment(WindowModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.imports {
            case .nothingFound:
                TwoLines(first: "Nothing from Wispr Flow on this Mac.", then: "If you use it, install it here and sign in, then come back.")
            case .found(let found):
                TwoLines(first: "Your Wispr Flow history can come with you.", then: "\((Say.found(found) + (found.settings.isEmpty ? [] : ["your settings"])).listed.sentenceStart). Nothing in Wispr\u{A0}Flow changes.")
                HStack(spacing: 6) {
                    Button("Bring it across") { model.actions.importWispr() }.buttonStyle(.edged)
                    if !isInSettings { Button("Not now") { model.actions.dismissImport() }.buttonStyle(.bare) }
                }
            case .running(let done):
                TwoLines(first: "Bringing your Wispr Flow history across.", then: "You can keep working.")
                ProgressLine(done: done).frame(maxWidth: 320).padding(.vertical, 6)
            case .finished(let found): finished(found)
            case .failed(let reason):
                TwoLines(first: "Your Wispr Flow history didn’t come across.", then: reason)
                HStack(spacing: 6) {
                    Button("Try again") { model.actions.importWispr() }.buttonStyle(.edged)
                    if !isInSettings { Button("Not now") { model.actions.dismissImport() }.buttonStyle(.bare) }
                }
            }
        }
        .boxed()
        // Seeing it once is enough.
        .onDisappear { if !isInSettings, case .finished = model.imports { model.actions.dismissImport() } }
    }

    /// What came, by name. Settings also says which settings came with it, and what couldn't.
    @ViewBuilder private func finished(_ found: WindowModel.WisprFound) -> some View {
        let items = Say.found(found)
        let isNothing = items.isEmpty && found.settings.isEmpty
        let heading = VStack(alignment: .leading, spacing: 8) {
            TwoLines(first: isNothing ? "Everything was already here." : "Your Wispr Flow history is here.",
                     then: isNothing ? "Nothing new has been added in Wispr Flow since last time." : items.isEmpty ? nil : items.listed + ".")
            if isInSettings, !found.settings.isEmpty { small("Set the way you had them: \(found.settings.listed).") }
            if isInSettings, found.withoutTranscript > 0 {
                small("\(Say.count(found.withoutTranscript, "meeting has", "meetings have")) notes only. Wispr\u{A0}Flow doesn’t keep \(found.withoutTranscript == 1 ? "its transcript" : "their transcripts") on this\u{A0}Mac.")
            }
        }
        if !isInSettings, !model.isNew, found.meetings > 0 {
            Beside(below: .leading) { heading } buttons: { Button("See your meetings") { model.place = .meetings }.buttonStyle(.edged) }
        } else {
            heading
        }
        // Settings and the first day say this themselves.
        if !isInSettings, !model.isNew, let rival = model.otherApp {
            Beside(below: .leading) {
                Text(rival.line).type(.small).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            } buttons: {
                QuitRival(rival: rival)
            }
        }
    }

    private func small(_ words: String) -> some View {
        Text(words.settled).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
    }
}
