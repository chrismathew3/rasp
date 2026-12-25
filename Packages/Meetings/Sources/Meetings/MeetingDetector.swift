import CoreAudio
import Foundation
import PillCore

/// Notices calls by which app is using the microphone. It only suggests; it never records.
public final class MeetingDetector: Sendable {
    public enum Event: Hashable, Sendable { case started(AppRef), ended(AppRef) }

    public init() {}

    /// Calls starting and ending, including one already going on. Listens until you stop reading.
    public func events() -> AsyncStream<Event> {
        let (stream, send) = AsyncStream<Event>.makeStream()
        let watch = Watch { send.yield($0) }
        watch.start()
        send.onTermination = { _ in watch.stop() }
        return stream
    }

    /// Whether a program has a microphone open right now.
    public static func isListening(_ program: pid_t) -> Bool {
        AudioHardware.processes().contains { AudioHardware.pid(of: $0) == program && AudioHardware.isOn($0, kAudioProcessPropertyIsRunningInput) }
    }

    /// The call app or browser a process belongs to. Nil for everything else, such as dictation apps and this one.
    static func callApp(_ bundleID: String) -> AppRef? {
        let id = bundleID.lowercased()
        guard let known = (apps + browsers).first(where: { id == $0.0.lowercased() || id.hasPrefix($0.0.lowercased() + ".") }) else { return nil }
        return names[known.0] ?? AppRef(id: known.0, name: known.1)
    }

    /// An iPhone call answered on this Mac.
    public static let phone = AppRef(id: "com.apple.mobilephone", name: "Phone")

    static func isBrowser(_ app: AppRef) -> Bool { browsers.contains { $0.0 == app.id } }

    private static let apps = [
        ("us.zoom", "Zoom"), ("com.microsoft.teams2", "Microsoft Teams"), ("com.microsoft.teams", "Microsoft Teams"),
        ("com.apple.FaceTime", "FaceTime"), ("com.apple.avconferenced", "FaceTime"),
        ("com.apple.TelephonyUtilities", "Phone"), ("com.apple.mobilephone", "Phone"),
        ("com.tinyspeck.slackmacgap", "Slack"), ("com.hnc.Discord", "Discord"), ("Cisco-Systems.Spark", "Webex"), ("com.webex.meetingmanager", "Webex"),
        ("net.whatsapp.WhatsApp", "WhatsApp"), ("ru.keepcoder.Telegram", "Telegram"), ("org.whispersystems.signal-desktop", "Signal"),
        ("com.logmein.GoToMeeting", "GoToMeeting"), ("com.ringcentral.glip", "RingCentral"), ("app.tuple.app", "Tuple"), ("com.gather.Gather", "Gather"),
    ]
    private static let browsers = [
        ("com.google.Chrome", "Google Chrome"), ("com.apple.Safari", "Safari"), ("com.apple.WebKit.GPU", "Safari"), ("org.mozilla", "Firefox"),
        ("com.microsoft.edgemac", "Microsoft Edge"), ("company.thebrowser.Browser", "Arc"), ("company.thebrowser.dia", "Dia"),
        ("com.brave.Browser", "Brave"), ("com.vivaldi.Vivaldi", "Vivaldi"), ("com.operasoftware.Opera", "Opera"), ("org.chromium.Chromium", "Chromium"),
    ]
    /// Processes that do the listening for an app with a different name.
    private static let names = [
        "us.zoom": AppRef(id: "us.zoom.xos", name: "Zoom"), "com.apple.avconferenced": AppRef(id: "com.apple.FaceTime", name: "FaceTime"),
        "com.apple.TelephonyUtilities": phone, "com.apple.WebKit.GPU": AppRef(id: "com.apple.Safari", name: "Safari"), "org.mozilla": AppRef(id: "org.mozilla.firefox", name: "Firefox"),
    ]
}

/// Decides what counts as a call, from which apps have the microphone and which are playing sound.
struct Calls {
    struct Use: Hashable { var microphone = false, sound = false }

    /// Shorter than this is a blip, such as a permission check or a voice search.
    static let settle = 5.0
    /// Changing devices or rejoining can leave a call silent for a while.
    static let grace = 20.0
    /// Muting in a browser can let go of the microphone. Sound alone keeps the call alive this long, in case it's only a video.
    static let mutedInBrowser = 300.0

    private struct Call { var since: Double; var isOn = false; var microphoneOff: Double?; var silent: Double? }
    private var calls: [AppRef: Call] = [:]

    /// Returns what changed, and when to look again if nothing else happens first.
    mutating func update(_ uses: [AppRef: Use], at now: Double) -> (events: [MeetingDetector.Event], next: Double?) {
        var events: [MeetingDetector.Event] = [], next: [Double] = []
        for app in Set(calls.keys).union(uses.keys) {
            let use = uses[app] ?? Use()
            guard var call = calls[app] ?? (use.microphone ? Call(since: now) : nil) else { continue }
            defer { calls[app] = call.since < 0 ? nil : call }
            func forget() { call.since = -1 }

            if !call.isOn {
                if !use.microphone { forget() }
                else if now - call.since >= Self.settle { call.isOn = true; events.append(.started(app)) }
                else { next.append(call.since + Self.settle) }
                continue
            }
            call.microphoneOff = use.microphone ? nil : call.microphoneOff ?? now
            call.silent = use.microphone || use.sound ? nil : call.silent ?? now
            var ends: [Double] = []
            if let silent = call.silent { ends.append(silent + Self.grace) }
            if let off = call.microphoneOff, MeetingDetector.isBrowser(app) { ends.append(off + Self.mutedInBrowser) }
            guard let end = ends.min() else { continue }
            if now >= end { events.append(.ended(app)); forget() } else { next.append(end) }
        }
        return (events, next.min())
    }
}

/// Listens to CoreAudio for the apps that matter. Everything here happens on `queue`.
private final class Watch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "meetings.detector", qos: .utility)
    private let report: @Sendable (MeetingDetector.Event) -> Void
    private var list: PropertyListener?
    private var processes: [AudioObjectID: (app: AppRef, listeners: [PropertyListener])] = [:]
    private var calls = Calls()
    private var timer: DispatchWorkItem?

    init(report: @escaping @Sendable (MeetingDetector.Event) -> Void) { self.report = report }

    func start() {
        queue.async { [self] in
            list = PropertyListener(AudioHardware.system, kAudioHardwarePropertyProcessObjectList, on: queue) { [weak self] in self?.look() }
            look()
        }
    }

    func stop() {
        queue.async { [self] in list = nil; processes = [:]; timer?.cancel(); timer = nil }
    }

    private func look() {
        guard list != nil else { return }
        let alive = Set(AudioHardware.processes())
        processes = processes.filter { alive.contains($0.key) }
        for process in alive where processes[process] == nil {
            guard let app = AudioHardware.text(process, kAudioProcessPropertyBundleID).flatMap(MeetingDetector.callApp) else { continue }
            processes[process] = (app, [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput].map {
                PropertyListener(process, $0, on: queue) { [weak self] in self?.look() }
            })
        }
        var uses: [AppRef: Calls.Use] = [:]
        for (process, known) in processes {
            if AudioHardware.isOn(process, kAudioProcessPropertyIsRunningInput) { uses[known.app, default: .init()].microphone = true }
            if AudioHardware.isOn(process, kAudioProcessPropertyIsRunningOutput) { uses[known.app, default: .init()].sound = true }
        }
        let now = MacEars.seconds(AudioGetCurrentHostTime()), (events, next) = calls.update(uses, at: now)
        events.forEach(report)
        timer?.cancel()
        guard let next else { return }
        let again = DispatchWorkItem { [weak self] in self?.look() }
        timer = again
        queue.asyncAfter(deadline: .now() + max(0.1, next - now), execute: again)
    }
}
