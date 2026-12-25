import AppKit
import AVFoundation
import Engines
import Parakeet
import PillCore

/// Turns key presses into pasted words.
final class Dictation {
    let model = PillModel()
    let recorder = Recorder()
    private(set) var recent: [String] = []
    /// What listens, and what tidies up afterwards. No cleaner means your own words with the ums taken out.
    var ears: any Transcriber = AppleSpeech()
    var cleaner: (any Writer)?
    private let spare = AppleSpeech()
    /// Names and snippets the person has taught the app.
    var terms: [Term] = []
    /// How formal to be, by the app being typed into.
    var style: (AppRef?) -> Cleaner.Style = { _ in .plain }
    /// A dictation is done and can go in the library.
    var finished: (PillCore.Dictation) -> Void = { _ in }
    /// A recording that was cancelled or failed. Kept until it's finished or replaced by another.
    private(set) var unfinished: Take?
    private var unfinishedIsLatest = false
    var playsSounds: Bool {
        get { UserDefaults.standard.object(forKey: "Sounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "Sounds") }
    }
    /// Set by the coordinator so a click, a time limit and the key all agree on what's happening.
    var gestureEnded: () -> Void = {}
    var willOpen: () -> Void = {}
    var workingChanged: (Bool) -> Void = { _ in }

    private static let warning = Duration.seconds(19 * 60), limit = Duration.seconds(20 * 60)
    private var recording = false
    private var clock: Task<Void, Never>?
    private var toastTimer: Task<Void, Never>?
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var line: Task<Void, Never>?
    private var lastWarm = Date.distantPast
    private var lastProblem: Plain?

    // MARK: What the key says

    func handle(_ effect: Gesture.Effect) {
        switch effect {
        case .begin: begin()
        case .reveal: open(.holding)
        case .lock: open(.handsFree)
        case .finish: finish()
        case .discard: end(); recorder.abandon()
        case .cancel: cancel()
        }
    }

    private func begin() {
        guard canListen() else { return gestureEnded() }
        recording = true
        recorder.start { failure in
            guard let failure else { return }
            Task { @MainActor in self.microphoneFailed(failure) }
        }
        if Date.now.timeIntervalSince(lastWarm) > 60 {
            lastWarm = .now
            if let ears = ears as? ParakeetSpeech { Task { await ears.warmUp() } }
            if let cleaner = cleaner as? AppleIntelligence { Task { await cleaner.warmUp() } }
        }
        clock?.cancel()
        clock = Task {
            try? await Task.sleep(for: Self.warning)
            guard !Task.isCancelled else { return }
            show(Toast(title: "One minute left", detail: "Dictations stop at 20 minutes and paste what you said."), for: 10)
            try? await Task.sleep(for: Self.limit - Self.warning)
            guard !Task.isCancelled else { return }
            gestureEnded()
            finish()
        }
    }

    /// Someone holding fn before the microphone is on gets the question, or the switch, instead of silence.
    private func canListen() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: Task { await AVCaptureDevice.requestAccess(for: .audio) }
        default:
            show(Toast(title: "\(Brand.name) can’t hear you yet", detail: "Switch it on under Microphone.",
                       action: .init(label: "Open System Settings") { [weak self] in self?.model.toast = nil; Studio.openPrivacy("Microphone") }), for: 10)
        }
        return false
    }

    private func open(_ mode: PillModel.Mode) {
        guard recording else { return }
        let wasOpen = model.mode == .holding || model.mode == .handsFree
        willOpen()
        model.toast = nil
        model.mode = mode
        if !wasOpen { play(.start) }
    }

    private func end() {
        recording = false
        clock?.cancel()
        settle()
    }

    private func settle() {
        workingChanged(!jobs.isEmpty)
        guard !recording else { return }
        model.mode = jobs.isEmpty ? .idle : .working
    }

    func finish() {
        guard recording else { return }
        play(.stop)
        // Where they were when they let go is where the words belong.
        let id = UUID(), app = AppRef.inFront
        jobs[id] = Task {
            let take = await withCheckedContinuation { done in recorder.stop { done.resume(returning: $0) } }
            guard let take else { return complete(id) }
            enqueue(take, as: id, for: app)
        }
        end()
    }

    func cancel() {
        guard recording else { return }
        end()
        recorder.stop { take in
            guard let take else { return }
            Task { @MainActor in self.offerUndo(take) }
        }
    }

    /// Esc after letting go, before the words land.
    func stopWorking() {
        for job in jobs.values { job.cancel() }
    }

    // MARK: Words

    /// One at a time and in order, so talking again straight away never scrambles the text.
    private func enqueue(_ take: Take, as id: UUID, for app: AppRef?) {
        let ahead = line
        let job = Task {
            await ahead?.value
            await deliver(take, to: app)
            complete(id)
        }
        if jobs[id]?.isCancelled == true { job.cancel() }
        jobs[id] = job
        line = job
    }

    private func complete(_ id: UUID) {
        jobs[id] = nil
        settle()
    }

    private func deliver(_ take: Take, to app: AppRef?) async {
        do {
            try Task.checkCancellation()
            let heard = take.wasSilent ? "" : try await hear(take)
            try Task.checkCancellation()
            guard heard.contains(where: { $0.isLetter || $0.isNumber }) else {
                take.delete()
                if take.seconds > 1.5 {
                    show(Toast(title: "Didn’t hear anything", detail: take.wasSilent ? "The microphone was silent. Check it in Sound settings." : nil), for: 4)
                }
                return
            }
            // A twenty-minute dictation needs longer to tidy than a sentence does.
            let patience = Duration.seconds(max(4, take.seconds / 15))
            let isSparing = cleaner is AppleIntelligence
            let result = try await Cleaner(writer: cleaner, patience: patience, isSparing: isSparing).clean(heard, style: style(app), app: app?.name, terms: terms)
            // Esc counts right up to here. After this the words are on their way.
            try Task.checkCancellation()
            remember(result.text)
            if unfinished == take { unfinished = nil }
            take.delete()
            let landed = await paste(result.text, into: app)
            // Never keep something said into a password box.
            if landed != .passwordBox { finished(.init(heard: heard, text: result.text, app: app, seconds: take.seconds)) }
            // Say it once, not after every sentence.
            if landed == .pasted, let problem = result.problem, problem != lastProblem {
                show(Toast(title: isSparing ? "Pasted as you said it" : "Pasted without cleanup", detail: problem.message), for: 5)
            }
            // A sentence that needed no AI doesn't mean the AI is well again.
            if result.problem != nil || !isSparing { lastProblem = result.problem }
        } catch is CancellationError {
            offerUndo(take)
        } catch let reason as Plain {
            offerRetry(take, reason.message)
        } catch {
            offerRetry(take, "Try again, or pick another speech engine in Settings.")
        }
    }

    /// While Parakeet is still loading, such as in the first minute after it's downloaded, Apple's model takes its place.
    private func hear(_ take: Take) async throws -> String {
        let hints = Hints.list(terms: terms)
        if let parakeet = ears as? ParakeetSpeech, await !parakeet.isLoaded(within: .seconds(4)), await spare.readiness() == .ready {
            return try await spare.transcribe(take.url, hints: hints)
        }
        return try await ears.transcribe(take.url, hints: hints)
    }

    @discardableResult private func paste(_ text: String, into app: AppRef? = nil) async -> Paster.Outcome {
        let copy = Toast.Action(label: "Copy") { [weak self] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            self?.model.toast = nil
        }
        let outcome = await Paster.shared.deliver(text, into: app)
        switch outcome {
        case .pasted: break
        case .noTextBox: show(Toast(title: "Click a text box, then press ⌃⌘V", detail: text, action: copy), for: 10)
        case .switchedApps: show(Toast(title: "You switched apps. Press ⌃⌘V to paste here", detail: text, action: copy), for: 15)
        case .notTaken: show(Toast(title: "That app didn’t take the text", detail: "Press ⌃⌘V to try again.", action: copy), for: 10)
        case .passwordBox: show(Toast(title: "Not pasting into a password box", detail: "Click somewhere else, then press ⌃⌘V.", action: copy), for: 8)
        case .notAllowed: show(Toast(title: "\(Brand.name) can’t paste yet", detail: "Allow it under Accessibility.", action: copy), for: 10)
        }
        return outcome
    }

    /// ⌃⌘V. If the latest dictation never made it, finish that one first.
    func pasteLast() {
        if unfinishedIsLatest, unfinished != nil { return retryUnfinished() }
        guard let last = recent.first else { return show(Toast(title: "Nothing dictated yet"), for: 2) }
        model.toast = nil
        Task { await paste(last) }
    }

    func copyRecent(_ index: Int) {
        guard recent.indices.contains(index) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(recent[index], forType: .string)
    }

    /// Kept in memory only, and gone when the app quits.
    private func remember(_ text: String) {
        unfinishedIsLatest = false
        recent.insert(text, at: 0)
        if recent.count > 10 { recent.removeLast() }
    }

    // MARK: Second chances

    func recoverLeftovers() {
        unfinished = Recorder.leftover()
    }

    func retryUnfinished() {
        guard let unfinished else { return }
        again(unfinished)
    }

    private func keep(_ take: Take, wasWanted: Bool) {
        if let old = unfinished, old != take { old.delete() }
        unfinished = take
        unfinishedIsLatest = wasWanted
    }

    private func again(_ take: Take) {
        unfinishedIsLatest = false
        model.toast = nil
        let id = UUID()
        enqueue(take, as: id, for: AppRef.inFront)
        settle()
    }

    private func offerUndo(_ take: Take) {
        guard take.seconds > 0.6, !take.wasSilent else { return take.delete() }
        // Cancelled on purpose, so ⌃⌘V must never bring it back. Only Undo does.
        keep(take, wasWanted: false)
        show(Toast(title: "Dictation cancelled", action: .init(label: "Undo") { [weak self] in self?.again(take) }), for: 5)
    }

    private func offerRetry(_ take: Take, _ reason: String) {
        keep(take, wasWanted: true)
        show(Toast(title: "Couldn’t write that down", detail: reason, action: .init(label: "Try again") { [weak self] in self?.again(take) }), for: 30)
    }

    private func microphoneFailed(_ failure: Recorder.Failure) {
        gestureEnded()
        end()
        show(Toast(title: failure == .noMicrophone ? "No microphone found" : "The microphone wouldn’t start", detail: "Pick another one in Settings."), for: 6)
    }

    // MARK: Feedback

    func show(_ toast: Toast, for seconds: Double?) {
        willOpen()
        model.toast = toast
        toastTimer?.cancel()
        guard let seconds else { return }
        toastTimer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, model.toast?.id == toast.id else { return }
            model.toast = nil
        }
    }

    private func play(_ cue: Cue) {
        guard playsSounds else { return }
        cue.sound?.stop()
        cue.sound?.play()
    }
}
