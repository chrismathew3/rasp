import AppKit
import AVFoundation
import Meetings
import PillCore

/// Getting ready: what has to be switched on, in the order it helps. Nothing is asked for until the person presses a step.
extension Studio {
    static let wisprFlow = "com.electron.wispr-flow"

    func connectSetup() {
        model.isNew = !settings.bool(forKey: "IsSetUp")
        model.actions.takeStep = { [weak self] kind in Task { await self?.take(kind) } }
        model.actions.finishSetup = { [weak self] in
            self?.model.isNew = false
            self?.settings.set(true, forKey: "IsSetUp")
        }
        model.actions.quitRival = {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.wisprFlow) { app.terminate() }
        }
    }

    /// Talking works. Meetings may still need something.
    var canDictate: Bool { !model.steps.isEmpty && model.steps.allSatisfy { $0.isForMeetings || $0.state == .done } }

    /// Switches in System Settings don't announce themselves, so while something is missing this looks once a second.
    func followSetup() async {
        while !Task.isCancelled {
            // Looking costs a little, so only while someone may be switching it on.
            if isForReal, CallSound.access != .allowed, NSApp.isActive { await CallSound.refresh() }
            await lookForGoogle()
            checkSteps()
            mentionRival()
            let isWaiting = model.isNew || model.isAddingGoogle || !canDictate || model.steps.contains { $0.state == .waiting }
            try? await Task.sleep(for: .seconds(isWaiting ? 1 : 15))
        }
    }

    func checkSteps() {
        var steps: [WindowModel.Step] = [
            .init(kind: .microphone, state: Self.state(AVCaptureDevice.authorizationStatus(for: .audio))),
            .init(kind: .keys, state: AXIsProcessTrusted() ? .done : asked.contains(.keys) ? .waiting : .todo),
        ]
        // The step only shows once it's known what's there.
        if let ears = model.transcribers.first(where: { $0.info.id == model.transcriberID }) {
            if let done = model.downloads[ears.info.id] { steps.append(.init(kind: .speech, state: .downloading(done))) }
            else if ears.readiness == .ready { steps.append(.init(kind: .speech, state: .done)) }
            else if ears.downloadSize != nil { steps.append(.init(kind: .speech, state: .todo)) }
        }
        let sound: WindowModel.Step.State = switch CallSound.access { case .allowed: .done; case .refused: .waiting; case .notAsked, .unknown: .todo }
        steps.append(.init(kind: .callSound, state: sound))
        let days: WindowModel.Step.State = switch model.calendar { case .on: .done; case .refused: .waiting; case .off: .todo }
        steps.append(.init(kind: .calendar, state: days))
        // Saying yes to macOS brings the calendars that are on this Mac, and Google's often aren't.
        if model.hasGoogle { steps.append(.init(kind: .google, state: .done)) }
        else if model.lacksGoogle { steps.append(.init(kind: .google, state: model.isAddingGoogle ? .waiting : .todo)) }

        if model.steps != steps { model.steps = steps }
        if sound == .waiting { model.refused.insert(.callSound) } else if sound == .done { model.refused.remove(.callSound) }
        if steps[0].state == .waiting { model.refused.insert(.microphone) } else if steps[0].state == .done { model.refused.remove(.microphone) }
        let rival = NSRunningApplication.runningApplications(withBundleIdentifier: Self.wisprFlow).isEmpty ? nil : "Wispr Flow"
        if model.rival != rival { model.rival = rival }
    }

    /// Wispr Flow answers fn as well, so one press starts both. Said once ever, and never on top of something else. The list
    /// for a new Mac already says it.
    func mentionRival() {
        guard let rival = model.otherApp, !model.isNew, !settings.bool(forKey: "SaidRival"),
              dictation.model.mode == .idle, dictation.model.toast == nil, dictation.model.standing == nil else { return }
        settings.set(true, forKey: "SaidRival")
        dictation.show(rival.notice, for: 12)
    }

    private static func state(_ access: AVAuthorizationStatus) -> WindowModel.Step.State {
        switch access { case .authorized: .done; case .notDetermined: .todo; default: .waiting }
    }

    /// Asks macOS the first time. After a no, macOS won't ask again, so this opens the switch instead.
    private func take(_ kind: WindowModel.Step.Kind) async {
        guard isForReal, let step = model.steps.first(where: { $0.kind == kind }) else { return }
        switch kind {
        case .microphone:
            if step.state == .todo { _ = await AVCaptureDevice.requestAccess(for: .audio) } else { model.actions.openPrivacy(.microphone) }
        case .keys:
            // The first time, macOS adds the app to the list and shows its own message.
            if asked.insert(.keys).inserted { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) } else { Self.openPrivacy("Accessibility") }
        case .speech: model.actions.download(model.transcriberID)
        case .callSound:
            if step.state == .todo {
                // Pressing again while macOS is asking changes nothing.
                guard asked.insert(.callSound).inserted else { return }
                _ = await CallSound.ask()
                asked.remove(.callSound)
            } else { model.actions.openPrivacy(.callSound) }
        case .calendar:
            if step.state == .todo { await connectCalendar() } else { model.actions.openPrivacy(.calendar) }
        case .google: model.actions.addGoogleAccount()
        }
        checkSteps()
    }

    static func openPrivacy(_ page: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(page)")!)
    }
}
