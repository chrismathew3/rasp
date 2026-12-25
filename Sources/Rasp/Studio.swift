import AppKit
import Engines
import LibraryStore
import Meetings
import Parakeet
import PillCore
import ServiceManagement
import UniformTypeIdentifiers

/// Joins the window to what's behind it: the library, the engines, Wispr Flow's files and this Mac's settings.
final class Studio {
    let model = WindowModel()
    let dictation: Dictation
    let settings: UserDefaults
    private let file: URL
    private let wispr: WisprImport
    let keys: KeyStore
    private let parakeet = ParakeetSpeech()
    let engines: Engines
    private(set) var library: SQLiteLibrary?

    private(set) var saves: [UUID: Task<Void, Never>] = [:]
    private var searching: Task<Void, Never>?, reading: Task<Void, Never>?, writing: Task<Void, Never>?, asking: Task<Void, Never>?
    /// The notes a meeting had before the ones being written now, so a failure or a quit puts nothing half-done in the library.
    var draft: (meeting: UUID, before: String?)?
    /// The transcript once voices were named while notes were being written. The notes get the names when they're done.
    private var namedMeanwhile: [Line]?
    /// The notes and names from before the first of several voices was named, so two that were swapped end up right.
    private var naming: (from: [Line], notes: String?, last: String?)?
    /// The engines used until someone chooses.
    private var usualEars = "", usualCleaner = "", usualWriter = ""
    private var loadedAll: Set<WindowModel.Place> = []
    private static let page = 200

    let recordings: Recordings
    let calendar = CalendarReader()
    var call: Call?
    /// Meetings being transcribed again.
    var passes: [UUID: Task<Void, Never>] = [:]
    var watching: [Task<Void, Never>] = []
    var remindedOf: Set<String> = []
    var isFollowingCalendar = false
    /// Steps macOS has already been asked about.
    var asked: Set<WindowModel.Step.Kind> = []
    var addingGoogleSince = Date.distantPast
    var fixing: Task<Void, Never>?, forgetting: Task<Void, Never>?
    /// What the last fix changed, so it can be put back.
    var before: [Before] = []
    var learned: Learned?
    var life = Life()
    /// Phone calls nobody has decided about yet. They go nowhere until then.
    var undecided: Set<UUID> = []
    /// Phone calls that were turned down and are about to be deleted, while that can still be taken back.
    var leaving: [UUID: Task<Void, Never>] = [:]
    /// False in checks, which must never change this Mac's own settings.
    let isForReal: Bool
    /// Brings the window forward. Set by whoever owns it.
    var showWindow: () -> Void = {}

    init(dictation: Dictation, settings: UserDefaults = .standard, wispr: WisprImport = WisprImport(), keys: KeyStore = KeyStore(),
         file: URL = Home.folder.appending(path: "library.sqlite"), isForReal: Bool = true) {
        self.isForReal = isForReal
        self.dictation = dictation; self.settings = settings; self.wispr = wispr; self.keys = keys; self.file = file
        engines = Engines(keys: keys, more: [parakeet])
        recordings = Recordings(folder: file.deletingLastPathComponent().appending(path: "Recordings"))
        model.templates = Templates.builtIn
        readSettings()
        connect()
        connectCalls()
        connectSetup()
        connectFixes()
        connectLife()
        dictation.finished = { [weak self] in self?.keep($0) }
    }

    func open() async {
        model.isLoading = true
        model.libraryProblem = nil
        do {
            if library == nil { library = try await Self.open(file) }
            try await reload()
        } catch { model.libraryProblem = Self.words(error) }
        model.isLoading = false
        await tidyRecordings()
        await startLife()
        await refreshChoices()
        await lookForWispr()
    }

    /// Before quitting: whatever was typed in the last moments still has to reach the disk.
    func finish() async {
        // What's being typed lives in the text box until it's left alone for a moment. Leaving the box hands it over now.
        for window in NSApp.windows { window.makeFirstResponder(nil) }
        await Task.yield()
        if call != nil { await stopRecording(thenRefine: false, losingUnsaved: true) }
        Paster.shared.giveBack()
        writing?.cancel()
        let waiting = Array(saves.keys)
        for id in waiting { saves[id]?.cancel(); await saveNow(id) }
        // Turned down is turned down, even if the app closes before the moment to take it back is over.
        for (id, moment) in leaving {
            moment.cancel()
            try? recordings.delete(id)
            try? await library?.deleteMeeting(id)
        }
    }

    @concurrent private static func open(_ file: URL) async throws -> SQLiteLibrary { try SQLiteLibrary(at: file) }

    private func reload() async throws {
        guard let library else { return }
        loadedAll = []
        model.dictations = try await library.dictations(before: nil, limit: Self.page)
        model.meetings = try await library.meetings(before: nil, limit: Self.page)
        model.terms = try await library.terms()
        dictation.terms = model.terms
    }

    static func words(_ error: any Error) -> String { (error as? Plain)?.message ?? "Something went wrong. Try again." }

    /// Runs something against the library, and says so if it couldn't be done.
    func store(_ work: @escaping (SQLiteLibrary) async throws -> Void) {
        guard let library else { return }
        Task {
            do { try await work(library) }
            catch { dictation.show(Toast(title: "That couldn’t be saved", detail: Self.words(error)), for: 8) }
        }
    }

    // MARK: What the window asks for

    private func connect() {
        model.actions.openMeeting = { [weak self] in self?.openMeeting($0) }
        model.actions.jot = { [weak self] id, text in self?.change(id) { $0.jotted = text } }
        model.actions.rename = { [weak self] id, title in self?.change(id) { $0.title = title } }
        model.actions.writeNotes = { [weak self] in self?.writeNotes(for: $0, as: $1) }
        model.actions.nameVoice = { [weak self] in self?.nameVoice(in: $0, number: $1, name: $2) }
        model.actions.ask = { [weak self] in self?.ask(about: $0, $1) }
        model.actions.export = { [weak self] in self?.export($0) }
        model.actions.exportAll = { [weak self] in self?.exportAll() }
        model.actions.copy = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        model.actions.delete = { [weak self] place in if case .meeting(let id) = place { self?.deleteMeeting(id) } }
        model.actions.save = { [weak self] in self?.save($0) }
        model.actions.deleteTerm = { [weak self] id in
            guard let self else { return }
            model.terms.removeAll { $0.id == id }
            dictation.terms = model.terms
            store { try await $0.deleteTerm(id) }
        }
        model.actions.search = { [weak self] in self?.search($0) }
        model.actions.open = { [weak self] in self?.open($0) }
        model.actions.importWispr = { [weak self] in self?.importWispr() }
        model.actions.dismissImport = { [weak self] in
            self?.model.showsImport = false
            self?.settings.set(true, forKey: "ImportDismissed")
        }
        model.actions.retryLibrary = { [weak self] in Task { await self?.open() } }
        model.actions.reachedEnd = { [weak self] in self?.loadMore($0) }
        model.actions.saveKey = { [weak self] in self?.saveKey($1, for: $0) }
        model.actions.settingsChanged = { [weak self] in self?.useSettings() }
        model.actions.download = { [weak self] in self?.download($0) }
    }

    // MARK: Dictations and words

    private func keep(_ new: PillCore.Dictation) {
        model.dictations.insert(new, at: 0)
        model.hasDictated = true
        store { try await $0.save(new) }
    }

    private func save(_ term: Term) {
        if let index = model.terms.firstIndex(where: { $0.id == term.id }) { model.terms[index] = term } else { model.terms.insert(term, at: 0) }
        dictation.terms = model.terms
        store { try await $0.save(term) }
    }

    private func loadMore(_ place: WindowModel.Place) {
        guard let library, !loadedAll.contains(place) else { return }
        loadedAll.insert(place)
        Task {
            var more = false
            if place == .dictations, let last = model.dictations.last {
                let older = (try? await library.dictations(before: last.date, limit: Self.page)) ?? []
                let have = Set(model.dictations.map(\.id))
                model.dictations += older.filter { !have.contains($0.id) }
                more = older.count == Self.page
            } else if place == .meetings, let last = model.meetings.last {
                let older = (try? await library.meetings(before: last.start, limit: Self.page)) ?? []
                let have = Set(model.meetings.map(\.id))
                model.meetings += older.filter { !have.contains($0.id) }
                more = older.count == Self.page
            }
            if more { loadedAll.remove(place) }
        }
    }

    // MARK: Search

    private func search(_ words: String) {
        searching?.cancel()
        guard let library, words.contains(where: { $0.isLetter || $0.isNumber }) else { return model.hits = [] }
        searching = Task {
            guard let hits = try? await library.search(words, limit: 40), !Task.isCancelled else { return }
            model.hits = hits
        }
    }

    private func open(_ hit: Hit) {
        model.isSearching = false
        switch hit.place {
        case .dictation(let id): openDictation(id)
        case .meeting(let id): openMeeting(id)
        case .line(let meeting, let line): openMeeting(meeting, at: line)
        }
    }

    private func openDictation(_ id: UUID) {
        model.dictationToShow = nil
        Task {
            if !model.dictations.contains(where: { $0.id == id }), let found = try? await library?.dictation(id) {
                // Older than what's loaded. Load down to it, so nothing in between looks missing.
                while !model.dictations.contains(where: { $0.id == id }), !loadedAll.contains(.dictations), let last = model.dictations.last, last.date >= found.date {
                    guard let older = try? await library?.dictations(before: last.date, limit: Self.page), !older.isEmpty else { break }
                    let have = Set(model.dictations.map(\.id))
                    model.dictations += older.filter { !have.contains($0.id) }
                }
            }
            model.place = .dictations
            if model.dictations.contains(where: { $0.id == id }) { model.dictationToShow = id }
        }
    }

    // MARK: A meeting

    func openMeeting(_ id: UUID, at line: UUID? = nil) {
        reading?.cancel()
        if model.place != .meeting(id) {
            asking?.cancel()
            model.answer = nil
            model.lines = []
            model.notesState = draft?.meeting == id ? .writing : .idle
        }
        model.isReadingLines = true
        model.lineToShow = nil
        if line != nil { model.showsTranscript = true }
        reading = Task {
            if !model.meetings.contains(where: { $0.id == id }), let found = try? await library?.meeting(id) {
                // Older than what's loaded. Keep the list newest first.
                let index = model.meetings.firstIndex { $0.start < found.start } ?? model.meetings.endIndex
                model.meetings.insert(found, at: index)
            }
            guard !Task.isCancelled else { return }
            model.place = .meeting(id)
            // While it's being recorded, the newest lines are here before they're on disk.
            let lines = if let call, call.id == id { call.lines } else { (try? await library?.lines(of: id)) ?? [] }
            guard !Task.isCancelled else { return }
            model.lines = lines
            model.isReadingLines = false
            model.lineToShow = line
        }
    }

    /// The window's copy is the truth while it's open. It reaches the disk a moment after the last keystroke.
    func change(_ id: UUID, _ edit: (inout Meeting) -> Void) {
        guard let index = model.meetings.firstIndex(where: { $0.id == id }) else { return }
        edit(&model.meetings[index])
        saves[id]?.cancel()
        saves[id] = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await saveNow(id)
        }
    }

    private func saveNow(_ id: UUID) async {
        saves[id] = nil
        guard var meeting = model.meetings.first(where: { $0.id == id }), let library else { return }
        if let draft, draft.meeting == id { meeting.notes = draft.before }
        do { try await library.save(meeting) }
        catch { dictation.show(Toast(title: "Your notes couldn’t be saved", detail: Self.words(error)), for: nil) }
    }

    private func nameVoice(in id: UUID, number: Int, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard model.lines.allSatisfy({ $0.meetingID == id }) else { return }
        let old = model.lines
        model.lines = model.lines.map { line in
            guard case .other(number, _) = line.voice else { return line }
            var line = line
            line.voice = .other(number: number, name: name.isEmpty ? nil : name)
            return line
        }
        let lines = model.lines
        store { try await $0.setLines(lines, of: id) }
        // The notes say who said what, too.
        guard let meeting = model.meetings.first(where: { $0.id == id }) else { return }
        let isWriting = draft?.meeting == id, notes = isWriting ? draft?.before : meeting.notes
        // Anything else that changed the notes or the transcript since starts it afresh.
        if naming?.last != notes || naming?.from.map(\.id) != old.map(\.id) { naming = (old, notes, notes) }
        let named = naming.flatMap { Renaming(from: $0.from, to: lines).applied(to: $0.notes, of: meeting) }
        naming?.last = named
        if isWriting {
            namedMeanwhile = lines
            draft = (id, named)
        } else {
            change(id) { $0.notes = named }
        }
    }

    private func deleteMeeting(_ id: UUID) {
        guard call?.id != id else { return dictation.show(Toast(title: "This meeting is still being recorded", detail: "Stop it first, then delete it."), for: 6) }
        saves[id]?.cancel()
        saves[id] = nil
        if draft?.meeting == id { writing?.cancel(); draft = nil }
        endPass(on: id)
        try? recordings.delete(id)
        model.recordings.remove(id)
        if model.justStopped == id { model.justStopped = nil }
        model.meetings.removeAll { $0.id == id }
        if model.place == .meeting(id) { model.place = .meetings; model.lines = [] }
        store { try await $0.deleteMeeting(id) }
    }

    // MARK: Notes and questions

    private var noteWriter: NoteWriter? { engines.writers.first { $0.info.id == model.noteWriterID }.map { NoteWriter(writer: $0) } }

    private func writeNotes(for id: UUID, as template: Template) {
        guard draft == nil, call?.id != id, let library, let meeting = model.meetings.first(where: { $0.id == id }) else { return }
        guard let noteWriter else { return model.notesState = .failed("Choose who writes notes in Settings.") }
        if model.justStopped == id { model.justStopped = nil }
        // Who's writing now, even if another is chosen before it's done.
        let author = engines.writers.first { $0.info.id == model.noteWriterID }?.info.name
        draft = (id, meeting.notes)
        namedMeanwhile = nil
        model.notesState = .writing
        writing = Task {
            var notes = "", failure: String?, lines: [Line] = []
            do {
                // The transcript is being done again. Notes from the old one would point at lines that are about to go.
                while model.transcribing[id] != nil { try await Task.sleep(for: .milliseconds(200)) }
                lines = try await library.lines(of: id)
                for try await piece in noteWriter.notes(for: meeting, lines: lines, template: template, terms: model.terms) {
                    notes += piece
                    show(notes, on: id)
                }
                try Task.checkCancellation()
            } catch { failure = Task.isCancelled ? "" : Self.words(error) }
            guard let draft, draft.meeting == id else { return }
            self.draft = nil
            if let failure {
                show(draft.before, on: id)
                if model.place == .meeting(id) { model.notesState = failure.isEmpty ? .idle : .failed(failure) }
            } else {
                let said = namedMeanwhile ?? lines
                change(id) {
                    $0.notes = finished(Renaming(from: lines, to: said).applied(to: notes, of: $0) ?? notes, for: $0, said: said)
                    $0.writer = author
                    $0.templateID = template.id
                }
                if model.place == .meeting(id) { model.notesState = .idle }
                if model.keepRecordings == .untilNotes, call?.id != id, passes[id] == nil { forgetRecording(of: id) }
            }
        }
    }

    /// Puts back the notes from before.
    func stopWriting() { writing?.cancel() }

    private func show(_ notes: String?, on id: UUID) {
        guard let index = model.meetings.firstIndex(where: { $0.id == id }) else { return }
        model.meetings[index].notes = notes
    }

    private func ask(about id: UUID?, _ question: String) {
        asking?.cancel()
        guard let library else { return }
        guard let noteWriter else { return model.answer = .init(question: question, text: "", isWriting: false, failure: "Choose who answers questions in Settings.") }
        model.answer = .init(question: question, text: "", isWriting: true)
        asking = Task {
            var failure: String?
            do {
                let about = if let id { [id] } else { try await Self.meetings(about: question, in: library) }
                var material: [Transcript] = []
                for id in about {
                    if let meeting = try await library.meeting(id) { material.append(Transcript(meeting: meeting, lines: try await library.lines(of: id))) }
                }
                if id == nil {
                    guard !Task.isCancelled else { return }
                    for item in material {
                        let source = WindowModel.Source(meetingID: item.meeting.id, title: item.meeting.name, date: item.meeting.start)
                        for line in item.lines { model.answer?.sources[line.id] = source }
                    }
                }
                for try await piece in noteWriter.answer(question: question, meetings: material, terms: model.terms) {
                    guard !Task.isCancelled else { return }
                    model.answer?.text += piece
                }
            } catch { failure = Self.words(error) }
            guard !Task.isCancelled else { return }
            model.answer?.isWriting = false
            model.answer?.failure = failure
        }
    }

    /// The dozen meetings most likely to hold the answer: the ones that share the question's words, then the latest.
    private static func meetings(about question: String, in library: SQLiteLibrary) async throws -> [UUID] {
        var score: [UUID: Int] = [:]
        for word in Set(question.lowercased().split { !$0.isLetter && !$0.isNumber }) where word.count > 3 {
            var found: Set<UUID> = []
            for hit in try await library.search(String(word), limit: 60) {
                switch hit.place {
                case .meeting(let id), .line(let id, _): found.insert(id)
                case .dictation: break
                }
            }
            for id in found { score[id, default: 0] += 1 }
        }
        let latest = try await library.meetings(before: nil, limit: 12).map(\.id)
        let best = score.sorted { $0.value > $1.value }.map(\.key)
        return Array((best + latest.filter { score[$0] == nil }).prefix(12))
    }

    // MARK: Files

    private func export(_ id: UUID) {
        guard let library, let meeting = model.meetings.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = meeting.name.replacing("/", with: "-") + ".md"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        Task {
            do { try Data(Markdown.meeting(meeting, lines: try await library.lines(of: id)).utf8).write(to: file, options: .atomic) }
            catch { dictation.show(Toast(title: "That couldn’t be saved there", detail: "Pick another folder and try again."), for: 8) }
        }
    }

    private func exportAll() {
        guard let library else { return }
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories, panel.prompt) = (true, false, true, "Save here")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        Task {
            do {
                let count = try await library.exportAll(to: folder)
                dictation.show(Toast(title: "Saved \(count) \(count == 1 ? "file" : "files")", action: .init(label: "Show") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }), for: 8)
            } catch { dictation.show(Toast(title: "That couldn’t be saved there", detail: "Pick another folder and try again."), for: 8) }
        }
    }

    // MARK: Moving in from Wispr Flow

    private func lookForWispr() async {
        model.showsImport = !settings.bool(forKey: "ImportDismissed")
        switch model.imports {
        case .running, .finished: return
        default: break
        }
        guard let found = await wispr.look() else { return model.imports = .nothingFound }
        let theirs = await wispr.settings()
        model.imports = .found(.init(dictations: found.dictations, meetings: found.meetings + found.notes, words: found.terms, settings: theirs.map { apply($0, forReal: false) } ?? []))
    }

    func importWispr() {
        guard let library else { return }
        if case .running = model.imports { return }
        model.imports = .running(done: 0)
        Task {
            do {
                let report = try await wispr.run(into: library) { done in Task { @MainActor in self.importing(done) } }
                let applied = report.settings.map { apply($0, forReal: !settings.bool(forKey: "WisprSettingsApplied")) } ?? []
                let isFirst = !settings.bool(forKey: "WisprSettingsApplied")
                settings.set(true, forKey: "WisprSettingsApplied")
                // It has come across, so it isn't offered again.
                settings.set(true, forKey: "ImportDismissed")
                try await reload()
                model.imports = .finished(.init(dictations: report.dictations.brought, meetings: report.meetings.brought + report.notes.brought + report.completed,
                                                words: report.terms.brought, settings: isFirst ? applied : [],
                                                withoutTranscript: report.meetings.brought > 0 ? report.withoutTranscript : 0))
            } catch { model.imports = .failed(Self.words(error)) }
        }
    }

    private func importing(_ done: Double) {
        if case .running(let before) = model.imports, done > before { model.imports = .running(done: done) }
    }

    /// Takes on Wispr's settings that mean the same thing here, and returns what they're about. Only the first import changes
    /// anything, so importing again never undoes a choice made here since.
    private func apply(_ theirs: ImportedSettings, forReal: Bool) -> [String] {
        var taken: [String] = []
        func take<T>(_ name: String, _ value: T?, _ use: (T) -> Void) {
            guard let value else { return }
            taken.append(name)
            if forReal { use(value) }
        }
        take("sounds", theirs.playsSounds) { model.playsSounds = $0 }
        take("the pill", theirs.hidesBar) { model.showsPill = !$0 }
        take("meeting prompts", theirs.detectsMeetings) { model.asksWhenMeetingStarts = $0 }
        take("opening at login", theirs.opensAtLogin) { model.opensAtLogin = $0 }
        take("writing style", theirs.styles.isEmpty ? nil : theirs.styles) { settings.set($0, forKey: "Styles") }
        if forReal { useSettings() }
        return taken
    }

    // MARK: Engines and settings

    private func readSettings() {
        // An engine that was chosen once may be gone from the app since.
        if let old = settings.string(forKey: "Transcriber"), !engines.transcribers.contains(where: { $0.info.id == old }) { settings.removeObject(forKey: "Transcriber") }
        model.transcriberID = settings.string(forKey: "Transcriber") ?? "apple"
        model.cleanerID = settings.string(forKey: "Cleaner") ?? "none"
        model.microphoneID = settings.string(forKey: Microphone.setting) ?? ""
        model.noteWriterID = settings.string(forKey: "NoteWriter") ?? "apple-intelligence"
        (usualEars, usualCleaner, usualWriter) = (model.transcriberID, model.cleanerID, model.noteWriterID)
        model.keepRecordings = settings.string(forKey: "KeepRecordings").flatMap(WindowModel.KeepRecordings.init) ?? .week
        model.asksWhenMeetingStarts = settings.object(forKey: "AsksWhenMeetingStarts") as? Bool ?? true
        model.playsSounds = dictation.playsSounds
        model.showsPill = settings.object(forKey: "RestsVisible") as? Bool ?? true
        model.usesGoogle = !settings.bool(forKey: "NoGoogle")
        model.opensAtLogin = SMAppService.mainApp.status == .enabled
        useEngines()
    }

    /// Every switch lands here, from the window, the menu bar or an import, so they never disagree.
    func useSettings() {
        settings.set(model.microphoneID.isEmpty ? nil : model.microphoneID, forKey: Microphone.setting)
        // Only a choice is remembered. What was picked for them may change, such as when Apple Intelligence is switched on.
        if model.transcriberID != usualEars || settings.string(forKey: "Transcriber") != nil { settings.set(model.transcriberID, forKey: "Transcriber") }
        if model.cleanerID != usualCleaner || settings.string(forKey: "Cleaner") != nil { settings.set(model.cleanerID, forKey: "Cleaner") }
        if model.noteWriterID != usualWriter || settings.string(forKey: "NoteWriter") != nil { settings.set(model.noteWriterID, forKey: "NoteWriter") }
        settings.set(model.keepRecordings.rawValue, forKey: "KeepRecordings")
        settings.set(model.asksWhenMeetingStarts, forKey: "AsksWhenMeetingStarts")
        settings.set(model.showsPill, forKey: "RestsVisible")
        useEngines()
        guard isForReal else { return }
        dictation.model.restsVisible = model.showsPill
        if dictation.playsSounds != model.playsSounds { dictation.playsSounds = model.playsSounds }
        let isOn = SMAppService.mainApp.status == .enabled
        guard isOn != model.opensAtLogin else { return }
        do { if model.opensAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch {
            model.opensAtLogin = isOn
            dictation.show(Toast(title: "Couldn’t change that", detail: "macOS manages this under Login Items in System Settings."), for: 6)
        }
    }

    /// Until someone chooses, the app uses what works on this Mac right now. Nothing goes to a company unless they pick it.
    private func pickUsual() {
        func firstReady(_ all: [WindowModel.Choice]) -> String? { all.first { $0.info.isLocal && $0.readiness == .ready && $0.info.id != "none" }?.info.id }
        if settings.string(forKey: "Transcriber") == nil, model.transcriberID == usualEars, let ready = firstReady(model.transcribers) { usualEars = ready; model.transcriberID = ready }
        if settings.string(forKey: "NoteWriter") == nil, model.noteWriterID == usualWriter, let ready = firstReady(model.writers) { usualWriter = ready; model.noteWriterID = ready }
        if settings.string(forKey: "Cleaner") == nil, model.cleanerID == usualCleaner { usualCleaner = firstReady(model.cleaners) ?? "none"; model.cleanerID = usualCleaner }
        useEngines()
    }

    private func useEngines() {
        dictation.ears = engines.transcribers.first { $0.info.id == model.transcriberID } ?? parakeet
        dictation.cleaner = engines.cleaners.first { $0.info.id == model.cleanerID }
        if isForReal, model.transcriberID == parakeet.info.id { Task { [parakeet] in await parakeet.warmUp() } }
        dictation.style = { [settings] in Styles.style(for: $0, from: settings.dictionary(forKey: "Styles") as? [String: String] ?? [:]) }
    }

    /// The window came back. A permission may have been granted, an app installed or a server started since last time.
    func refresh() async {
        await readCalendar()
        if !isFollowingCalendar { watching.append(Task { await followCalendar() }) }
        await refreshChoices()
        model.microphones = Microphone.all
        checkSteps()
        await lookForWispr()
    }

    func refreshChoices() async {
        var listeners: [WindowModel.Choice] = []
        for engine in engines.transcribers {
            var choice = WindowModel.Choice(info: engine.info, readiness: await engine.readiness())
            if choice.readiness != .ready { choice.downloadSize = engine is ParakeetSpeech ? "about 600 MB" : engine is AppleSpeech && choice.readiness.isDownload ? "free from Apple" : nil }
            listeners.append(choice)
        }
        model.transcribers = listeners
        let all = await withTaskGroup(of: (String, Readiness).self) { group in
            for writer in engines.cleaners + engines.writers { group.addTask { (writer.info.id, await writer.readiness()) } }
            var found: [String: Readiness] = [:]
            for await (id, readiness) in group { found[id] = readiness }
            return found
        }
        func choice(_ writer: any Writer) -> WindowModel.Choice {
            let company = Self.companies[writer.info.id]
            return .init(info: writer.info, readiness: all[writer.info.id] ?? .ready, takesKey: company != nil && writer.info.id != "claude-code", sentTo: company)
        }
        model.writers = engines.writers.map(choice)
        model.cleaners = engines.cleaners.map(choice)
            + [.init(info: EngineInfo(id: "none", name: "No AI", detail: "Your own words, with the ums taken out.", isLocal: true), readiness: .ready)]
        pickUsual()
    }

    private static let companies = ["claude-code": "Anthropic", "claude": "Anthropic", "openai": "OpenAI", "gemini": "Google"]

    private func saveKey(_ key: String, for id: String) {
        do { try keys.save(key, for: id) }
        catch { dictation.show(Toast(title: "Your key wasn’t saved", detail: Self.words(error)), for: 8) }
        Task { await refreshChoices() }
    }

    private func download(_ id: String) {
        let apple = engines.transcribers.lazy.compactMap { $0 as? AppleSpeech }.first
        guard model.downloads[id] == nil, id == parakeet.info.id || id == apple?.info.id else { return }
        model.downloads[id] = 0
        model.downloadProblem = nil
        let progress: @Sendable (Double) -> Void = { done in Task { @MainActor in if self.model.downloads[id] != nil { self.model.downloads[id] = done } } }
        Task {
            do { if id == parakeet.info.id { try await parakeet.download(progress: progress) } else { try await apple?.download(progress: progress) } }
            catch { model.downloadProblem = Self.words(error) }
            model.downloads[id] = nil
            await refreshChoices()
        }
    }
}

/// How formal to be depends on where the words are going.
enum Styles {
    private static let kinds: [(kind: String, apps: Set<String>)] = [
        ("email", ["com.apple.mail", "com.microsoft.Outlook", "com.superhuman.electron", "com.readdle.SparkDesktop", "com.mimestream.Mimestream"]),
        ("work", ["com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.linear", "notion.id"]),
        ("personal", ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop", "com.hnc.Discord"]),
    ]

    static func style(for app: AppRef?, from chosen: [String: String]) -> Cleaner.Style {
        let kind = kinds.first { $0.apps.contains(app?.id ?? "") }?.kind ?? "other"
        let name = chosen[kind]?.lowercased() ?? ""
        return name.contains("formal") && !name.contains("informal") ? .formal : name.contains("casual") ? .casual : .plain
    }
}

private extension Readiness {
    /// Something is missing that can be fetched, as opposed to something this Mac can't do.
    var isDownload: Bool { if case .needs = self { true } else { false } }
}
