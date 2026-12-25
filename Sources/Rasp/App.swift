import AppKit
import AVFoundation
import Meetings
import PillCore
import ServiceManagement

@main enum Main {
    static func main() {
        CallSound.answerIfAsked()
        Doctor.quitIfAsked()
        let app = NSApplication.shared
        if let doctor = Doctor(CommandLine.arguments) {
            app.setActivationPolicy(.prohibited)
            app.delegate = doctor
            withExtendedLifetime(doctor) { app.run() }
            return
        }
        app.setActivationPolicy(.accessory)
        if let check = Check(CommandLine.arguments) {
            app.delegate = check
            withExtendedLifetime(check) { app.run() }
            return
        }
        // A mistyped check must not start a second pill that also answers fn. Checks run from outside an app bundle.
        guard Bundle.main.bundleIdentifier != nil else {
            print("Unknown check. See Check.swift, or run build.sh to make the app.")
            exit(2)
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let dictation = Dictation()
    private lazy var studio = Studio(dictation: dictation)
    private lazy var window = WindowHost(model: studio.model)
    private var panel: PillPanel!
    private var item: NSStatusItem!
    private var keys: KeyTap?

    func applicationDidFinishLaunching(_: Notification) {
        // Two pills would both answer the fn key.
        if !Doctor.twins.isEmpty { return NSApp.terminate(nil) }

        dictation.recoverLeftovers()
        panel = PillPanel(model: dictation.model, meter: dictation.recorder.meter)
        dictation.model.restsVisible = studio.model.showsPill
        studio.showWindow = { [weak self] in self?.window.show() }
        dictation.willOpen = { [weak self] in self?.panel.settle() }
        dictation.gestureEnded = { [weak self] in self?.keys?.ended() }
        dictation.workingChanged = { [weak self] in self?.keys?.setWorking($0) }
        dictation.model.start = { [weak self] in self?.startByHand() }
        dictation.model.finish = { [weak self] in self?.keys?.ended(); self?.dictation.finish() }
        dictation.model.cancel = { [weak self] in self?.keys?.ended(); self?.dictation.cancel() }
        dictation.model.dismissToast = { [weak self] in
            guard let pill = self?.dictation.model else { return }
            if pill.toast != nil { pill.toast = nil } else { pill.isHushed = true; pill.hovering = false }
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: Brand.name)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        panel.orderFrontRegardless()
        Task { await followMeeting() }
        Task { await followTrouble() }
        Task { await studio.followSetup() }
        // First launch: the checklist is the first thing they see, not five questions from macOS.
        if studio.model.isNew { openWindow() }
        Task {
            await studio.open()
            studio.startWatching()
        }
        Task { await prepare() }
    }

    /// Opening the app again from the Dock, Finder or Spotlight means "show me the window".
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        openWindow()
        return false
    }

    func applicationDidBecomeActive(_: Notification) {
        dictation.model.appIsInFront = true
        Task { await studio.refresh() }
    }

    func applicationDidResignActive(_: Notification) { dictation.model.appIsInFront = false }

    /// A recording has to be closed properly, and the last words typed have to reach the disk.
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        Task {
            let seconds = await studio.unsavedSeconds
            let isSure = seconds == 0 || Studio.confirmLosing(seconds, byQuitting: true)
            if isSure { await studio.finish() }
            app.reply(toApplicationShouldTerminate: isSure)
        }
        return .terminateLater
    }

    /// Keeps the menu bar and the pill honest about a recording, wherever the window is.
    private func followMeeting() async {
        dictation.model.meetingLevel = { [weak self] in self.map { max($0.studio.model.loudness(.me, 0), $0.studio.model.loudness(.them, 0)) } ?? 0 }
        let model = studio.model
        for await meeting in Observations({ () -> PillModel.Meeting in
            guard let live = model.live else { return .none }
            return live.trouble != nil ? .trouble : live.isPaused ? .paused : .recording
        }) {
            dictation.model.meeting = meeting
            // For whoever wants to replace the app. The number is only true while this process is alive, so a crash leaves nothing wrong.
            UserDefaults.standard.set(meeting == .none ? nil : Int(getpid()), forKey: Doctor.isRecording)
            let (symbol, words) = switch meeting {
            case .none: ("waveform", Brand.name)
            case .recording: ("record.circle.fill", "Recording a meeting")
            case .paused: ("pause.circle", "Meeting recording paused")
            case .trouble: ("exclamationmark.triangle.fill", "The recording has a problem")
            }
            item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: words)
            item.button?.toolTip = words
        }
    }

    /// Keeps a card above the pill for as long as something is wrong, because the window may be behind the call.
    private func followTrouble() async {
        let model = studio.model
        var last: Problem?
        for await problem in Observations({ () -> Problem? in
            if let trouble = model.live?.trouble { return .recording(trouble) }
            // Until setting up is over, the window has the checklist.
            guard let step = model.steps.first(where: { !$0.isForMeetings && $0.state != .done }) else { return nil }
            if case .downloading = step.state { return nil }
            return .setup(step.kind, isNew: model.isNew)
        }) {
            // This is asked again with every word that's heard, and a card that was closed stays closed until something changes.
            guard problem != last else { continue }
            last = problem
            dictation.model.standing = problem.map(card)
        }
    }

    private enum Problem: Equatable {
        case recording(WindowModel.Trouble)
        case setup(WindowModel.Step.Kind, isNew: Bool)
    }

    private func card(for problem: Problem) -> Toast {
        let model = studio.model
        switch problem {
        case .recording(let trouble):
            // Cards have no full stop in their titles. The window writes this one as a sentence.
            return Toast(title: trouble.title.trimmingCharacters(in: ["."]), detail: trouble.advice, action: trouble.fix.map { fix in .init(label: "Open System Settings") { model.actions.openPrivacy(fix) } }
                ?? .init(label: "Open the meeting") { [weak self] in
                    if let id = model.live?.meetingID { model.place = .meeting(id) }
                    self?.openWindow()
                })
        case .setup(_, isNew: true):
            return Toast(title: "\(Brand.name) isn’t ready yet", detail: "There’s a short list to finish.", action: .init(label: "Finish setup") { [weak self] in
                model.place = .today
                self?.openWindow()
            })
        case .setup(let kind, isNew: false):
            let (title, detail, label) = switch kind {
            case .microphone: ("\(Brand.name) can’t hear you", "Switch it on under Microphone.", "Open System Settings")
            case .speech: ("One download left before you can talk", "It’s free, and listens on this Mac.", "Download")
            default: ("\(Brand.name) can’t hear the fn key", "Switch it on under Accessibility.", "Open System Settings")
            }
            return Toast(title: title, detail: detail, action: .init(label: label) { model.actions.takeStep(kind) })
        }
    }

    @objc private func openWindow() { window.show() }

    // MARK: Getting ready

    /// Asks for nothing. The checklist does that, one thing at a time and when the person is ready.
    private func prepare() async {
        while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(1)) }

        let keys = KeyTap(
            onEffect: { [weak self] effect in DispatchQueue.main.async { self?.dictation.handle(effect) } },
            onShortcut: { [weak self] shortcut in
                DispatchQueue.main.async {
                    switch shortcut {
                    case .pasteLast: self?.dictation.pasteLast()
                    case .stopWorking: self?.dictation.stopWorking()
                    }
                }
            }
        )
        guard keys.start() else {
            return dictation.show(Toast(title: "macOS hasn’t let the pill hear fn yet", detail: "Quit \(Brand.name) from the menu bar and open it again."), for: nil)
        }
        self.keys = keys
    }

    private func startByHand() {
        keys?.clickStart()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add("Open \(Brand.name)", #selector(openWindow), to: menu)
        if studio.model.live != nil { add("Stop recording", #selector(stopMeeting), to: menu) }
        else { add("Record now", #selector(recordMeeting), to: menu) }
        menu.addItem(.separator())
        let paste = add("Paste last dictation", #selector(pasteLast), to: menu)
        paste.keyEquivalent = "v"
        paste.keyEquivalentModifierMask = [.command, .control]
        if dictation.unfinished != nil { add("Finish the dictation that was cut off", #selector(finishUnfinished), to: menu) }
        if !dictation.recent.isEmpty {
            let recent = NSMenu()
            for (index, text) in dictation.recent.enumerated() {
                let line = add(text.count > 60 ? String(text.prefix(60)) + "…" : text, #selector(copyRecent(_:)), to: recent)
                line.tag = index
                line.toolTip = "Copy"
            }
            let parent = menu.addItem(withTitle: "Copy a recent one", action: nil, keyEquivalent: "")
            parent.submenu = recent
        }
        menu.addItem(.separator())
        add("Show the pill when idle", #selector(toggleRest), to: menu).state = studio.model.showsPill ? .on : .off
        add("Sounds", #selector(toggleSounds), to: menu).state = studio.model.playsSounds ? .on : .off
        add("Open at login", #selector(toggleLogin), to: menu).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        add("Quit \(Brand.name)", #selector(quit), to: menu)
    }

    @discardableResult private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let line = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        line.target = self
        return line
    }

    @objc private func pasteLast() { dictation.pasteLast() }
    @objc private func finishUnfinished() { dictation.retryUnfinished() }
    @objc private func copyRecent(_ sender: NSMenuItem) { dictation.copyRecent(sender.tag) }
    @objc private func toggleRest() {
        studio.model.showsPill.toggle()
        studio.useSettings()
    }
    @objc private func toggleSounds() { studio.model.playsSounds.toggle(); studio.useSettings() }
    @objc private func recordMeeting() { studio.record(studio.model.upcoming.first { $0.start.addingTimeInterval(-600) <= .now && $0.end > .now }) }
    @objc private func stopMeeting() { studio.model.actions.stop() }
    @objc private func toggleLogin() {
        studio.model.opensAtLogin = SMAppService.mainApp.status != .enabled
        studio.useSettings()
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
