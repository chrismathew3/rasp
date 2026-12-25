import Foundation
import PillCore

/// The one place the product's name lives.
enum Brand {
    /// The name people see. Info.plist and build.sh say it too. Where things are kept is in PillCore's `Home`.
    static let name = "Rasp"
}

/// What the main window shows, and what it can ask for. Views read this and call `actions`; they never touch a store,
/// an engine or the system themselves, so every screen can be drawn from sample data.
@Observable final class WindowModel {
    enum Place: Hashable { case today, meetings, meeting(UUID), dictations, words, settings }

    enum CalendarState: Hashable {
        case off
        /// macOS said no. The person has to change it in System Settings.
        case refused
        case on(accounts: [CalendarAccount])
    }

    /// What macOS can refuse. Each one has its own switch in System Settings.
    enum Permission: Hashable { case calendar, microphone, callSound }

    enum Side: Hashable { case me, them }

    struct Live: Hashable {
        var meetingID: UUID
        var started: Date
        var isPaused = false
        /// When the current pause began, and how long earlier pauses lasted, so the clock counts only what was recorded.
        var pausedAt: Date?
        var pausedFor: TimeInterval = 0
        /// Set while something isn't being heard or saved. Setting it back to nil tells the person all is well again.
        var trouble: Trouble?
        /// Words still being worked out, at most one line a side, in the order they were begun. Each keeps its id when it settles.
        var coming: [Line] = []
    }

    /// What's wrong with a recording that's still running. Both parts are one short sentence, ready to show.
    struct Trouble: Hashable {
        /// Such as "We can’t hear the other side."
        var title: String
        /// What to do about it.
        var advice: String
        /// The switch in System Settings that puts it right, when that's what's wrong.
        var fix: Permission?
    }

    /// One thing to do before everything works. Finished ones stay in the list, ticked.
    struct Step: Identifiable, Hashable {
        /// `keys` is macOS's Accessibility switch, which lets the pill hear fn and paste. `speech` is a download.
        enum Kind: Hashable { case microphone, keys, speech, callSound, calendar, google }
        /// `waiting` means macOS has been asked and the person has to finish in System Settings.
        enum State: Hashable { case todo, waiting, downloading(Double), done }
        var kind: Kind
        var state: State
        /// Talking works without it. It's only for recording meetings.
        var isForMeetings: Bool { kind == .callSound || kind == .calendar || kind == .google }
        var id: Kind { kind }
    }

    /// A misspelling that was just put right where it was noticed.
    struct Fixed: Hashable {
        enum Spot: Hashable { case dictation(UUID), meeting(UUID) }
        var wrong: String, right: String
        var spot: Spot
        /// How many other dictations and meetings still have it wrong. Nil while they're being counted.
        var elsewhere: Int?
        /// Those were put right too.
        var isEverywhere = false
    }

    /// The meeting a line in an answer came from.
    struct Source: Hashable { var meetingID: UUID; var title: String; var date: Date }

    /// A recording that ended because the app or the Mac did.
    struct CutOff: Hashable {
        var meetingID: UUID
        var start: Date
        /// Seconds of sound that reached the disk.
        var safe: TimeInterval
    }

    enum KeepRecordings: String, CaseIterable, Hashable { case untilNotes, week, always }

    enum NotesState: Hashable { case idle, writing, failed(String) }

    struct WisprFound: Hashable {
        var dictations: Int, meetings: Int, words: Int
        /// What each setting that came across is about, ready to list: "sounds", "opening at login".
        var settings: [String] = []
        /// Meetings that came across with notes only, because Wispr Flow keeps their transcripts elsewhere.
        var withoutTranscript = 0
    }
    enum ImportState: Hashable {
        case nothingFound
        case found(WisprFound)
        case running(done: Double)
        case finished(WisprFound)
        case failed(String)
    }

    struct Choice: Identifiable, Hashable {
        var info: EngineInfo
        var readiness: Readiness
        /// Set when the engine takes a key, so settings can show a field for it.
        var takesKey = false
        /// The company the words go to, such as "Anthropic". Nil when they stay here.
        var sentTo: String?
        /// How big its download is, such as "about 600 MB". Nil when there's nothing to download.
        var downloadSize: String?
        var id: String { info.id }
    }

    /// The person's own database, where the meetings they keep also go.
    enum LifeState: Hashable {
        /// Why connecting didn't work, in words ready to show, once it's been tried.
        case off(String? = nil)
        case checking
        case on(Life)
    }
    struct Life: Hashable {
        /// Where it is, such as "life.example".
        var host: String
        var there = 0, waiting = 0
        /// What's in the way, in words ready to show. Meetings wait here until it's over.
        var trouble: String?
        /// The key no longer works, so only a new line will help.
        var needsLine = false
    }

    struct Answer: Hashable {
        var question: String
        var text: String
        var isWriting: Bool
        /// Why there's no answer, in words ready to show.
        var failure: String?
        /// Where each `[[line:<uuid>]]` in `text` was said, by the line's id. Only filled when asking across meetings.
        var sources: [UUID: Source] = [:]
    }

    var place: Place = .today
    var now = Date.now
    var upcoming: [Upcoming] = []
    var calendar: CalendarState = .off
    /// The person is in System Settings, signing in.
    var isAddingGoogle = false
    var usesGoogle = true
    var hasGoogle: Bool { if case .on(let accounts) = calendar { accounts.contains { $0.kind == .google } } else { false } }
    /// The calendar is on, but the one that matters most isn't there yet.
    var lacksGoogle: Bool { if case .on = calendar { usesGoogle && !hasGoogle } else { false } }
    var meetings: [Meeting] = []
    var dictations: [PillCore.Dictation] = []
    var terms: [Term] = []
    var templates: [Template] = []
    /// True until the library has been read for the first time.
    var isLoading = false
    /// Why the library couldn't be opened, in words ready to show.
    var libraryProblem: String?
    /// Permissions macOS has refused that a recording needs.
    var refused: Set<Permission> = []

    /// True from the first launch until the person says they're done setting up. Today leads with `steps` until then.
    var isNew = false
    /// In the order to do them. Empty until they've been checked.
    var steps: [Step] = []
    /// Something has been dictated since setting up began, so it's known to work.
    var hasDictated = false
    /// Another app that's open and also answers fn, such as "Wispr Flow".
    var rival: String?

    /// The transcript of the meeting on screen, oldest first.
    var lines: [Line] = []
    /// A line to show when its meeting opens, such as one found by searching.
    var lineToShow: UUID?
    /// True while the transcript on screen is being read from disk.
    var isReadingLines = false
    var live: Live?
    /// How loud a side was, 0 to 1, that many steps ago. Read inside a frame loop, so it must be cheap.
    @ObservationIgnored var loudness: (Side, Int) -> Double = { _, _ in 0 }
    var cutOff: CutOff?
    /// The meeting that was just stopped, while it can still carry on as if it never was.
    var justStopped: UUID?
    /// Meetings whose sound is still on this Mac.
    var recordings: Set<UUID> = []
    /// Meetings being transcribed again, and how far along each is, 0 to 1.
    var transcribing: [UUID: Double] = [:]
    var notesState: NotesState = .idle
    var answer: Answer?

    var query = ""
    var hits: [Hit] = []
    /// A dictation to bring into view, such as one found by searching. It's in `dictations` by the time this is set.
    var dictationToShow: UUID?
    /// The dictation just deleted, while it can still come back.
    var deletedDictation: PillCore.Dictation? { didSet { if deletedDictation?.id != oldValue?.id { note(.deletion, isOn: deletedDictation != nil) } } }
    var fixed: Fixed? { didSet { if fixed?.spot != oldValue?.spot || fixed?.wrong != oldValue?.wrong { note(.fix, isOn: fixed != nil) } } }
    /// The word or snippet just taken out of Words, while it can still come back.
    var removed: [Term] = [] { didSet { if removed != oldValue { note(.removal, isOn: !removed.isEmpty) } } }

    enum Undoable { case deletion, fix, removal }
    /// What can be taken back, oldest first, so ⌘Z takes back the newest.
    @ObservationIgnored private(set) var undoable: [Undoable] = []
    private func note(_ kind: Undoable, isOn: Bool) {
        undoable.removeAll { $0 == kind }
        if isOn { undoable.append(kind) }
    }

    var imports: ImportState = .nothingFound
    /// Whether Today offers the import. Settings always does.
    var showsImport = true

    var transcribers: [Choice] = []
    /// What can tidy dictation, and what can write notes. Some engines only do one.
    var cleaners: [Choice] = []
    var writers: [Choice] = []
    var transcriberID = ""
    var cleanerID = ""
    var noteWriterID = ""
    var microphones: [Microphone.Choice] = []
    /// Empty means the one macOS uses.
    var microphoneID = ""
    /// How far along each download is, 0 to 1, by the choice's id. Nothing here means it isn't running.
    var downloads: [String: Double] = [:]
    /// Why the last download stopped, in words ready to show.
    var downloadProblem: String?
    var keepRecordings: KeepRecordings = .week
    var asksWhenMeetingStarts = true
    var playsSounds = true
    var showsPill = true
    var opensAtLogin = false

    var life: LifeState = .off()
    /// Meetings that never leave this Mac.
    var keptHere: Set<UUID> = []

    func isInLife(_ id: UUID) -> Bool { if case .on = life { !keptHere.contains(id) } else { false } }

    var isSearching = false
    var showsTranscript = true
    /// The reader's text size. macOS doesn't scale text for apps, so the window does it: ⌘+, ⌘− and ⌘0.
    var textScale = 1.0

    var actions = Actions()

    struct Actions {
        var takeStep: (Step.Kind) -> Void = { _ in }
        /// Setting up is over, finished or not.
        var finishSetup: () -> Void = {}
        /// Asks the other app that answers fn to quit.
        var quitRival: () -> Void = {}
        var connectCalendar: () -> Void = {}
        var addGoogleAccount: () -> Void = {}
        /// The person doesn't use Google, so nothing offers it again except Settings.
        var skipGoogle: () -> Void = {}
        /// Opens Google's own list of which calendars it sends.
        var chooseGoogleCalendars: () -> Void = {}
        /// Opens the right page of System Settings.
        var openPrivacy: (Permission) -> Void = { _ in }
        /// Nil starts a meeting that isn't on the calendar.
        var record: (Upcoming?) -> Void = { _ in }
        var join: (Upcoming) -> Void = { _ in }
        var pause: () -> Void = {}
        var stop: () -> Void = {}
        /// Carries on with a meeting that was stopped too soon.
        var keepRecording: (UUID) -> Void = { _ in }
        /// Finishes a meeting that was cut off, from the sound that's safe.
        var recover: (UUID) -> Void = { _ in }
        var transcribeAgain: (UUID) -> Void = { _ in }
        var openMeeting: (UUID) -> Void = { _ in }
        var jot: (UUID, String) -> Void = { _, _ in }
        var rename: (UUID, String) -> Void = { _, _ in }
        var writeNotes: (UUID, Template) -> Void = { _, _ in }
        var nameVoice: (UUID, Int, String) -> Void = { _, _, _ in }
        /// Nil asks across every meeting.
        var ask: (UUID?, String) -> Void = { _, _ in }
        var export: (UUID) -> Void = { _ in }
        var exportAll: () -> Void = {}
        var copy: (String) -> Void = { _ in }
        var delete: (Place) -> Void = { _ in }
        var deleteDictation: (UUID) -> Void = { _ in }
        var undoDelete: () -> Void = {}
        /// Learns a spelling and puts it right there: wrong, right, where. A meeting's transcript and written notes are
        /// both put right. What the person typed isn't touched. `fixed` then says where else it's wrong.
        var fixWord: (String, String, Fixed.Spot) -> Void = { _, _, _ in }
        var fixEverywhere: () -> Void = {}
        /// Puts back every word the last fix changed, and forgets the spelling.
        var undoFix: () -> Void = {}
        var save: (Term) -> Void = { _ in }
        var deleteTerm: (UUID) -> Void = { _ in }
        var search: (String) -> Void = { _ in }
        var open: (Hit) -> Void = { _ in }
        var importWispr: () -> Void = {}
        /// The person has read what came across, or doesn't want it on Today.
        var dismissImport: () -> Void = {}
        /// Tries to open the library again.
        var retryLibrary: () -> Void = {}
        /// The end of a list came into view, so older items can be fetched.
        var reachedEnd: (Place) -> Void = { _ in }
        var saveKey: (String, String) -> Void = { _, _ in }
        /// Fetches what a choice needs before it can run, by the choice's id.
        var download: (String) -> Void = { _ in }
        var settingsChanged: () -> Void = {}
        /// Takes the one line the database shows: its address and key.
        var connectLife: (String) -> Void = { _ in }
        var disconnectLife: () -> Void = {}
        var openLife: () -> Void = {}
        var keepHere: (UUID, Bool) -> Void = { _, _ in }
    }
}
