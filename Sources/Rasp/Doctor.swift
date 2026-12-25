import AppKit
import AVFoundation
import Engines
import EventKit
import Meetings
import Parakeet
import PillCore

/// Two questions a script can ask a second copy of the app. That copy has no pill, no window and no menu, never opens the
/// library, asks macOS for nothing, and leaves by itself.
///
///   open -n -W ~/Applications/Rasp.app --args --doctor <file>   what's ready and what isn't, as JSON
///   Rasp.app/Contents/MacOS/Rasp --quit                         closes the copy that's open, unless it's recording
///
/// The first has to be started with `open`. macOS gives a program started from a shell the shell's permissions.
final class Doctor: NSObject, NSApplicationDelegate {
    static let isRecording = "RecordingProcess"
    private let file: URL

    /// Returns nil when it wasn't asked for.
    init?(_ arguments: [String]) {
        guard arguments.dropFirst().first == "--doctor" else { return nil }
        guard arguments.count == 3, arguments[2].hasPrefix("/") else {
            print("Give --doctor the whole path of the file to write, starting with /")
            exit(2)
        }
        file = URL(filePath: arguments[2])
    }

    func applicationDidFinishLaunching(_: Notification) {
        // Whatever an engine is waiting for, this copy doesn't stay around.
        DispatchQueue.global().asyncAfter(deadline: .now() + 25) { exit(3) }
        Task {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try encoder.encode(await Self.look()).write(to: file, options: .atomic)
                exit(0)
            } catch {
                print("Couldn’t write \(file.path)")
                exit(1)
            }
        }
    }

    // MARK: What's ready

    struct Report: Encodable {
        struct Check: Encodable {
            var ready: Bool
            /// The one thing the person can do about it.
            var next: String?
            /// Which engine this is about.
            var engine: String?
        }
        struct Ready: Encodable { var dictation: Bool, meetings: Bool }
        var version: String, bundleID: String, macOS: String
        /// Whether the app itself is open, not this copy.
        var isOpen: Bool
        var ready: Ready
        var checks: [String: Check]
    }

    private static func look() async -> Report {
        let settings = UserDefaults.standard, info = Bundle.main.infoDictionary ?? [:], system = ProcessInfo.processInfo.operatingSystemVersion
        let keys = KeyStore(), engines = Engines(keys: keys)
        let speech = await speech(settings.string(forKey: "Transcriber"))
        let tidying = await writer(settings.string(forKey: "Cleaner"), of: engines.cleaners, orElse: "none", keys)
        let notes = await writer(settings.string(forKey: "NoteWriter"), of: engines.writers, orElse: "apple-intelligence", keys)
        let checks = [
            "microphone": allowed(microphone, "Microphone", under: "Microphone"),
            "accessibility": allowed(AXIsProcessTrusted() ? .yes : .notAsked, "Accessibility", under: "Accessibility"),
            "callSound": allowed(callSound, "Sound from calls", under: "Screen & System Audio Recording"),
            "calendar": allowed(calendar, "Calendar", under: "Calendars", press: "Connect"),
            "speechModel": speech, "tidyingAI": tidying, "notesAI": notes,
        ]
        func isReady(_ names: String...) -> Bool { names.allSatisfy { checks[$0]?.ready == true } }
        return Report(
            version: info["CFBundleShortVersionString"] as? String ?? "", bundleID: Bundle.main.bundleIdentifier ?? "",
            macOS: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)", isOpen: !twins.isEmpty,
            ready: .init(dictation: isReady("microphone", "accessibility", "speechModel"), meetings: isReady("microphone", "callSound", "speechModel", "notesAI")),
            checks: checks)
    }

    private enum Answer { case yes, no, notAsked, blocked }

    private static var microphone: Answer {
        switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: .yes; case .notDetermined: .notAsked; case .restricted: .blocked; default: .no }
    }
    private static var callSound: Answer {
        switch CallSound.access { case .allowed: .yes; case .refused: .no; case .notAsked, .unknown: .notAsked }
    }
    private static var calendar: Answer {
        switch EKEventStore.authorizationStatus(for: .event) { case .fullAccess: .yes; case .notDetermined: .notAsked; case .restricted: .blocked; default: .no }
    }

    private static func allowed(_ answer: Answer, _ name: String, under page: String, press: String = "Allow") -> Report.Check {
        switch answer {
        case .yes: .init(ready: true)
        case .notAsked: .init(ready: false, next: "In \(Brand.name)’s window, press \(press) beside \(name).")
        case .no: .init(ready: false, next: "In System Settings, under Privacy & Security, open \(page) and switch on \(Brand.name).")
        case .blocked: .init(ready: false, next: "Whoever manages this Mac has switched off \(page) for apps. Ask them to allow it.")
        }
    }

    /// The engine that was chosen, or the one the app would use by itself. See `Studio.pickUsual`.
    private static func speech(_ chosen: String?) async -> Report.Check {
        let parakeet = ParakeetSpeech(), apple = AppleSpeech(), hasParakeet = await parakeet.isHere
        if chosen == parakeet.info.id || (chosen == nil && hasParakeet) {
            return .init(ready: hasParakeet, next: hasParakeet ? nil : "In \(Brand.name)’s window, press Download beside Speech model.", engine: parakeet.info.name)
        }
        let (isReady, next) = said(await apple.readiness(), isDownload: true)
        return .init(ready: isReady, next: next, engine: apple.info.name)
    }

    private static func writer(_ chosen: String?, of all: [any Writer], orElse usual: String, _ keys: KeyStore) async -> Report.Check {
        if chosen == nil {
            for writer in all where writer.info.isLocal { if await writer.readiness() == .ready { return .init(ready: true, engine: writer.info.name) } }
        }
        guard let writer = all.first(where: { $0.info.id == chosen ?? usual }) else { return .init(ready: true, engine: "No AI") }
        // Only whether there's a key. Reading one could make macOS ask the person for their password.
        if ["claude", "openai", "gemini"].contains(writer.info.id) {
            let hasKey = keys.hasKey(for: writer.info.id)
            return .init(ready: hasKey, next: hasKey ? nil : "In \(Brand.name)’s Settings, paste your \(writer.info.name) API key.", engine: writer.info.name)
        }
        let (isReady, next) = said(await writer.readiness(), isDownload: false)
        return .init(ready: isReady, next: next, engine: writer.info.name)
    }

    private static func said(_ readiness: Readiness, isDownload: Bool) -> (Bool, String?) {
        switch readiness {
        case .ready: (true, nil)
        case .needs where isDownload: (false, "In \(Brand.name)’s window, press Download beside Speech model.")
        case .needs(let step): (false, step.hasSuffix(".") ? step : step + ".")
        case .unavailable(let reason): (false, "\(reason) Pick another in \(Brand.name)’s Settings.")
        }
    }

    // MARK: The copy that's open

    /// The other copies that are open, leaving out one that's only answering `--doctor`.
    static var twins: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated && $0.activationPolicy != .prohibited }
    }

    /// Asks the open copy to quit, the way the menu does, so the last words typed reach the disk. 0 means nothing is open any
    /// more, 3 that it's listening or recording, and 4 that it didn't quit.
    static func quitIfAsked() {
        guard CommandLine.arguments.dropFirst().first == "--quit" else { return }
        let open = twins.map(\.processIdentifier), recording = UserDefaults.standard.integer(forKey: isRecording)
        if open.contains(where: { Int($0) == recording || MeetingDetector.isListening($0) }) { exit(3) }
        for twin in twins { twin.terminate() }
        for _ in 0 ..< 100 where open.contains(where: { kill($0, 0) == 0 }) { usleep(200_000) }
        exit(open.contains { kill($0, 0) == 0 } ? 4 : 0)
    }
}
