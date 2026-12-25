import AppKit
import AVFoundation
import Engines
import Meetings
import PillCore

/// Recording meetings, the transcripts that come out of them, and the calendar they come from.
extension Studio {
    /// The meeting being recorded right now.
    final class Call {
        let id: UUID
        let recorder: MeetingRecorder
        var lines: [Line] = []
        var troubles: [Meetings.Side?: WindowModel.Trouble] = [:]
        var listening: Task<Void, Never>?
        /// The last line on its way to the library. Each waits for the one before.
        var saving: Task<Void, Never>?
        /// Set while a stop is held back until the disk has room for the last of the sound.
        var waitingForRoom: Task<Void, Never>?
        /// Loudness, newest last, about twenty a second.
        var levels: [Meetings.Side: [Double]] = [.me: [], .them: []]
        /// On a call with one other person, "them" can only be them.
        let onlyOther: String?
        /// Phone calls ask afterwards whether they're worth keeping.
        let isPhone: Bool

        init(id: UUID, recorder: MeetingRecorder, onlyOther: String?, isPhone: Bool) {
            (self.id, self.recorder, self.onlyOther, self.isPhone) = (id, recorder, onlyOther, isPhone)
        }

        func named(_ line: Line) -> Line {
            guard case .other(let number, nil) = line.voice, let onlyOther else { return line }
            var line = line
            line.voice = .other(number: number, name: onlyOther)
            return line
        }

        func hear(_ level: Double, _ side: Meetings.Side) {
            levels[side]!.append(level)
            if levels[side]!.count > 400 { levels[side]!.removeFirst(200) }
        }

        func loudness(_ side: Meetings.Side, _ stepsAgo: Int) -> Double {
            let heard = levels[side]!
            return stepsAgo >= 0 && stepsAgo < heard.count ? heard[heard.count - 1 - stepsAgo] : 0
        }
    }

    func connectCalls() {
        model.loudness = { [weak self] side, ago in self?.call?.loudness(side == .me ? .me : .them, ago) ?? 0 }
        model.actions.record = { [weak self] in self?.record($0) }
        model.actions.join = { [weak self] event in
            if let link = event.join { NSWorkspace.shared.open(link) }
            // The call is about to open. Our window mustn't land on top of it.
            self?.record(event, comingForward: event.join == nil)
        }
        model.actions.keepRecording = { [weak self] in self?.keepRecording($0) }
        model.actions.pause = { [weak self] in self?.pause() }
        model.actions.stop = { [weak self] in Task { await self?.stopRecording(thenRefine: true) } }
        model.actions.transcribeAgain = { [weak self] in self?.transcribeAgain($0) }
        model.actions.recover = { [weak self] id in
            self?.model.cutOff = nil
            self?.openMeeting(id)
            self?.transcribeAgain(id)
        }
        model.actions.connectCalendar = { [weak self] in Task { await self?.connectCalendar() } }
        model.actions.addGoogleAccount = { [weak self] in
            CalendarReader.openInternetAccounts()
            guard let self else { return }
            model.isAddingGoogle = !model.hasGoogle
            addingGoogleSince = .now
            checkSteps()
        }
        model.actions.skipGoogle = { [weak self] in
            self?.settings.set(true, forKey: "NoGoogle")
            self?.model.usesGoogle = false
            self?.model.isAddingGoogle = false
        }
        model.actions.chooseGoogleCalendars = { CalendarReader.openGoogleChoices() }
        model.actions.openPrivacy = { permission in
            let page = switch permission { case .calendar: "Calendars"; case .microphone: "Microphone"; case .callSound: "ScreenCapture" }
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(page)")!)
        }
    }

    // MARK: Recording

    func record(_ event: Upcoming?, comingForward: Bool = true) {
        // Stopped by mistake, or dropped off the call: carry the same meeting on instead of starting a second one.
        let earlier = event.flatMap { event in model.meetings.first { $0.eventID == event.id && $0.origin == .here && model.recordings.contains($0.id) } }
        record(earlier ?? Meeting(title: event?.title ?? "Meeting at \(Date.now.formatted(date: .omitted, time: .shortened))", people: event?.people ?? [], eventID: event?.id),
               comingForward: comingForward)
    }

    private func keepRecording(_ id: UUID) {
        guard let meeting = model.meetings.first(where: { $0.id == id }), meeting.origin == .here else { return }
        record(meeting, comingForward: false)
    }

    private func recordPhoneCall() {
        record(Meeting(title: "Phone call at \(Date.now.formatted(date: .omitted, time: .shortened))", app: MeetingDetector.phone), comingForward: false, isPhone: true)
    }

    private func record(_ meeting: Meeting, comingForward: Bool, isPhone: Bool = false) {
        guard call == nil else { return dictation.show(Toast(title: "Already recording a meeting", detail: "Stop that one first."), for: 5) }
        guard let library else { return dictation.show(Toast(title: "The library isn’t open", detail: model.libraryProblem ?? "Try again in a moment."), for: 8) }
        var meeting = meeting
        meeting.end = nil
        model.justStopped = nil
        // There's more to come, so anything being made from the first part would be out of date, and would write over the rest.
        endPass(on: meeting.id)
        if let draft, draft.meeting == meeting.id { meeting.notes = draft.before; stopWriting() }

        let recorder = MeetingRecorder(recordings: recordings, hints: Hints.list(terms: model.terms, people: meeting.people))
        let call = Call(id: meeting.id, recorder: recorder, onlyOther: meeting.people.count == 1 ? meeting.people[0].name : nil, isPhone: isPhone)
        self.call = call
        if let index = model.meetings.firstIndex(where: { $0.id == meeting.id }) { model.meetings[index] = meeting } else { model.meetings.insert(meeting, at: 0) }
        model.cutOff = nil
        model.recordings.remove(meeting.id)

        call.listening = Task {
            do {
                try await library.save(meeting)
                call.lines = try await library.lines(of: meeting.id)
                let before = recordings.all().first { $0.meetingID == meeting.id }?.seconds ?? 0
                let events = try await recorder.start(meetingID: meeting.id)
                model.live = .init(meetingID: meeting.id, started: .now.addingTimeInterval(-before))
                openMeeting(meeting.id)
                if comingForward { showWindow() }
                else if !dictation.model.appIsInFront {
                    dictation.show(Toast(title: "Recording \(meeting.name)", action: .init(label: "Open the meeting") {
                        self.dictation.model.toast = nil
                        self.openMeeting(meeting.id)
                        self.showWindow()
                    }), for: 6)
                }
                checkSteps()
                for await event in events { await take(event, from: call) }
            } catch {
                self.call = nil
                model.live = nil
                change(meeting.id) { $0.end = .now }
                dictation.show(Toast(title: "The recording didn’t start", detail: Self.words(error)), for: nil)
            }
        }
    }

    private func take(_ event: MeetingEvent, from call: Call) async {
        switch event {
        case .level(let side, let level): call.hear(Double(level), side)
        case .settling(let side, let line):
            var coming = (model.live?.coming ?? []).filter { ($0.voice == .me) != (side == .me) }
            if let line { coming.append(call.named(line)) }
            coming.sort { $0.start < $1.start }
            if model.live?.coming != coming { model.live?.coming = coming }
        case .line(let line):
            let line = call.named(line)
            // It takes the place of the words that were settling, in the same moment.
            model.live?.coming.removeAll { $0.id == line.id }
            // Lines settle a little out of order when both sides talk.
            let index = call.lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0
            call.lines.insert(line, at: index)
            if model.place == .meeting(call.id), !model.isReadingLines { model.lines = call.lines }
            // In order, but without holding up the next words on their way to the screen.
            call.saving = Task { [before = call.saving, library] in
                await before?.value
                do { try await library?.append(line) }
                catch { dictation.show(Toast(title: "The transcript isn’t being saved", detail: "The recording is. \(Self.words(error))"), for: 10) }
            }
        case .quiet(let minutes) where minutes == 5 || minutes == 20:
            dictation.show(Toast(title: "Still in the meeting?", detail: "The other side has been quiet for \(minutes) minutes.", action: stopAction), for: 20)
        case .quiet: break
        case .trouble(let side, let words):
            let trouble = Self.trouble(side, words)
            call.troubles[side] = trouble
            model.live?.trouble = trouble
            if let refused = trouble.fix { model.refused.insert(refused) }
        case .wordsMissing(let words):
            dictation.show(Toast(title: "No live words right now", detail: words + " The transcript comes after the meeting."), for: 10)
        case .recovered(let side):
            call.troubles[side] = nil
            model.live?.trouble = call.troubles.values.first
            // Sound is getting through, so whatever was switched off is on.
            if side == .me { model.refused.remove(.microphone) } else if side == .them { model.refused.remove(.callSound) }
        }
    }

    /// Two short sentences someone can take in while they're talking. The recorder already keeps trying by itself.
    private static func trouble(_ side: Meetings.Side?, _ words: String) -> WindowModel.Trouble {
        switch side {
        case .me where AVCaptureDevice.authorizationStatus(for: .audio) == .denied:
            .init(title: "We can’t hear you.", advice: "Switch on \(Brand.name) under Microphone.", fix: .microphone)
        case .me: .init(title: "We can’t hear you.", advice: "Check that your microphone is connected and not muted.")
        case .them where CallSound.access == .allowed:
            .init(title: "We can’t hear the other side.", advice: "Trying again. Check that the call is playing on this Mac.")
        case .them: .init(title: "We can’t hear the other side.", advice: "Switch on \(Brand.name) under Screen & System Audio Recording.", fix: .callSound)
        case nil: .init(title: "The recording can’t be saved.", advice: "Free some space on this Mac. Until then it’s held in memory.")
        }
    }

    private var stopAction: Toast.Action {
        .init(label: "Stop") { [weak self] in
            self?.dictation.model.toast = nil
            Task { await self?.stopRecording(thenRefine: true) }
        }
    }

    private func pause() {
        guard let call, let live = model.live else { return }
        call.waitingForRoom?.cancel()
        call.waitingForRoom = nil
        if let since = live.pausedAt {
            model.live?.pausedFor += Date.now.timeIntervalSince(since)
            model.live?.pausedAt = nil
            model.live?.isPaused = false
            Task { await call.recorder.resume() }
        } else {
            model.live?.pausedAt = .now
            model.live?.isPaused = true
            Task { await call.recorder.pause() }
        }
    }

    /// Seconds that would be lost by quitting now.
    var unsavedSeconds: Double { get async { await call?.recorder.unsavedSeconds ?? 0 } }

    func stopRecording(thenRefine: Bool, losingUnsaved: Bool = false) async {
        guard let call, model.live != nil else { return }
        if !losingUnsaved, await call.recorder.unsavedSeconds > 0 { return waitForRoom(call, thenRefine: thenRefine) }
        guard self.call === call, model.live != nil else { return }
        call.waitingForRoom?.cancel()
        model.live = nil
        let recording = await call.recorder.stop()
        // The last words are still settling. They're saved as they arrive.
        await call.listening?.value
        await call.saving?.value
        guard self.call === call else { return }
        self.call = nil
        change(call.id) { $0.end = .now }
        guard recording != nil else { return }
        model.recordings.insert(call.id)
        guard thenRefine else { return }
        transcribeAgain(call.id)
        if call.isPhone, !dictation.model.appIsInFront { askToKeep(call.id) } else { offerToKeepRecording(call.id) }
    }

    /// Not every phone call is worth having. Nothing said means it's kept.
    private func askToKeep(_ id: UUID) {
        undecided.insert(id)
        let deciding = Task {
            try? await Task.sleep(for: .seconds(32))
            if !Task.isCancelled { undecided.remove(id) }
        }
        dictation.show(Toast(title: "Phone call saved", detail: "Don’t need it? Delete the recording and the transcript.", action: .init(label: "Delete", isQuiet: true) { [weak self] in
            deciding.cancel()
            self?.turnDown(id)
        }), for: 30)
    }

    /// Gone for good only once the chance to take it back has passed.
    private func turnDown(_ id: UUID) {
        leaving[id] = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            leaving[id] = nil
            undecided.remove(id)
            model.actions.delete(.meeting(id))
        }
        dictation.show(Toast(title: "Deleting the phone call", action: .init(label: "Keep it") { [weak self] in
            self?.leaving.removeValue(forKey: id)?.cancel()
            self?.undecided.remove(id)
            self?.dictation.model.toast = nil
        }), for: 8)
    }

    /// Stopping is one click, so it has to be as easy to take back.
    private func offerToKeepRecording(_ id: UUID) {
        model.justStopped = id
        Task {
            try? await Task.sleep(for: .seconds(600))
            if model.justStopped == id, call == nil { model.justStopped = nil }
        }
        guard !dictation.model.appIsInFront else { return }
        dictation.show(Toast(title: "Meeting saved", detail: "The transcript is being tidied up.", action: .init(label: "Keep recording") { [weak self] in
            self?.dictation.model.toast = nil
            self?.keepRecording(id)
        }), for: 10)
    }

    /// Losing sound for good is never one click away.
    static func confirmLosing(_ seconds: Double, byQuitting: Bool) -> Bool {
        let alert = NSAlert(), lost = max(1, Int(seconds.rounded(.up)))
        let much = lost == 1 ? "second" : lost < 90 ? "\(lost) seconds" : "\(lost / 60) minutes"
        alert.messageText = byQuitting ? "Quit and lose the last \(much) of this meeting?" : "Lose the last \(much) of this meeting?"
        alert.informativeText = "This Mac has no space left to save them. Free some up and they’re saved by themselves."
        alert.addButton(withTitle: "Keep them")
        alert.addButton(withTitle: byQuitting ? "Quit and lose them" : "Lose them").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// The meeting is over but the disk is full. Stop listening, keep the sound, and finish by itself once it fits.
    private func waitForRoom(_ call: Call, thenRefine: Bool) {
        guard self.call === call, model.live != nil else { return }
        if model.live?.isPaused == false { pause() }
        call.waitingForRoom?.cancel()
        call.waitingForRoom = Task {
            let seconds = max(1, Int(await call.recorder.unsavedSeconds.rounded(.up)))
            let toast = Toast(title: "The last \(seconds < 90 ? "\(seconds) seconds" : "\(seconds / 60) minutes") won’t fit on this Mac",
                              detail: "Free up some space and the meeting finishes by itself.",
                              action: .init(label: "Finish without them", isQuiet: true) {
                                  guard Self.confirmLosing(Double(seconds), byQuitting: false) else { return }
                                  self.dictation.model.toast = nil
                                  Task { await self.stopRecording(thenRefine: thenRefine, losingUnsaved: true) }
                              })
            dictation.show(toast, for: nil)
            while await call.recorder.unsavedSeconds > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { break }
            }
            if dictation.model.toast?.id == toast.id { dictation.model.toast = nil }
            guard !Task.isCancelled else { return }
            call.waitingForRoom = nil
            await stopRecording(thenRefine: thenRefine)
        }
    }

    // MARK: Transcripts, again

    /// Goes back over the recording with the chosen speech engine. Where it fails, the live words stay.
    func transcribeAgain(_ id: UUID) {
        guard passes[id] == nil, call?.id != id, draft?.meeting != id, let library else { return }
        model.transcribing[id] = 0
        let engine = engines.transcribers.first { $0.info.id == model.transcriberID } ?? AppleSpeech()
        passes[id] = Task {
            // Whoever ends this pass early has already cleared these, and may have started another.
            defer { if !Task.isCancelled { passes[id] = nil; model.transcribing[id] = nil } }
            do {
                guard let recording = await Self.find(id, in: recordings), let meeting = try await library.meeting(id) else {
                    model.recordings.remove(id)
                    throw Plain("The recording isn’t on this Mac any more.")
                }
                let old = try await library.lines(of: id)
                // Parakeet takes one recording at a time.
                let refiner = Refiner(engine, hints: Hints.list(terms: model.terms, people: meeting.people), atOnce: engine.info.id == "parakeet" ? 1 : 3)
                let result = try await refiner.refine(recording, live: old) { done in Task { @MainActor in if self.model.transcribing[id] != nil { self.model.transcribing[id] = done } } }
                try Task.checkCancellation()
                if let problem = result.problem {
                    dictation.show(Toast(title: result.lines.isEmpty ? "There’s no transcript yet" : "Some of the transcript wasn’t improved",
                                         detail: problem + (result.lines.isEmpty ? " The recording is safe, so you can transcribe it again." : "")), for: 12)
                }
                guard !result.lines.isEmpty, model.meetings.contains(where: { $0.id == id }) else { return }
                let onlyOther = meeting.people.count == 1 ? meeting.people[0].name : nil, words = model.terms
                let new = result.lines.map { line in
                    var line = line
                    if case .other(let number, nil) = line.voice, let onlyOther { line.voice = .other(number: number, name: onlyOther) }
                    line.text = Spelling.apply(words.filter { $0.kind == .word }, to: line.text)
                    return line
                }
                try await library.setLines(new, of: id)
                if model.meetings.first(where: { $0.id == id })?.notes != nil { change(id) { $0.notes = $0.notes.map { Marks.move($0, from: old, to: new) } } }
                if model.place == .meeting(id) { model.lines = new }
            } catch is CancellationError {
            } catch { dictation.show(Toast(title: "Couldn’t transcribe that again", detail: Self.words(error)), for: 8) }
        }
    }

    /// Stops transcribing a meeting that has gone, or that has more to come.
    func endPass(on id: UUID) {
        passes.removeValue(forKey: id)?.cancel()
        model.transcribing[id] = nil
    }

    @concurrent private static func find(_ id: UUID, in recordings: Recordings) async -> Recording? { recordings.all().first { $0.meetingID == id } }

    func forgetRecording(of id: UUID) {
        try? recordings.delete(id)
        model.recordings.remove(id)
    }

    /// At launch: mend what a crash cut off, then clear out what's past its time.
    func tidyRecordings() async {
        guard let library, call == nil else { return }
        let (mended, kept) = await Self.tidy(recordings, removingOld: model.keepRecordings != .always)
        model.recordings = kept
        for recording in mended {
            guard var meeting = try? await library.meeting(recording.meetingID) else { continue }
            meeting.end = meeting.start.addingTimeInterval(recording.seconds)
            try? await library.save(meeting)
            if let index = model.meetings.firstIndex(where: { $0.id == meeting.id }) { model.meetings[index].end = meeting.end }
        }
        if let latest = mended.first(where: { cut in model.meetings.contains { $0.id == cut.meetingID } }), let meeting = model.meetings.first(where: { $0.id == latest.meetingID }) {
            model.cutOff = .init(meetingID: meeting.id, start: meeting.start, safe: latest.seconds)
        }
        // Anything else without an end was stopped before any sound reached the disk.
        for meeting in model.meetings where meeting.end == nil {
            let last = (try? await library.lines(of: meeting.id))?.last?.end ?? 0
            change(meeting.id) { $0.end = $0.start.addingTimeInterval(last) }
        }
    }

    @concurrent private static func tidy(_ recordings: Recordings, removingOld: Bool) async -> ([Recording], Set<UUID>) {
        let mended = recordings.recoverUnfinished()
        if removingOld { recordings.removeOld() }
        return (mended, Set(recordings.all().map(\.meetingID)))
    }

    /// An app can stay open for weeks, so a launch isn't often enough.
    private func clearOldRecordings() async {
        guard call == nil, passes.isEmpty, model.keepRecordings != .always else { return }
        let gone = await Self.clearOld(recordings)
        model.recordings.subtract(gone)
    }

    @concurrent private static func clearOld(_ recordings: Recordings) async -> [UUID] { recordings.removeOld() }

    // MARK: Calendar and calls

    func startWatching() {
        watching = [
            Task { await followCalendar() },
            Task {
                for await event in MeetingDetector().events() { noticed(event) }
            },
            Task {
                var lastHourly = Date.now
                while !Task.isCancelled {
                    model.now = .now
                    remind()
                    if Date.now.timeIntervalSince(lastHourly) > 3600 {
                        lastHourly = .now
                        await readCalendar()
                        await clearOldRecordings()
                    }
                    try? await Task.sleep(for: .seconds(60 - Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) + 0.05))
                }
            },
        ]
    }

    func connectCalendar() async {
        await calendar.connect()
        await readCalendar()
        if !isFollowingCalendar { watching.append(Task { await followCalendar() }) }
    }

    func followCalendar() async {
        await readCalendar()
        guard case .on = model.calendar, !isFollowingCalendar else { return }
        isFollowingCalendar = true
        defer { isFollowingCalendar = false }
        for await _ in await calendar.changes() { await readCalendar() }
    }

    /// While somebody is signing in, the account is noticed as it arrives, and they're told, because they're looking at System Settings.
    func lookForGoogle() async {
        guard isForReal, model.isAddingGoogle else { return }
        await calendar.fetch()
        await readCalendar()
        if model.hasGoogle {
            model.isAddingGoogle = false
            // Its meetings follow a few seconds behind it.
            for _ in 0 ..< 10 where model.upcoming.isEmpty { try? await Task.sleep(for: .seconds(1)); await readCalendar() }
            dictation.show(Toast(title: "Google Calendar is connected", detail: model.upcoming.isEmpty ? nil : "\(Say.count(model.upcoming.count, "meeting", "meetings")) in the next week.",
                                 action: .init(label: "Show") { [weak self] in
                                     self?.dictation.model.toast = nil
                                     self?.model.place = .today
                                     self?.showWindow()
                                 }), for: 10)
        } else if Date.now.timeIntervalSince(addingGoogleSince) > 900 {
            model.isAddingGoogle = false
        }
    }

    func readCalendar() async {
        switch await calendar.state {
        case .off: model.calendar = .off
        case .refused: model.calendar = .refused
        case .on(let accounts):
            model.calendar = .on(accounts: accounts)
            let start = Calendar.current.startOfDay(for: .now)
            // Seven whole days, so the last one isn't cut off at whatever time it is now.
            model.upcoming = await calendar.upcoming(from: .now, to: Calendar.current.date(byAdding: .day, value: 8, to: start) ?? .now.addingTimeInterval(7 * 86_400))
        }
    }

    private func remind() {
        guard model.asksWhenMeetingStarts, model.live == nil, let next = model.upcoming.first(where: { (0 ... 75).contains($0.start.timeIntervalSinceNow) }), remindedOf.insert(next.id).inserted else { return }
        Task { await LiveTranscript.warmUp() }
        dictation.show(Toast(title: next.title, detail: "Starts in a minute.", action: .init(label: next.join == nil ? "Record now" : "Join and record") { [weak self] in
            self?.dictation.model.toast = nil
            self?.model.actions.join(next)
        }), for: 60)
    }

    private func noticed(_ event: MeetingDetector.Event) {
        switch event {
        case .started(let app):
            guard model.asksWhenMeetingStarts, call == nil else { return }
            Task { await LiveTranscript.warmUp() }
            let now = Date.now, event = model.upcoming.first { $0.start.addingTimeInterval(-600) <= now && $0.end > now }
            if app == MeetingDetector.phone {
                dictation.show(Toast(title: "You’re on a phone call", detail: "Tell them before you record.", action: .init(label: "Record now") { [weak self] in
                    self?.dictation.model.toast = nil
                    self?.recordPhoneCall()
                }), for: 25)
                return
            }
            dictation.show(Toast(title: "You’re on a call in \(app.name)", detail: event.map(\.title), action: .init(label: "Record now") { [weak self] in
                self?.dictation.model.toast = nil
                self?.record(event, comingForward: false)
            }), for: 25)
        case .ended:
            guard model.live != nil else { return }
            dictation.show(Toast(title: "The call looks over", detail: "Still recording.", action: stopAction), for: 60)
        }
    }
}
