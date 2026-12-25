import PillCore
import Press
import SwiftUI

/// Three jobs and who does each, as short lines you can change, each saying where your words go.
struct SettingsPage: View {
    @Environment(WindowModel.self) private var model

    var body: some View {
        @Bindable var model = model
        PageColumn {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("Settings")
                VStack(alignment: .leading, spacing: 26) {
                    EngineLine(job: "Speech to text", choices: model.transcribers, chosen: $model.transcriberID)
                    EngineLine(job: "Tidying dictation", choices: model.cleaners, chosen: $model.cleanerID)
                    EngineLine(job: "Meeting notes", choices: model.writers, chosen: $model.noteWriterID, keyIsAbove: model.noteWriterID == model.cleanerID)
                }
                .padding(.top, 32)

                group("Meetings") {
                    calendar
                    Toggle(isOn: $model.asksWhenMeetingStarts) { Setting("Ask to record when a meeting starts") }
                    Beside(below: .leading) {
                        Setting("Keep recordings", "On this Mac only, so a transcript can be checked or done again.")
                    } buttons: {
                        PickMenu(name: model.keepRecordings.name, label: "Keep recordings") {
                            ForEach(WindowModel.KeepRecordings.allCases, id: \.self) { option in Button(option.name) { model.keepRecordings = option } }
                        }
                        .fixedSize()
                    }
                }
                group("Your own database") { LifeRows() }
                group("Dictation") {
                    if let rival = model.otherApp {
                        Beside(below: .leading) { Setting(rival.line) } buttons: { QuitRival(rival: rival) }
                    }
                    Beside(below: .leading) {
                        Setting("Microphone")
                    } buttons: {
                        PickMenu(name: microphone, label: "Microphone") {
                            Button("Same as this Mac") { model.microphoneID = "" }
                            ForEach(model.microphones) { option in Button(option.name) { model.microphoneID = option.id } }
                        }
                        .fixedSize()
                    }
                    Toggle(isOn: $model.showsPill) { Setting("Show the pill when idle", "It waits at the bottom of the screen. Holding fn works either way.") }
                    Toggle(isOn: $model.playsSounds) { Setting("Sounds", "When it starts and stops listening.") }
                }
                group("This Mac") {
                    Toggle(isOn: $model.opensAtLogin) { Setting("Open at login") }
                    Beside(below: .leading) {
                        Setting("Save everything as Markdown", "Every note and transcript, in a folder you choose.")
                    } buttons: {
                        Button("Choose a folder") { model.actions.exportAll() }.buttonStyle(.edged)
                    }
                }
                ImportCard(isInSettings: true).padding(.top, 48)
            }
        }
        .onChange(of: [model.transcriberID, model.cleanerID, model.noteWriterID, model.keepRecordings.rawValue, model.microphoneID]) { model.actions.settingsChanged() }
        .onChange(of: [model.asksWhenMeetingStarts, model.showsPill, model.playsSounds, model.opensAtLogin]) { model.actions.settingsChanged() }
    }

    private func group(_ name: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionName(name)
            rows()
        }
        .padding(.top, 48)
    }

    private var microphone: String {
        guard !model.microphoneID.isEmpty else { return "Same as this Mac" }
        return model.microphones.first { $0.id == model.microphoneID }?.name ?? "Not plugged in, so this Mac’s"
    }

    private func week(_ account: CalendarAccount) -> String {
        let count = model.upcoming.count { $0.account == account.name }
        return count == 0 ? "No meetings in the next week" : Say.count(count, "meeting", "meetings") + " in the next week"
    }

    @ViewBuilder private var calendar: some View {
        switch model.calendar {
        case .off:
            Beside(below: .leading) {
                Setting("No calendar yet", "Google, iCloud and Outlook come through the calendar accounts on this Mac.")
            } buttons: {
                Button("Connect calendar") { model.actions.connectCalendar() }.buttonStyle(.edged)
            }
        case .refused:
            Beside(below: .leading) {
                Setting("macOS is keeping your calendar private", "Switch on \(Brand.name) under Calendars in System Settings.")
            } buttons: {
                Button("Open System Settings") { model.actions.openPrivacy(.calendar) }.buttonStyle(.edged)
            }
        case .on(let accounts):
            // Each account and what it brings, so a calendar that's missing is easy to spot.
            ForEach(accounts) { account in
                Setting(account.name.replacingOccurrences(of: "-", with: "\u{2011}"), "\(account.calendars.listed). \(week(account)).")
            }
            if model.hasGoogle {
                Beside(below: .leading) {
                    Setting("Is one of your Google calendars missing?", "Google sends this Mac only the ones ticked on its own page.")
                } buttons: {
                    Button("Choose calendars") { model.actions.chooseGoogleCalendars() }.buttonStyle(.edged)
                }
            }
            Beside(below: .leading) {
                Setting(model.hasGoogle ? "Another Google account" : "Your Google Calendar isn’t on this Mac yet", SignIn.steps)
            } buttons: {
                Button(model.isAddingGoogle ? "Open System Settings" : "Add Google") { model.actions.addGoogleAccount() }.buttonStyle(.edged)
            }
        }
    }
}

extension WindowModel.KeepRecordings {
    var name: String {
        switch self {
        case .untilNotes: "Until the notes are done"
        case .week: "For 7 days"
        case .always: "Always"
        }
    }
}

private struct Setting: View {
    let name: String
    let detail: String?
    init(_ name: String, _ detail: String? = nil) { self.name = name; self.detail = detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).type(.body).foregroundStyle(Palette.ink)
            if let detail { Text(detail).type(.small).foregroundStyle(Palette.dim) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// Where the meetings you keep also go, if you want them in a place of your own.
private struct LifeRows: View {
    @Environment(WindowModel.self) private var model
    @State private var line = ""
    @State private var isPasting = false
    @FocusState private var isFocused: Bool

    var body: some View {
        switch model.life {
        case .off(let problem):
            VStack(alignment: .leading, spacing: 12) {
                Beside(below: .leading) {
                    Setting("Send your meetings to your own database", "The notes and transcript go to a server you run when a meeting ends. The sound stays on this Mac.")
                } buttons: {
                    if !isPasting { Button("Connect a database") { isPasting = true; isFocused = true }.buttonStyle(.edged) }
                }
                if isPasting { field }
                if let problem { said(problem) }
            }
        case .checking:
            Setting("Connecting to your database", "Asking whether the key works.")
        case .on(let life):
            VStack(alignment: .leading, spacing: 12) {
                Beside(below: .leading) {
                    Setting("Connected to \(life.host)", life.trouble ?? Self.news(life))
                } buttons: {
                    // "Open" is there when the key stops working too: the database is where a new one is made.
                    Button("Disconnect") { model.actions.disconnectLife() }.buttonStyle(.bare)
                    Button("Open") { model.actions.openLife() }.buttonStyle(.edged)
                }
                if life.needsLine { field }
            }
            .onAppear { line = ""; isPasting = false }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            HintedField(hint: "Paste its address and key", text: $line, isSecret: true)
                .focused($isFocused)
                .modifier(BoxedField(isFocused: isFocused))
                .frame(maxWidth: 320)
                .onSubmit(connect)
            Button("Connect", action: connect).buttonStyle(.edged).disabled(line.isEmpty)
        }
    }

    private func said(_ words: String) -> some View {
        Text(words).type(.small).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
    }

    private func connect() {
        guard !line.isEmpty else { return }
        model.actions.connectLife(line)
    }

    private static func news(_ life: WindowModel.Life) -> String {
        switch (life.there, life.waiting) {
        case (0, 0): "Your next meeting goes there when it ends."
        case (let there, 0): "\(Say.count(there, "meeting is", "meetings are")) there. New ones go by themselves."
        case (_, let waiting): "Sending \(Say.count(waiting, "meeting", "meetings")). You can keep working."
        }
    }
}

private struct EngineLine: View {
    let job: String
    let choices: [WindowModel.Choice]
    @Binding var chosen: String
    /// The same key was already asked for a line above.
    var keyIsAbove = false

    private var choice: WindowModel.Choice? { choices.first { $0.id == chosen } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // At larger sizes the name goes under the job, so neither is ever cut.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { lead; menu }
                VStack(alignment: .leading, spacing: 2) { lead; menu }
            }
            if let choice {
                Text(choice.whereWordsGo).type(.small).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
                if !keyIsAbove { step(choice) }
            }
        }
    }

    private var lead: some View { Text(job + ":").type(.sentence).foregroundStyle(Palette.dim).fixedSize().accessibilityHidden(true) }

    private var menu: some View {
        PickMenu(name: choice?.info.name ?? "Nothing yet", label: job, role: .sentence) {
            ForEach(choices) { option in
                Button { chosen = option.id } label: {
                    Text(option.info.name)
                    Text(option.menuDetail)
                }
            }
        }
    }

    @ViewBuilder private func step(_ choice: WindowModel.Choice) -> some View {
        switch choice.readiness {
        case .needs where choice.downloadSize != nil, .unavailable where choice.downloadSize != nil: DownloadStep(choice: choice)
        case .ready where choice.takesKey: KeyField(choice: choice, isSaved: true).id(choice.id)
        case .needs where choice.takesKey: KeyField(choice: choice, isSaved: false).id(choice.id)
        case .needs, .unavailable: Text(choice.blocker ?? "").type(.small).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        case .ready: EmptyView()
        }
    }
}

/// A speech model that isn't here yet: one button that says how big it is, then how far along it is.
private struct DownloadStep: View {
    let choice: WindowModel.Choice
    @Environment(WindowModel.self) private var model

    var body: some View {
        Group {
            if let done = model.downloads[choice.id] {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Downloading. You can keep working.").type(.small).foregroundStyle(Palette.ink)
                    ProgressLine(done: done).frame(maxWidth: 320)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let problem = model.downloadProblem {
                        Text(problem.settled).type(.small).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(model.downloadProblem == nil ? "Download, \(choice.downloadSize ?? "")" : "Try again") { model.actions.download(choice.id) }.buttonStyle(.edged)
                }
            }
        }
        .padding(.top, 8)
    }
}

private struct KeyField: View {
    let choice: WindowModel.Choice
    let isSaved: Bool
    @Environment(WindowModel.self) private var model
    @State private var key = ""
    @State private var isChanging = false
    @FocusState private var isFocused: Bool

    var body: some View {
        if isSaved, !isChanging {
            HStack(spacing: 2) {
                Text("Your key is in the Keychain.").type(.small).foregroundStyle(Palette.dim)
                Button("Change") { isChanging = true }.buttonStyle(.bare)
            }
            .frame(height: 24)
        } else {
            HStack(spacing: 8) {
                HintedField(hint: "Paste your \(choice.sentTo ?? choice.info.name) key", text: $key, isSecret: true)
                    .focused($isFocused)
                    .modifier(BoxedField(isFocused: isFocused))
                    .frame(maxWidth: 320)
                    .onSubmit(save)
                Button("Save", action: save).buttonStyle(.edged).disabled(key.isEmpty)
            }
            .padding(.top, 8)
        }
    }

    private func save() {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        model.actions.saveKey(choice.id, clean)
        key = ""
        isChanging = false
    }
}
