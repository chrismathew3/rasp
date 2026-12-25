import AppKit
import Engines
import Parakeet
import PillCore
import Press
import SwiftUI
import Synchronization

/// Silent checks for development. No microphone, no sound.
///   --render <folder>        every state of the pill as PNGs
///   --window <folder> [name] every screen of the main window as PNGs, never on screen, or only those whose name contains [name]
///   --words <file.wav>       speech to finished text, with the engines a new Mac starts with
///   --paste <file.wav>       the same, then a real ⌘V into a throwaway window, checking the clipboard survives
///   --keys                   real fn, space, esc and ⌃⌘V events, checking what they do and that no app sees them
///   --clipboard              pasting into slow, frozen and switched apps, on a private clipboard
///   --studio <folder>        everything behind the window, in a library of its own
///   --life <line> <cookie>   sending meetings to a database on this Mac that can be thrown away. docs/HUB.md says what it has to answer
///   --life-copy <line> <cookie> <library.sqlite>   the same with a copy of a real library, saying only how many
///   --mic                    half a second of microphone, reporting only its length and loudness
/// Doctor.swift has two more, for scripts and people setting it up: --doctor <file> and --quit
final class Check: NSObject, NSApplicationDelegate {
    private let mode: String, value: String
    private var window: NSWindow?

    init?(_ arguments: [String]) {
        guard arguments.count > 1, ["--render", "--window", "--words", "--paste", "--mic", "--icon", "--keys", "--studio", "--clipboard", "--life", "--life-copy"].contains(arguments[1]) else { return nil }
        mode = arguments[1]
        value = arguments.count > 2 ? arguments[2] : ""
    }

    func applicationDidFinishLaunching(_: Notification) {
        Task {
            var passed = true
            do {
                switch mode {
                case "--render": try render(to: URL(filePath: value))
                case "--window": try await Shots.draw(to: URL(filePath: value), only: CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : nil)
                case "--icon": try Icon.writeSet(to: URL(filePath: value))
                case "--words": print(try await Self.words(in: URL(filePath: value)))
                case "--paste": passed = try await paste()
                case "--keys": passed = try await keys()
                case "--clipboard": passed = await clipboard()
                case "--studio": passed = try await studio(in: URL(filePath: value))
                case "--life": passed = try await life(line: value, cookie: CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "")
                case "--life-copy" where CommandLine.arguments.count > 4:
                    passed = try await lifeCopy(line: value, cookie: CommandLine.arguments[3], copy: URL(filePath: CommandLine.arguments[4]))
                case "--life-copy": print("FAIL it needs the line, the cookie and the copy"); passed = false
                default: passed = await microphone()
                }
            } catch { print("failed:", error); passed = false }
            exit(passed ? 0 : 1)
        }
    }

    private func render(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let meter = Meter()
        for step in 0 ..< 64 { meter.push(Float(0.35 + 0.45 * abs(sin(Double(step) * 0.55)))) }
        func shot(_ name: String, _ set: (PillModel) -> Void) throws {
            let model = PillModel()
            set(model)
            let scene = PillView(model: model, meter: meter)
                .background(LinearGradient(colors: [Color(white: 0.93), Color(white: 0.8)], startPoint: .top, endPoint: .bottom))
            try write(scene, to: folder.appending(path: name + ".png"), scale: 2)
        }
        try shot("1-idle") { _ in }
        try shot("2-hover") { $0.hovering = true }
        try shot("3-holding") { $0.mode = .holding }
        try shot("4-handsfree") { $0.mode = .handsFree }
        try shot("5-working") { $0.mode = .working }
        try shot("9-meeting") { $0.meeting = .recording; $0.meetingLevel = { 0.7 } }
        try shot("9-meeting-quiet") { $0.meeting = .recording; $0.meetingLevel = { 0 } }
        try shot("9-meeting-paused") { $0.meeting = .paused }
        try shot("9-meeting-hover") { $0.meeting = .recording; $0.hovering = true }
        try shot("9-trouble") { $0.meeting = .trouble }
        try shot("9-trouble-card") { $0.meeting = .trouble; $0.standing = Toast(title: "We can’t hear the other side", detail: "Switch on \(Brand.name) under Screen & System Audio Recording.", action: .init(label: "Open System Settings") {}) }
        try shot("9-trouble-hushed") { $0.meeting = .trouble; $0.standing = Toast(title: "Closed"); $0.isHushed = true }
        try shot("9-trouble-pointed") { $0.meeting = .trouble; $0.standing = Toast(title: "We can’t hear the other side", detail: "Trying again. Check that the call is playing on this Mac.", action: .init(label: "Open the meeting") {}); $0.isHushed = true; $0.hovering = true }
        try shot("9-lose") { $0.meeting = .paused; $0.toast = Toast(title: "The last 40 seconds won’t fit on this Mac", detail: "Free up some space and the meeting finishes by itself.", action: .init(label: "Finish without them", isQuiet: true) {}) }
        try shot("9-trouble-full") { $0.meeting = .trouble; $0.standing = Toast(title: "The recording can’t be saved", detail: "Free some space on this Mac. Until then it’s held in memory.", action: .init(label: "Open the meeting") {}) }
        try shot("9-trouble-dictating") { $0.meeting = .trouble; $0.mode = .handsFree; $0.standing = Toast(title: "Hidden while you talk") }
        try shot("9-joined") { $0.meeting = .recording; $0.meetingLevel = { 0.5 }; $0.toast = Toast(title: "Recording Workshop lease", action: .init(label: "Open the meeting") {}) }
        try shot("9-saved") { $0.toast = Toast(title: "Meeting saved", detail: "The transcript is being tidied up.", action: .init(label: "Keep recording") {}) }
        try shot("6-cancelled") { $0.toast = Toast(title: "Dictation cancelled", action: .init(label: "Undo") {}) }
        try shot("7-notextbox") { $0.toast = Toast(title: "Click a text box, then press ⌃⌘V", detail: "So I think we should move the meeting to Friday at 3. Can you let everyone know? I will bring the samples and the new labels.", action: .init(label: "Copy") {}) }
        try shot("8-setup") { $0.toast = Toast(title: "\(Brand.name) can’t hear the fn key", detail: "Switch it on under Accessibility.", action: .init(label: "Open System Settings") {}) }
        try shot("8-rival") { $0.toast = Rival(name: "Wispr Flow").notice }
    }

    private func write(_ view: some View, to file: URL, scale: CGFloat) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try png.write(to: file)
    }

    private func paste() async throws -> Bool {
        let text = try await Self.words(in: URL(filePath: value))
        let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 420, height: 120))
        editor.string = "Before."
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "\(Brand.name) check"
        window.contentView = editor
        window.center()
        self.window = window
        let edit = NSMenuItem()
        edit.submenu = NSMenu(title: "Edit")
        edit.submenu?.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu?.addItem(edit)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        try await Task.sleep(for: .milliseconds(500))
        guard NSApp.isActive, window.isKeyWindow else { print("skipped: the check window didn’t get focus"); return false }

        let board = NSPasteboard.general
        let before = board.pasteboardItems?.map { item in item.types.map { ($0.rawValue, item.data(forType: $0)) }.map { "\($0.0):\($0.1?.count ?? -1)" } }
        let outcome = await Paster.shared.deliver(text)
        try await Task.sleep(for: .milliseconds(100))
        let after = board.pasteboardItems?.map { item in item.types.map { ($0.rawValue, item.data(forType: $0)) }.map { "\($0.0):\($0.1?.count ?? -1)" } }
        let landed = editor.string == "Before. " + text
        print("outcome:", outcome, "| landed once, with a space:", landed, "| clipboard restored:", before == after)
        return landed && before == after
    }

    /// How pasting behaves with slow apps, quick repeats and a change of mind, on a private clipboard with a pretend app.
    private func clipboard() async -> Bool {
        let board = NSPasteboard(name: .init("check-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        final class Pretend { var got: [String] = [], delay = 50, front = AppRef(id: "a", name: "A") }
        let app = Pretend()
        var world = Paster.World()
        world.board = board
        world.isAllowed = { true }
        world.field = { FocusedField(role: "AXTextArea", canType: true) }
        world.appInFront = { app.front }
        world.press = { let wait = app.delay; Task { try? await Task.sleep(for: .milliseconds(wait)); app.got.append(board.string(forType: .string) ?? "nothing") } }
        let paster = Paster(world)
        func reset() { board.clearContents(); board.setString("theirs", forType: .string); app.got = [] }
        var passed = true
        func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name, ok ? "" : "| app got \(app.got), clipboard has \(board.string(forType: .string) ?? "nothing")"); passed = passed && ok }
        func has(_ text: String) -> Bool { board.string(forType: .string) == text }

        reset()
        check("pastes, then gives the clipboard back", await paster.deliver("one") == .pasted && app.got == ["one"] && has("theirs"))
        reset()
        async let first = paster.deliver("one"), second = paster.deliver("two")
        let both = await [first, second]
        check("two at once go one after the other", both == [.pasted, .pasted] && app.got.sorted() == ["one", "two"] && has("theirs"))
        reset(); app.delay = 80
        let job = Task { await paster.deliver("one") }
        try? await Task.sleep(for: .milliseconds(30))
        job.cancel()
        check("a cancel after ⌘V can’t swap the words", await job.value == .pasted && app.got == ["one"] && has("theirs"))
        reset(); app.delay = 2600
        let late = await paster.deliver("one")
        try? await Task.sleep(for: .milliseconds(1100))
        check("a frozen app still gets the right words", late == .notTaken && app.got == ["one"] && has("theirs"))
        reset(); app.delay = 100_000
        _ = await paster.deliver("one")
        app.delay = 50
        check("the next paste still gives back what was there first", await paster.deliver("two") == .pasted && app.got == ["two"] && has("theirs"))
        reset(); app.delay = 100_000
        _ = await paster.deliver("one")
        board.clearContents(); board.setString("newer", forType: .string)
        paster.giveBack()
        check("something copied since is left alone", has("newer"))
        reset(); app.delay = 50; app.front = AppRef(id: "b", name: "B")
        check("another app in front gets nothing", await paster.deliver("one", into: AppRef(id: "a", name: "A")) == .switchedApps && app.got.isEmpty && has("theirs"))
        return passed
    }

    private func keys() async throws -> Bool {
        let heard = Mutex<[String]>([])
        let leaks = Leaks()
        // These are real key presses. If someone is typing, theirs spoil the check and ours could land in what they write.
        func sinceLastKey() -> TimeInterval {
            [CGEventType.keyDown, .keyUp, .flagsChanged].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
        }
        func quiet() async throws -> Bool {
            for _ in 0 ..< 240 {
                if sinceLastKey() > 5 { return true }
                try await Task.sleep(for: .milliseconds(500))
            }
            print("skipped: someone is typing on this Mac")
            return false
        }
        guard try await quiet() else { return false }
        guard leaks.start() else { print("skipped: no Accessibility permission here"); return false }
        // F19 does nothing, and nobody is catching it yet, so the detector has to see it. Otherwise a zero below proves nothing.
        post(80, true, [], .keyDown)
        post(80, false, [], .keyUp)
        try await Task.sleep(for: .milliseconds(200))
        guard leaks.count == 2 else { print("FAIL | the leak detector missed a key it should have seen:", leaks.count, "of 2"); return false }
        let tap = KeyTap(onEffect: { effect in heard.withLock { $0.append("\(effect)") } },
                         onShortcut: { shortcut in heard.withLock { $0.append("\(shortcut)") } })
        guard tap.start() else { print("skipped: couldn’t listen for keys"); return false }

        func fn(_ down: Bool) { post(63, down, down ? .maskSecondaryFn : [], .flagsChanged) }
        func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) { post(code, true, flags, .keyDown); post(code, false, flags, .keyUp) }
        func wait(_ milliseconds: Int) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }
        func tapFn() async throws { fn(true); try await wait(70); fn(false) }

        let cases: [(String, [String], () async throws -> Void)] = [
            ("hold and let go", ["begin", "reveal", "finish"], { fn(true); try await wait(600); fn(false) }),
            ("double-tap, then one press", ["begin", "lock", "finish"], {
                try await tapFn(); try await wait(110); try await tapFn(); try await wait(700); try await tapFn()
            }),
            ("fn and space, then one press", ["begin", "lock", "finish"], {
                fn(true); try await wait(80); key(49); try await wait(60); fn(false); try await wait(700); try await tapFn()
            }),
            ("esc while holding", ["begin", "reveal", "cancel"], { fn(true); try await wait(450); key(53); try await wait(60); fn(false) }),
            ("one stray tap", ["begin", "discard"], { try await tapFn() }),
            ("control-command-V", ["pasteLast"], { key(9, [.maskControl, .maskCommand]) }),
            ("the emoji key macOS adds", [], { key(179) }),
        ]
        var passed = true
        for (name, expected, act) in cases {
            var tries = 0
            repeat {
                guard try await quiet() else { return false }
                heard.withLock { $0 = [] }
                leaks.clear()
                try await act()
                try await wait(750)
                tries += 1
                // Someone started typing halfway through.
            } while sinceLastKey() < 2 && tries < 4
            // Showing the pill is timing, not behaviour, so it only counts where the case is about holding.
            let got = heard.withLock { $0 }.filter { expected.contains("reveal") || $0 != "reveal" }
            let ok = got == expected && leaks.count == 0
            passed = passed && ok
            print(ok ? "pass" : "FAIL", "|", name, "|", got.joined(separator: " → "), "| seen by other apps:", leaks.count)
        }
        return passed
    }

    private func post(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags, _ type: CGEventType) {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
        event.type = type
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: Leaks.mark)
        event.post(tap: .cgSessionEventTap)
    }

    /// Sits at the far end of the line, where apps receive keys, and counts any of our test events that get that far.
    private nonisolated final class Leaks: Sendable {
        static let mark: Int64 = 0x4C_45_41_4B
        private let seen = Atomic<Int>(0)
        var count: Int { seen.load(ordering: .relaxed) }
        func clear() { seen.store(0, ordering: .relaxed) }

        @MainActor func start() -> Bool {
            let mask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
            guard let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, _, event, context in
                if let context, event.getIntegerValueField(.eventSourceUserData) == Leaks.mark {
                    Unmanaged<Leaks>.fromOpaque(context).takeUnretainedValue().seen.add(1, ordering: .relaxed)
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return true
        }
    }

    private func microphone() async -> Bool {
        let recorder = Recorder()
        let asked = ContinuousClock.now
        let failure = await withCheckedContinuation { done in recorder.start { done.resume(returning: $0) } }
        let ready = asked.duration(to: .now)
        if let failure { print("mic failed:", failure); return false }
        try? await Task.sleep(for: .milliseconds(500))
        let take = await withCheckedContinuation { done in recorder.stop { done.resume(returning: $0) } }
        guard let take else { return false }
        print("mic open in", ready, "| captured", String(format: "%.2f s", take.seconds), "| peak", take.peak)
        take.delete()
        return take.seconds > 0.4
    }

    /// Everything behind the window, in a folder of its own: open, save, search, bring Wispr's history over, quit and reopen.
    /// Prints counts and times only, and changes none of this Mac's settings.
    /// Words said during a call: they show up in order, and nothing moves when they settle.
    private func liveWords(_ check: (String, Bool, String) -> Void) {
        let meeting = UUID(), them = Line.Voice.other(number: nil, name: nil)
        func line(_ voice: Line.Voice, _ start: Double, _ text: String, id: UUID = UUID()) -> Line { Line(id: id, meetingID: meeting, voice: voice, start: start, end: start + 1, text: text) }
        let said = line(them, 1, "Good morning."), coming = line(them, 3, "I wanted to walk"), mine = line(.me, 5, "Sounds"), clock = 1_000.0

        let before = Turn.turns([said], coming: [coming, mine]), after = Turn.turns([said, coming, mine])
        let isSamePlace = before.map(\.id) == after.map(\.id), isSameWords = before.map(\.lines) == after.map(\.lines)
        check("words still coming are already in their place", isSamePlace && isSameWords, "")
        check("each side keeps its own", before.map(\.coming) == [coming.id, mine.id], "")
        // Someone who began earlier may take longer to settle.
        check("they go where they were said, not when they settled", Turn.turns([said, mine], coming: [coming]).map(\.id) == [said.id, mine.id], "")

        let pace = Pace()
        var words = pace.words(of: before[0], at: clock)
        check("what was already said is simply there", words.prefix(2).allSatisfy { $0.arrival.opacity(at: clock) == 1 }, "")
        let times = words.dropFirst(2).map(\.arrival.at)
        check("new words come in one after another", zip(times, times.dropFirst()).allSatisfy { $0 < $1 }, "")
        check("asking twice changes nothing", pace.words(of: before[0], at: clock + 0.1) == words, "")
        check("and wait at less than full strength", abs((words.last?.arrival.opacity(at: clock + 2) ?? 0) - Shade.coming) < 0.001, "")

        var longer = coming
        longer.text = "I wanted to walk through the whole launch plan with you today, before anybody else sees it"
        let known = words.map(\.arrival.at)
        words = pace.words(of: Turn.turns([said], coming: [longer])[0], at: clock + 1)
        check("words already there don't come in again", words.prefix(known.count).map(\.arrival.at) == known, "")
        check("a big lump doesn't fall behind", (words.last?.arrival.at ?? .infinity) <= clock + 1 + Pace.longest, "")
        words = pace.words(of: Turn.turns([said, longer])[0], at: clock + 3)
        check("settling only brings them up to strength", words.last?.arrival.settled == clock + 3 && words.allSatisfy { $0.arrival.opacity(at: clock + 4) == 1 }, "")
        check("then everything is still", pace.end <= clock + 3 + Pace.settle + 0.001, "")
        words = pace.words(of: Turn.turns([line(them, 3, "I wanted", id: coming.id)])[0], at: clock + 5)
        check("words it takes back go", words.count == 2, "")
        check("with less motion, words are simply there", Pace().words(of: before[0], at: clock, inTurn: false).last?.arrival.opacity(at: clock) == Shade.coming, "")
    }

    private func studio(in folder: URL) async throws -> Bool {
        let file = folder.appending(path: "check-\(UUID().uuidString)").appending(path: "library.sqlite")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let name = "check-\(UUID().uuidString)", settings = UserDefaults(suiteName: name)!
        defer { settings.removePersistentDomain(forName: name) }
        func make() -> Studio { Studio(dictation: Dictation(), settings: settings, file: file, isForReal: false) }
        func wait(_ what: () -> Bool) async throws { for _ in 0 ..< 400 where !what() { try await Task.sleep(for: .milliseconds(20)) } }
        var passed = true
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { print(ok ? "ok  " : "FAIL", name, detail); passed = passed && ok }

        liveWords(check)

        let first = make()
        await first.open()
        check("opens empty", first.model.dictations.isEmpty && first.model.meetings.isEmpty && first.model.libraryProblem == nil)
        first.dictation.finished(.init(heard: "um the zebra crossing", text: "The zebra crossing.", seconds: 2))
        first.model.actions.save(Term(said: "kira", written: "Kyra"))
        check("a taught word reaches dictation", first.dictation.terms.count == 1)

        let hasWispr = FileManager.default.fileExists(atPath: URL.applicationSupportDirectory.appending(path: "Wispr Flow/flow.sqlite").path)
        let clock = ContinuousClock(), began = clock.now
        first.importWispr()
        try await wait { if case .running = first.model.imports { false } else { true } }
        if case .finished(let found) = first.model.imports {
            check("Wispr import", true, "\(found) in \(clock.now - began)")
            check("it's all listed", first.model.dictations.count == found.dictations + 1 && first.model.meetings.count == found.meetings)
        } else { check("without Wispr Flow, importing says so", !hasWispr && first.model.imports == .failed("Wispr Flow isn't on this Mac."), "\(first.model.imports)") }
        let listed = (first.model.dictations.count, first.model.meetings.count)
        first.importWispr()
        try await wait { if case .running = first.model.imports { false } else { true } }
        check("a second import adds nothing", (hasWispr ? first.model.imports == .finished(.init(dictations: 0, meetings: 0, words: 0)) : first.model.imports == .failed("Wispr Flow isn't on this Mac."))
            && listed == (first.model.dictations.count, first.model.meetings.count))

        first.model.actions.search("zeb")
        try await wait { !first.model.hits.isEmpty }
        check("search finds it as you type", first.model.hits.contains { if case .dictation = $0.place { true } else { false } })

        if let meeting = first.model.meetings.first {
            first.model.actions.openMeeting(meeting.id)
            try await wait { !first.model.isReadingLines && first.model.place == .meeting(meeting.id) }
            first.model.actions.jot(meeting.id, "Typed just before quitting")
            await first.finish()
            let second = make()
            await second.open()
            check("the last thing typed survives a quit", second.model.meetings.first { $0.id == meeting.id }?.jotted == "Typed just before quitting")
            check("the dictation and the word do too", second.model.dictations.contains { $0.text == "The zebra crossing." } && second.model.terms.contains { $0.written == "Kyra" })
            second.model.actions.delete(.meeting(meeting.id))
            try await Task.sleep(for: .milliseconds(200))
            let third = make()
            await third.open()
            check("deleting sticks", !third.model.meetings.contains { $0.id == meeting.id })
        }
        passed = try await fixes(in: folder) && passed
        check("every list of engines is filled", !first.model.transcribers.isEmpty && !first.model.cleaners.isEmpty && !first.model.writers.isEmpty,
              (first.model.transcribers + first.model.cleaners + first.model.writers).map { "\($0.id): \($0.readiness == .ready ? "ready" : "not ready")" }.joined(separator: ", "))
        return passed
    }

    /// Putting a word right where it was seen, everywhere else, and back again. All of it with made-up words.
    private func fixes(in folder: URL) async throws -> Bool {
        let file = folder.appending(path: "check-\(UUID().uuidString)").appending(path: "library.sqlite")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let name = "check-\(UUID().uuidString)", settings = UserDefaults(suiteName: name)!
        defer { settings.removePersistentDomain(forName: name) }
        func make() -> Studio { Studio(dictation: Dictation(), settings: settings, file: file, isForReal: false) }
        func wait(_ what: () -> Bool) async throws { for _ in 0 ..< 200 where !what() { try await Task.sleep(for: .milliseconds(20)) } }
        var passed = true
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { print(ok ? "ok  " : "FAIL", name, detail); passed = passed && ok }

        let studio = make(), model = studio.model
        await studio.open()
        guard let library = studio.library else { check("the library opens", false); return false }
        let one = UUID(), two = UUID()
        for (id, day) in [(one, 0.0), (two, 1.0)] {
            let line = Line(meetingID: id, voice: .me, start: 0, end: 2, text: "Ask kira about the oak, and Kiras too.")
            try await library.save(Meeting(id: id, title: "Oak", start: .now.addingTimeInterval(-day * 86_400), end: .now, jotted: "kira, call back",
                                           notes: "## Kira\nkira, call back\n- You’ll ask kira about the oak. [[line:\(line.id.uuidString)]]\n"))
            try await library.append(line)
        }
        for step in 0 ..< 450 { try await library.save(PillCore.Dictation(date: .now.addingTimeInterval(-Double(step) * 60), heard: "x", text: step == 430 ? "Tell kira the quince is ripe." : "Number \(step).")) }
        await studio.open()
        model.actions.openMeeting(one)
        try await wait { !model.isReadingLines && model.place == .meeting(one) }

        model.actions.fixWord("kira", "Kyra", .meeting(one))
        try await wait { model.fixed?.elsewhere != nil }
        let fixedNotes = model.meetings.first { $0.id == one }?.notes ?? ""
        check("a fix corrects that transcript", model.lines.map(\.text) == ["Ask Kyra about the oak, and Kiras too."])
        check("and the AI's notes, but not what was typed", fixedNotes.hasPrefix("## Kyra\nkira, call back\n- You’ll ask Kyra"))
        check("it's learned for next time", studio.dictation.terms.contains { $0.said == "kira" && $0.written == "Kyra" })
        check("it counts the other places", model.fixed?.elsewhere == 2, "\(model.fixed?.elsewhere ?? -1)")
        model.actions.fixEverywhere()
        try await wait { model.fixed?.isEverywhere == true }
        let other = try await library.lines(of: two).first?.text
        check("then fixes them too", other == "Ask Kyra about the oak, and Kiras too.")
        let hits = try await library.search("quince", limit: 5)
        let ripe = hits.lazy.compactMap { if case .dictation(let id) = $0.place { id } else { nil } }.first
        check("even a dictation that isn't on screen", try await library.dictation(ripe ?? UUID())?.text == "Tell Kyra the quince is ripe.")
        model.actions.undoFix()
        try await Task.sleep(for: .milliseconds(900))
        let back = try await library.lines(of: two).first?.text, notes = try await library.meeting(one)?.notes ?? ""
        check("undo puts every one back", back == "Ask kira about the oak, and Kiras too." && notes.contains("You’ll ask kira about") && model.lines.first?.text.contains("kira") == true)

        check("and forgets the spelling", studio.dictation.terms.isEmpty && model.terms.isEmpty, "\(model.terms.count)")
        model.actions.save(Term(said: "kira", written: "Kyrah"))
        model.actions.fixWord("kira", "Kyra", .meeting(one))
        try await wait { model.fixed?.elsewhere != nil }
        model.actions.undoFix()
        try await Task.sleep(for: .milliseconds(600))
        check("but keeps what it knew before", model.terms.map(\.written) == ["Kyrah"])

        // Notes being written, a typed heading, a word that's also in the source marks, notes from Wispr Flow, and a lot of places.
        let busy = UUID(), wispr = UUID(), line = Line(meetingID: busy, voice: .me, start: 0, end: 2, text: "Ask cloud about the line.")
        let mark = "[[line:\(line.id.uuidString)]]", old = "## cloud visit\n- You’ll ask cloud about the line. \(mark)\n"
        try await library.save(Meeting(id: busy, title: "Busy", start: .now, end: .now, jotted: "## cloud visit", notes: old))
        try await library.append(line)
        try await library.save(Meeting(id: wispr, title: "Before", start: .now, end: .now, notes: "## Plan\n- cloud sends the oak\n", origin: .wispr))
        try await library.save((0 ..< 1200).map { PillCore.Dictation(date: .now.addingTimeInterval(-Double($0) * 60), heard: "x", text: "Ask cloud about \($0).") })
        let talk = UUID(), heard = Line(meetingID: talk, voice: .other(number: 2, name: nil), start: 0, end: 2, text: "Monday works.")
        try await library.save(Meeting(id: talk, title: "Talk", start: .now, end: .now, jotted: "Voice 2 was late", notes: "Voice 2 was late\n- Voice 2: “Monday works.” [[line:\(heard.id.uuidString)]]\n"))
        try await library.append(heard)
        await studio.open()
        model.actions.openMeeting(talk)
        try await wait { !model.isReadingLines && model.lines.map(\.id) == [heard.id] }
        model.actions.nameVoice(talk, 2, "Ana Ruiz")
        check("naming a voice names it in the notes, but not in what was typed", model.meetings.first { $0.id == talk }?.notes == "Voice 2 was late\n- Ana: “Monday works.” [[line:\(heard.id.uuidString)]]\n")
        let quote = "“Monday works.” [[line:\(heard.id.uuidString)]]"
        model.actions.nameVoice(talk, 2, "Ben Cole")
        check("naming it again leaves nobody else's name behind", model.meetings.first { $0.id == talk }?.notes == "Voice 2 was late\n- Ben: \(quote)\n")
        studio.draft = (talk, "- Ben: \(quote)")
        model.actions.nameVoice(talk, 2, "Cleo Marsh")
        check("so does naming it while notes are being written", studio.draft?.before == "- Cleo: \(quote)")
        studio.draft = nil
        studio.change(talk) { $0.notes = "- Cleo: \(quote)\n- Cleo Marsh likes cloud. [[line:\(heard.id.uuidString)]]\n- Cleo from the yard called. [[line:\(line.id.uuidString)]]\n" }
        model.actions.fixWord("cloud", "Claude", .meeting(talk))
        try await wait { model.fixed?.elsewhere != nil }
        model.actions.nameVoice(talk, 2, "")
        model.actions.undoFix()
        try await Task.sleep(for: .milliseconds(900))
        let undone = "- Voice 2: \(quote)\n- Voice 2 likes cloud. [[line:\(heard.id.uuidString)]]\n- Cleo from the yard called. [[line:\(line.id.uuidString)]]\n"
        check("undoing a fix still works after naming a voice", try await library.meeting(talk)?.notes == undone)
        // Two voices the wrong way round, put right one after the other.
        let pair = UUID(), hers = Line(meetingID: pair, voice: .other(number: 2, name: "Ana Ruiz"), start: 0, end: 2, text: "Monday works."), his = Line(meetingID: pair, voice: .other(number: 3, name: "Ben Cole"), start: 2, end: 4, text: "Will cloud pay?")
        let first = "[[line:\(hers.id.uuidString)]]", second = "[[line:\(his.id.uuidString)]]"
        func pairNotes(_ a: String, _ aFull: String, _ b: String, _ bFull: String) -> String {
            "- \(a): “Monday works.” \(first)\n- \(b): “Will cloud pay?” \(second)\n- \(aFull) agreed with \(b) on Monday. \(first) \(second)\n- Ana the plumber came.\n"
        }
        try await library.save(Meeting(id: pair, title: "Pair", start: .now, end: .now, notes: pairNotes("Ana", "Ana Ruiz", "Ben", "Ben Cole")))
        for line in [hers, his] { try await library.append(line) }
        await studio.open()
        model.actions.openMeeting(pair)
        try await wait { !model.isReadingLines && model.lines.count == 2 }
        func shown() -> String? { model.meetings.first { $0.id == pair }?.notes }
        model.actions.nameVoice(pair, 2, "Ben Cole")
        model.actions.nameVoice(pair, 3, "Ana Ruiz")
        check("two names can be swapped", shown() == pairNotes("Ben", "Ben Cole", "Ana", "Ana Ruiz"))
        studio.change(pair) { $0.notes = "- Ana will pay Ben back. \(second)\n" }
        model.actions.nameVoice(pair, 2, "Ana Ruiz")
        model.actions.nameVoice(pair, 3, "Ben Cole")
        check("a swap reaches both names, whoever said it", shown() == "- Ben will pay Ana back. \(second)\n", shown() ?? "")
        studio.change(pair) { $0.notes = pairNotes("Ana", "Ana Ruiz", "Ben", "Ben Cole") }
        model.actions.nameVoice(pair, 2, "Ben Cole")
        model.actions.nameVoice(pair, 3, "Ana Ruiz")
        model.actions.nameVoice(pair, 2, "Ana Ruiz")
        model.actions.nameVoice(pair, 3, "Ben Cole")
        check("and swapped back", shown() == pairNotes("Ana", "Ana Ruiz", "Ben", "Ben Cole"))
        model.actions.fixWord("cloud", "Claude", .meeting(pair))
        model.actions.nameVoice(pair, 2, "Will Shaw")
        try await wait { model.fixed?.elsewhere != nil }
        try await Task.sleep(for: .milliseconds(600))
        let named = try await library.lines(of: pair)
        check("a voice named during a fix keeps its name", named.map(\.text) == ["Monday works.", "Will Claude pay?"] && named.first?.voice == .other(number: 2, name: "Will Shaw") && model.lines == named
              && shown()?.hasPrefix("- Will: “Monday works.”") == true)
        studio.change(pair) { $0.notes = "- Will the bank pay? Will said so. \(first)\n- Will said \"Will called\". \(first)\n" }
        model.actions.nameVoice(pair, 2, "Ben Moss")
        check("a name that's also a word is left alone where it's the word", shown() == "- Will the bank pay? Ben Moss said so. \(first)\n- Ben Moss said \"Will called\". \(first)\n", shown() ?? "")
        studio.draft = (busy, old)
        model.actions.fixWord("cloud", "Claude", .meeting(busy))
        try await wait { model.fixed?.elsewhere != nil }
        check("a fix reaches a transcript whose notes are being written", try await library.lines(of: busy).first?.text == "Ask Claude about the line.")
        check("and the notes from before, should the new ones fail", studio.draft?.before == "## cloud visit\n- You’ll ask Claude about the line. \(mark)\n")
        let begun = model.meetings.first { $0.id == busy }!, written = studio.finished("- Claude and cloud are in line. \(mark)\n", for: begun)
        check("and the new ones, when they're done", written == "- Claude and Claude are in line. \(mark)\n")
        studio.draft = nil
        studio.change(busy) { $0.notes = written }
        let start = ContinuousClock.now
        model.actions.fixEverywhere()
        for _ in 0 ..< 20 where model.fixed?.isEverywhere != true { try await wait { model.fixed?.isEverywhere == true } }
        let left = try await library.dictations(before: nil, limit: .max).count { $0.text.contains("cloud") }
        check("everywhere means everywhere", model.fixed?.isEverywhere == true && left == 0, "1,200 places in \(start.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds])))")
        check("notes from Wispr Flow too", try await library.meeting(wispr)?.notes == "## Plan\n- Claude sends the oak\n")
        model.actions.undoFix()
        for _ in 0 ..< 20 where try await library.meeting(wispr)?.notes?.contains("cloud") != true { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .milliseconds(600))
        check("undoing it puts back what the AI wrote", try await library.meeting(busy)?.notes == "- Claude and cloud are in line. \(mark)\n")
        model.actions.fixWord("line", "Lyne", .meeting(busy))
        try await wait { model.fixed?.elsewhere != nil }
        try await Task.sleep(for: .milliseconds(600))
        check("the marks that say where a point came from survive", try await library.meeting(busy)?.notes == "- Claude and cloud are in Lyne. \(mark)\n")
        model.actions.undoFix()
        try await Task.sleep(for: .milliseconds(600))

        if let hit = hits.first(where: { if case .dictation = $0.place { true } else { false } }) {
            model.actions.open(hit)
            try await wait { model.dictationToShow != nil }
            check("search opens the exact dictation, however old", model.place == .dictations && model.dictations.first { $0.id == model.dictationToShow }?.text.contains("quince") == true)
        }
        let order = model.dictations.map(\.id), gone = order[3]
        model.actions.deleteDictation(gone)
        try await Task.sleep(for: .milliseconds(200))
        check("a deleted dictation leaves the disk at once", try await library.dictation(gone) == nil && !model.dictations.contains { $0.id == gone })
        model.actions.undoDelete()
        try await Task.sleep(for: .milliseconds(200))
        check("undo brings it back where it was", try await library.dictation(gone) != nil && model.dictations.map(\.id) == order && model.deletedDictation == nil)

        check("nothing is sent anywhere until someone chooses", model.writers.first { $0.id == model.noteWriterID }?.info.isLocal == true && settings.string(forKey: "NoteWriter") == nil, model.noteWriterID)
        model.noteWriterID = "claude"
        studio.useSettings()
        check("a choice is remembered", make().model.noteWriterID == "claude")
        check("setting up starts once and ends once", model.isNew && { model.actions.finishSetup(); return !make().model.isNew }())
        do {
            let studio = make(), pill = studio.dictation.model
            studio.model.rival = "Wispr Flow"
            studio.model.isNew = true
            studio.mentionRival()
            check("another app on fn is left to the list on a new Mac", pill.toast == nil)
            studio.model.isNew = false
            pill.mode = .holding
            studio.mentionRival()
            check("and never interrupts someone talking", pill.toast == nil)
            pill.mode = .idle
            studio.mentionRival()
            check("then it's said, with what to do about it", pill.toast?.title.contains("Wispr Flow") == true && pill.toast?.detail?.contains("Quit") == true && pill.toast?.action == nil)
            pill.toast = nil
            studio.mentionRival()
            let next = make()
            (next.model.rival, next.model.isNew) = ("Wispr Flow", false)
            next.mentionRival()
            check("once, not every time", pill.toast == nil && next.dictation.model.toast == nil)
        }
        studio.checkSteps()
        print("     steps:", model.steps.map { "\($0.kind) \($0.state)" }.joined(separator: ", "), "| other app on fn:", model.rival ?? "none")
        return passed
    }

    /// The same steps a real dictation takes, without the microphone or the paste.
    private static func words(in recording: URL) async throws -> String {
        let heard = try await ParakeetSpeech().transcribe(recording, hints: [])
        let result = try await Cleaner(writer: AppleIntelligence(), patience: .seconds(30), isSparing: true).clean(heard)
        if let problem = result.problem { print("cleanup:", problem.message) }
        return result.text
    }
}
