import Foundation
import PillCore
import Testing
@testable import Meetings

@Suite struct DetectorTests {
    private let zoom = AppRef(id: "us.zoom.xos", name: "Zoom"), chrome = AppRef(id: "com.google.Chrome", name: "Google Chrome")

    /// Plays out changes the way CoreAudio reports them, including the later looks the rules ask for.
    private func play(_ changes: [(at: Double, app: AppRef, microphone: Bool, sound: Bool)], until end: Double) -> [String] {
        var calls = Calls(), uses: [AppRef: Calls.Use] = [:], log: [String] = [], next: Double?
        func look(_ now: Double) {
            let (events, again) = calls.update(uses, at: now)
            for event in events {
                switch event {
                case .started(let app): log.append("\(app.name) started \(Int(now))")
                case .ended(let app): log.append("\(app.name) ended \(Int(now))")
                }
            }
            next = again
        }
        for change in changes + [(end, AppRef(id: "", name: ""), false, false)] {
            while let due = next, due < change.at { look(due) }
            uses[change.app] = Calls.Use(microphone: change.microphone, sound: change.sound)
            look(change.at)
        }
        return log
    }

    @Test func `a call starts after a few seconds and ends after it goes quiet`() {
        #expect(play([(0, zoom, true, true), (600, zoom, false, false)], until: 700) == ["Zoom started 5", "Zoom ended 620"])
    }

    @Test func `a blip is ignored`() {
        #expect(play([(0, zoom, true, false), (3, zoom, false, false), (10, zoom, true, false), (12, zoom, false, false)], until: 60) == [])
    }

    @Test func `muting isn't the end while the call can still be heard`() {
        #expect(play([(0, zoom, true, true), (60, zoom, false, true), (2000, zoom, true, true), (3000, zoom, false, false)], until: 3100) == ["Zoom started 5", "Zoom ended 3020"])
    }

    @Test func `changing devices isn't the end`() {
        #expect(play([(0, zoom, true, true), (60, zoom, false, false), (75, zoom, true, true)], until: 200) == ["Zoom started 5"])
    }

    @Test func `a video left playing in a browser doesn't keep a finished call alive forever`() {
        #expect(play([(0, chrome, true, true), (60, chrome, false, true)], until: 1000) == ["Google Chrome started 5", "Google Chrome ended 360"])
    }

    @Test func `two calls are followed separately`() {
        #expect(play([(0, zoom, true, true), (30, chrome, true, true), (40, zoom, false, false)], until: 100) == ["Zoom started 5", "Google Chrome started 35", "Zoom ended 60"])
    }

    @Test(arguments: [
        ("us.zoom.xos", "Zoom"), ("us.zoom.CptHost", "Zoom"), ("com.microsoft.teams2.helper", "Microsoft Teams"), ("com.google.Chrome.helper", "Google Chrome"),
        ("com.apple.WebKit.GPU", "Safari"), ("com.apple.avconferenced", "FaceTime"), ("com.apple.TelephonyUtilities", "Phone"), ("org.mozilla.plugincontainer", "Firefox"), ("com.tinyspeck.slackmacgap.helper", "Slack"),
    ])
    func `call apps and browsers count, whichever process does the listening`(id: String, name: String) {
        #expect(MeetingDetector.callApp(id)?.name == name)
    }

    @Test(arguments: ["com.electron.wispr-flow", "com.FluidApp.app", "com.superduper.superwhisper", "com.apple.VoiceMemos", "com.google.Chromecast", "com.apple.CoreSpeech", ""])
    func `dictation apps and everything else don't`(id: String) {
        #expect(MeetingDetector.callApp(id) == nil)
    }

    @Test func `listening for real starts and stops cleanly`() async throws {
        let task = Task { for await _ in MeetingDetector().events() {} }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await task.value
    }
}
