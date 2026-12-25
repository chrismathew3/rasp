import AppKit
import PillCore
import SwiftUI

/// Draws every screen and state to PNG without ever putting a window on screen: the window is never ordered in, so it
/// can't take focus, and nothing here asks the system for anything.
enum Shots {
    static let regular = CGSize(width: 1120, height: 760), narrow = CGSize(width: 760, height: 520), wide = CGSize(width: 1600, height: 1000)

    static func draw(to folder: URL, only: String?) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // SwiftUI names its controls only when something is listening, as VoiceOver would be. This affects this process alone.
        let listen = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        if NSApp.responds(to: listen) { _ = NSApp.perform(listen, with: NSNumber(value: true), with: "AXEnhancedUserInterface") }
        for shot in all where only.map({ shot.name.contains($0) }) ?? true {
            for (suffix, size) in shot.sizes {
                let stage = Stage(shot.model(), size: size)
                try await stage.settle()
                try await shot.then(stage)
                try stage.save(to: folder.appending(path: shot.name + suffix + ".png"))
                for control in stage.unnamed() { print(shot.name + suffix, "| no name for VoiceOver:", control) }
            }
        }
        if only == nil || only == "speed" { try await speed() }
        if only == nil || only == "undo" { try await undo() }
        if only == "film" { try await film(to: folder) }
        let page = Sample.model()
        page.place = lease
        let stage = Stage(page, size: regular)
        try await stage.settle()
        print("clicks in the top strip reach the page:", stage.reaches("Meetings"))
    }

    // MARK: Screens

    private struct Shot {
        var name: String
        var sizes: [(String, CGSize)]
        var model: () -> WindowModel
        var then: (Stage) async throws -> Void
    }

    private static func shot(_ name: String, _ place: WindowModel.Place = .today, on sizes: [(String, CGSize)] = [("", regular), ("-narrow", narrow)],
                             _ set: @escaping (WindowModel) -> Void = { _ in }) -> Shot {
        shot(name, place, on: sizes, then: { _ in }, set)
    }

    private static func shot(_ name: String, _ place: WindowModel.Place = .today, on sizes: [(String, CGSize)] = [("", regular), ("-narrow", narrow)],
                             then: @escaping (Stage) async throws -> Void, _ set: @escaping (WindowModel) -> Void = { _ in }) -> Shot {
        Shot(name: name, sizes: sizes, model: {
            let model = Sample.model()
            model.place = place
            set(model)
            return model
        }, then: then)
    }

    private static let one = [("", regular)], low = [("-narrow", narrow)]
    private static let lease = WindowModel.Place.meeting(Sample.leaseID)

    private static func live(_ model: WindowModel, jotted: String = "3 years, not 2\nbreak clause at 18 months\n\nLoading bay\n- 7 to 10 only\n- ask Owen about early deliveries\n") {
        model.meetings[0] = Sample.lease(notes: nil, jotted: jotted, ended: false)
        // The clock on screen runs from the real time, so the start is set back from it.
        model.live = .init(meetingID: Sample.leaseID, started: .now.addingTimeInterval(-727))
        model.live?.coming = [Line(meetingID: Sample.leaseID, voice: .other(number: 2, name: nil), start: 722, end: 727, text: "The other thing is power. The new planer needs")]
        model.lines = Array(Sample.leaseLines.prefix(10))
        model.recordings = []
    }

    private static let found = WindowModel.WisprFound(dictations: 12402, meetings: 86, words: 214, settings: ["sounds", "the pill", "meeting prompts", "opening at login", "writing style"])
    private static let trouble = WindowModel.Trouble(title: "We can’t hear the other side.", advice: "Switch on \(Brand.name) under Screen & System Audio Recording.", fix: .callSound)
    private static let isFull = WindowModel.Trouble(title: "The recording can’t be saved.", advice: "Free some space on this Mac. Until then it’s held in memory.")

    private static let all: [Shot] = [
        shot("01-today", on: [("", regular), ("-narrow", narrow), ("-wide", wide)]),
        shot("02-today-started", on: one) { $0.now = Sample.at(day: 0, 10, 34) },
        shot("03-today-later", on: one) { $0.now = Sample.at(day: 0, 10, 50); $0.upcoming.removeFirst(2) },
        shot("04-today-clear", on: one) { $0.now = Sample.at(day: 0, 17, 40); $0.upcoming.removeFirst(4) },
        shot("05-today-no-calendar") { $0.calendar = .off; $0.upcoming = []; $0.meetings = []; $0.dictations = []; $0.imports = .found(found) },
        shot("05-first-day") { first($0) },
        shot("05-first-day-import") { first($0); $0.imports = .found(found) },
        shot("05-first-day-rival", on: one) { first($0, Sample.steps(microphone: .done, keys: .done, speech: .downloading(0.38))); $0.rival = "Wispr Flow"; $0.imports = .finished(found) },
        shot("05-first-day-waiting") { first($0, Sample.steps(microphone: .done, keys: .waiting, speech: .downloading(0.38))) },
        shot("05-first-day-problem", on: one) { first($0, Sample.steps(microphone: .done, keys: .done)); $0.downloadProblem = "The download stopped because this Mac went offline. What arrived is kept." },
        shot("05-first-day-unchecked", on: one) { first($0, []) },
        shot("05-first-day-try") { first($0, Sample.steps(microphone: .done, keys: .done, speech: .done)) },
        shot("05-first-day-try-rival", on: one) { first($0, Sample.steps(microphone: .done, keys: .done, speech: .done)); $0.rival = "Wispr Flow" },
        shot("05-first-day-works", then: { stage in
            try await stage.press("It heard that the first time.".typed)
            stage.model.hasDictated = true
            try await stage.settle(0.9)
        }) { first($0, Sample.steps(microphone: .done, keys: .done, speech: .done, callSound: .done)); $0.imports = .found(found) },
        shot("05-first-day-larger", on: low) { first($0); $0.textScale = 1.6 },
        shot("05-first-day-try-larger", on: low) { first($0, Sample.steps(microphone: .done, keys: .done, speech: .done)); $0.textScale = 1.6 },
        shot("04-today-untitled", on: one) { $0.meetings[0].title = " "; $0.meetings[1].notes = " \n"; $0.meetings[1].jotted = "" },
        shot("20-meetings-untitled", .meetings, on: one) { $0.meetings[0].title = "" },
        shot("05-skipped") { $0.steps = Sample.steps(microphone: .done, speech: .downloading(0.38)); $0.rival = "Wispr Flow" },
        shot("05-today-no-google") { $0.calendar = .on(accounts: [.init(name: "iCloud", kind: .other, calendars: ["Home"])]); $0.upcoming = [] },
        shot("05-today-adding-google", on: one) { $0.calendar = .on(accounts: [.init(name: "iCloud", kind: .other, calendars: ["Home"])]); $0.upcoming = []; $0.isAddingGoogle = true },
        shot("05-today-no-google-busy") { $0.calendar = .on(accounts: [.init(name: "iCloud", kind: .other, calendars: ["Home"])]) },
        shot("05-first-day-google", on: one) { first($0, Sample.steps(microphone: .done, keys: .done, speech: .done, callSound: .done, calendar: .done) + [.init(kind: .google, state: .waiting)]) },
        shot("06-today-calendar-refused") { $0.calendar = .refused; $0.upcoming = []; $0.meetings = [] },
        shot("07-today-import-running", on: one) { $0.imports = .running(done: 0.64) },
        shot("08-today-import-done") { var all = found; all.withoutTranscript = 22; $0.imports = .finished(all) },
        shot("08-today-import-done-rival") { var all = found; all.withoutTranscript = 22; $0.imports = .finished(all); $0.rival = "Wispr Flow" },
        shot("08-today-import-done-larger", on: low, then: { try await $0.scrollToEnd() }) { $0.upcoming = []; $0.meetings = []; $0.imports = .finished(found); $0.rival = "Wispr Flow"; $0.textScale = 1.6 },
        shot("09-today-import-failed", on: one) { $0.imports = .failed("Wispr Flow was busy with its library. Quit it, then try again.") },
        shot("10-today-cut-off") { $0.now = Sample.at(day: 0, 14, 52); $0.cutOff = .init(meetingID: Sample.leaseID, start: Sample.at(day: 0, 14, 0), safe: 31 * 60) },
        shot("11-today-recording") { live($0) },
        shot("12-today-recording-trouble") { live($0); $0.live?.trouble = trouble },
        shot("12-today-recording-trouble-larger", on: low) { live($0); $0.live?.trouble = trouble; $0.textScale = 1.6 },
        shot("12-today-recording-full", on: [("", regular), ("-narrow", narrow)]) { live($0); $0.live?.trouble = isFull; $0.live?.isPaused = true; $0.live?.pausedAt = .now },
        shot("13-today-cant-hear") { $0.refused = [.callSound] },
        shot("13-today-cant-hear-you") { $0.refused = [.microphone, .callSound] },
        shot("13-today-cant-hear-larger", on: low) { $0.refused = [.microphone]; $0.textScale = 1.6 },
        shot("14-today-loading", on: one, then: { try await $0.settle(0.5) }) { $0.isLoading = true; $0.upcoming = []; $0.meetings = [] },
        shot("15-library-problem", on: one) { $0.libraryProblem = "The file is in use by another copy of \(Brand.name). Quit it, then try again." },
        shot("16-today-long-title", on: one) { $0.upcoming[0].title = "Second round with the landlord’s solicitor about the loading bay, the power and the three-year term" },

        shot("20-meetings", .meetings, on: [("", regular), ("-narrow", narrow), ("-wide", wide)]),
        shot("20-meetings-keyboard", .meetings, on: one, then: { try await $0.press([Stage.tab, Stage.tab]) }),
        shot("20-meetings-keyboard-low", .meetings, on: [("", regular), ("-narrow", narrow)], then: { try await $0.press(Array(repeating: Stage.down, count: 6)) }),
        shot("21-meetings-empty", .meetings) { $0.meetings = []; $0.lines = [] },
        shot("22-meetings-answer", .meetings, on: one) {
            across($0)
        },
        shot("22-meetings-answer-narrow", .meetings, on: [("", narrow)]) { across($0) },
        shot("22-meetings-answer-larger", .meetings, on: low) { across($0); $0.textScale = 1.6 },
        shot("23-meetings-not-ready", .meetings) { notReady($0) },
        shot("23-meetings-local", .meetings, on: one) { $0.noteWriterID = "apple-intelligence" },
        shot("24-meetings-larger", .meetings, on: low) { $0.textScale = 1.6 },
        shot("24-meetings-typing-larger", .meetings, on: low, then: { try await $0.type("What did Owen say about April", into: "Ask across") }) { $0.textScale = 1.6 },
        shot("24-meetings-typing", .meetings, then: { try await $0.type("What did Owen say about April", into: "Ask across") }),

        shot("30-notes", lease, on: [("", regular), ("-narrow", narrow), ("-wide", wide)]),
        shot("30-notes-picked", lease, on: [("", regular), ("-narrow", narrow)]) {
            $0.noteWriterID = "apple-intelligence"
            $0.meetings[0].notes = Sample.pickedNotes
            $0.meetings[0].writer = "Apple Intelligence"
        },
        shot("31-notes-pointed", lease, on: one, then: { try await $0.point("The landlord pays for the cable run") }),
        shot("31-notes-pointed-narrow", lease, on: [("", narrow)], then: { try await $0.point("The rent holds at") }),
        shot("31-notes-pointed-pair", lease, on: one, then: { try await $0.point("The landlord pays for the cable run") }) { $0.meetings[0] = Sample.pair; $0.lines = Sample.pairLines },
        shot("32-notes-quote", lease, on: one, then: { try await $0.point("The landlord pays for the cable run") }) { $0.showsTranscript = false },
        shot("32-notes-quote-low", lease, on: one, then: { try await $0.point("Tomas asks the insurer") }) { $0.showsTranscript = false },
        shot("32-notes-transcript-narrow", lease, on: [("", narrow)], then: { try await $0.click("Transcript") }),
        shot("33-notes-not-ready", lease) { notReady($0) },
        shot("33-notes-closed", lease, on: one) { $0.showsTranscript = false },
        shot("34-notes-from-search", lease, on: one, then: { try await $0.settle(0.5) }) { $0.lineToShow = Sample.lineID(19) },
        shot("35-notes-asking", lease, on: one) { $0.answer = .init(question: "What do I owe the landlord?", text: "", isWriting: true) },
        shot("36-notes-answer", lease) {
            $0.answer = .init(question: "What do I have to pay for?", text: "You pay the electrician for the power, about $1,800. The landlord pays for the cable. [[line:\(Sample.lineID(11).uuidString)]]\n\nThe rent doesn't change if you sign before the end of March. [[line:\(Sample.lineID(4).uuidString)]]", isWriting: false)
        },
        shot("36-notes-answer-end", lease, on: [("-narrow", narrow)], then: { try await $0.scrollToEnd() }) {
            $0.answer = .init(question: "What do I have to pay for?", text: "You pay the electrician for the power, about $1,800. The landlord pays for the cable.\n\nThe rent doesn't change if you sign before the end of March.", isWriting: false)
        },
        shot("37-notes-ask-refused", lease) { $0.answer = .init(question: "What do I have to pay for?", text: "", isWriting: false, failure: "Your Anthropic account is out of credit or over its limit. Sort that out with Anthropic, then try again.") },
        shot("37-notes-ask-failed", lease) { $0.answer = .init(question: "What do I have to pay for?", text: "", isWriting: false, failure: "Can’t reach Anthropic. Check your internet connection, then try again.") },
        shot("38-notes-all-ai", lease, on: one) { $0.meetings[0].jotted = "" },
        shot("39-notes-transcribing-again", lease, on: one) { $0.transcribing = [Sample.leaseID: 0.42] },
        shot("40-notes-rewrite-failed-larger", lease, on: low) { $0.notesState = .failed("Your Anthropic account is out of credit or over its limit. Sort that out with Anthropic, then try again."); $0.textScale = 1.6 },
        shot("40-notes-rewrite-failed", lease) { $0.notesState = .failed("Your Anthropic account is out of credit or over its limit. Sort that out with Anthropic, then try again.") },
        shot("40-notes-rewrite-interrupted", lease) { $0.notesState = .failed("Can’t reach Anthropic. Check your internet connection, then try again.") },
        shot("41-ready-to-write", lease) { $0.meetings[0] = Sample.lease(notes: nil) },
        shot("41-ready-larger", lease, on: low) { $0.meetings[0] = Sample.lease(notes: nil); $0.textScale = 1.6 },
        shot("41-ready-just-stopped", lease) { $0.meetings[0] = Sample.lease(notes: nil); $0.justStopped = Sample.leaseID },
        shot("41-ready-just-stopped-larger", lease, on: low) { $0.meetings[0] = Sample.lease(notes: nil); $0.justStopped = Sample.leaseID; $0.textScale = 1.6 },
        shot("41-ready-just-stopped-transcribing", lease, on: one) { $0.meetings[0] = Sample.lease(notes: nil); $0.justStopped = Sample.leaseID; $0.lines = []; $0.transcribing = [Sample.leaseID: 0.3] },
        shot("41-not-ready", lease) { $0.meetings[0] = Sample.lease(notes: nil); notReady($0) },
        shot("41-not-ready-larger", lease, on: low) { $0.meetings[0] = Sample.lease(notes: nil); notReady($0); $0.textScale = 1.6 },
        shot("41-not-ready-none-ready", lease, on: one) { $0.meetings[0] = Sample.lease(notes: nil); notReady($0); $0.writers.removeAll { $0.readiness == .ready } },
        shot("41-ready-finishing-transcript", lease, on: one) { $0.meetings[0] = Sample.lease(notes: nil); $0.transcribing = [Sample.leaseID: 0.3] },
        shot("42-writing-waiting", lease) { $0.meetings[0] = Sample.lease(notes: nil); $0.notesState = .writing; $0.transcribing = [Sample.leaseID: 0.3] },
        shot("42-writing", lease, on: one) { $0.meetings[0] = Sample.lease(notes: nil); $0.notesState = .writing },
        shot("42-writing-half", lease) {
            let half = Sample.leaseNotes.prefix(upTo: Sample.leaseNotes.range(of: "only reaches")!.lowerBound)
            $0.meetings[0] = Sample.lease(notes: String(half)); $0.notesState = .writing
        },
        shot("43-writing-refused", lease) { $0.meetings[0] = Sample.lease(notes: nil); $0.notesState = .failed("Anthropic didn’t accept your API key. Check it in Settings.") },
        shot("43-writing-failed", lease) { $0.meetings[0] = Sample.lease(notes: nil); $0.notesState = .failed("Can’t reach Anthropic. Check your internet connection, then try again.") },
        shot("44-nothing-heard-recording", lease) { $0.meetings[0] = Sample.lease(notes: nil, jotted: ""); $0.lines = [] },
        shot("44-nothing-heard", lease, on: one) { $0.meetings[0] = Sample.lease(notes: nil, jotted: ""); $0.lines = []; $0.recordings = [] },
        shot("45-imported", lease, on: one) { $0.meetings[0] = Sample.lease(jotted: ""); $0.meetings[0].origin = .wispr; $0.lines = []; $0.recordings = [] },
        shot("46-very-long", lease) { long($0) },
        shot("47-deleted", .meeting(UUID()), on: one),

        shot("50-live", lease, on: [("", regular), ("-narrow", narrow), ("-wide", wide)]) { live($0) },
        shot("51-live-start", lease) { live($0, jotted: ""); $0.lines = []; $0.live?.coming = []; $0.live?.started = .now.addingTimeInterval(-4) },
        shot("52-live-paused", lease, on: one) { live($0); $0.live?.isPaused = true; $0.live?.pausedAt = .now; $0.live?.coming = [] },
        shot("53-live-trouble", lease) { live($0); $0.live?.trouble = trouble; $0.live?.coming = [] },
        shot("53-live-trouble-larger", lease, on: [("", regular), ("-narrow", narrow)]) { live($0); $0.live?.trouble = trouble; $0.live?.coming = []; $0.textScale = 1.6 },
        shot("53-live-trouble-closed", lease, on: one) { live($0); $0.live?.trouble = trouble; $0.showsTranscript = false },
        shot("53-live-trouble-larger-some", lease, on: [("", regular), ("-narrow", narrow)]) { live($0); $0.live?.trouble = trouble; $0.live?.coming = []; $0.textScale = 1.25 },
        shot("53-live-trouble-paused", lease) { live($0); $0.live?.trouble = trouble; $0.live?.isPaused = true; $0.live?.pausedAt = .now; $0.live?.coming = [] },
        shot("53-live-full-larger", lease, on: low) { live($0); $0.live?.trouble = isFull; $0.live?.isPaused = true; $0.live?.pausedAt = .now; $0.textScale = 1.6 },
        shot("53-live-trouble-transcript", lease, on: low, then: { try await $0.click("Transcript") }) { live($0); $0.live?.trouble = trouble },
        shot("50-live-transcript-narrow", lease, on: [("", narrow)], then: { try await $0.click("Transcript") }) { live($0) },
        shot("53-live-full", lease) { live($0); $0.live?.trouble = isFull; $0.live?.coming = [] },
        shot("53-live-full-paused", lease) { live($0); $0.live?.trouble = isFull; $0.live?.isPaused = true; $0.live?.pausedAt = .now; $0.live?.coming = [] },
        shot("54-live-recovered", lease, then: { stage in
            stage.model.live?.trouble = nil
            try await stage.settle(0.8)
        }) { live($0); $0.live?.trouble = trouble },
        shot("55-live-elsewhere", .dictations, on: one) { live($0) },
        shot("56-live-elsewhere-trouble", .dictations) { live($0); $0.live?.trouble = trouble },
        shot("57-live-transcript-closed", lease, on: one) { live($0); $0.showsTranscript = false },

        shot("58-live-long-typing", lease, on: one) { live($0, jotted: (1 ... 40).map { "\($0). Something typed quickly while people talk" }.joined(separator: "\n")) },

        shot("60-dictations", .dictations, on: [("", regular), ("-narrow", narrow), ("-wide", wide)]),
        shot("61-dictations-copy", .dictations, on: one, then: { try await $0.point("Hi Owen, could you") }),
        shot("61-dictations-keyboard", .dictations, on: one, then: { try await $0.press([Stage.down, Stage.down]) }),
        shot("61-dictations-keyboard-low", .dictations, on: one, then: { try await $0.press(Array(repeating: Stage.down, count: 9)) }),
        shot("61-dictations-keyboard-back", .dictations, on: one, then: { try await $0.press(Array(repeating: Stage.down, count: 14) + Array(repeating: Stage.up, count: 14)) }),
        shot("62-dictations-open", .dictations, on: one, then: { stage in
            try await stage.click("Hi Owen, could you")
        }),
        shot("63-dictations-empty", .dictations) { $0.dictations = [] },

        shot("64-dictations-fixing", .dictations, then: { stage in
            try await stage.press([Stage.down, Stage.down, Stage.down, Stage.down, Stage.down])
            try await stage.click("Fix a word")
        }) { misheard($0) },
        shot("64-dictations-fixing-larger", .dictations, then: { stage in
            try await stage.press([Stage.down, Stage.down, Stage.down, Stage.down, Stage.down])
            try await stage.click("Fix a word")
        }) { misheard($0); $0.textScale = 1.6 },
        shot("65-dictations-picked", .dictations, on: one, then: { stage in
            try await stage.press([Stage.down, Stage.down, Stage.down, Stage.down, Stage.down])
            try await stage.click("Fix a word")
            try await stage.click("wit", exactly: true)
            try await stage.click("lock", exactly: true)
        }) { misheard($0) },
        shot("65-dictations-fixed", .dictations, on: one, then: { stage in
            try await stage.press([Stage.down, Stage.down, Stage.down, Stage.down, Stage.down])
            try await stage.click("Fix a word")
            try await stage.press("wit lock".typed + [Stage.enter] + "Whitlockk".typed + [Stage.back])
        }) { misheard($0) },
        shot("66-dictations-taught", .dictations, on: one, then: { stage in
            try await stage.press([Stage.down, Stage.down, Stage.down, Stage.down, Stage.down])
            try await stage.click("Fix a word")
            try await stage.press("wit lock".typed + [Stage.enter] + "Whitlock".typed + [Stage.enter])
            try await stage.settle(0.5)
        }) { misheard($0) },

        shot("66-dictations-fix-counting", .dictations, on: one) { misheard($0); $0.dictations[4].text = "Can you ask Hana Whitlock for the photo of the joint from this morning? The one with the gap."; $0.fixed = .init(wrong: "wit lock", right: "Whitlock", spot: .dictation($0.dictations[4].id)) },
        shot("66-dictations-fix-everywhere", .dictations, on: low) { $0.fixed = .init(wrong: "wit lock", right: "Whitlock", spot: .dictation($0.dictations[4].id), elsewhere: 3, isEverywhere: true) },
        shot("66-dictations-fix-larger", .dictations, on: low) { $0.fixed = .init(wrong: "wit lock", right: "Whitlock", spot: .dictation($0.dictations[4].id), elsewhere: 3); $0.textScale = 1.6 },
        shot("67-dictations-deleted", .dictations, then: { try await $0.press([Stage.down, Stage.down, Stage.back]); try await $0.settle(0.5) }),
        shot("68-dictations-shown", .dictations) { $0.dictationToShow = $0.dictations[43].id },
        shot("68-dictations-shown-far", .dictations, on: one, then: { try await $0.settle(0.6) }) { $0.dictations = Sample.dictations(5000); $0.dictationToShow = $0.dictations[3403].id },
        shot("69-fix-in-transcript", lease, on: one, then: { stage in
            try await stage.point("So I spoke to the landlord")
        }),
        shot("69-fix-in-transcript-open", lease, then: { stage in
            if await stage.isNarrow { try await stage.click("Transcript") }
            try await stage.fixWord(in: "So I spoke to the landlord")
            try await stage.click("landlord", exactly: true)
        }),
        shot("69-fix-in-transcript-larger", lease, then: { stage in
            // Text this large leaves no room beside the notes, so it opens over them in both.
            try await stage.click("Transcript")
            try await stage.fixWord(in: "So I spoke to the landlord")
            try await stage.click("landlord", exactly: true)
            try await stage.settle(0.6)
        }) { $0.textScale = 1.6 },
        shot("69-fix-from-a-note", lease, on: one, then: { stage in
            try await stage.click("The landlord pays for the cable run")
            try await stage.settle(0.5)
        }),
        shot("69-fix-in-notes-larger", lease, on: low, then: { stage in
            try await stage.fixWord(in: "The new planer needs three-phase power")
        }) { $0.showsTranscript = false; $0.textScale = 1.6 },
        shot("69-fix-in-notes-open", lease, then: { stage in
            try await stage.fixWord(in: "The new planer needs three-phase power")
            try await stage.click("planer", exactly: true)
        }) { $0.showsTranscript = false },
        shot("69-fixed-in-notes", lease, then: { stage in
            try await stage.fixWord(in: "The new planer needs three-phase power")
            try await stage.press("planer".typed + [Stage.enter] + "Planer".typed + [Stage.enter])
            try await stage.settle(0.5)
        }) { $0.showsTranscript = false },

        shot("70-words", .words),
        shot("70-words-larger-some", .words) { $0.textScale = 1.2 },
        shot("70-words-larger", .words) { $0.textScale = 1.4 },
        shot("70-words-larger-most", .words) { $0.textScale = 1.6 },
        shot("70-words-end", .words, then: { try await $0.scrollToEnd() }),
        shot("70-words-larger-most-end", .words, on: low, then: { try await $0.scrollToEnd() }) { $0.textScale = 1.6 },
        shot("73-words-removed", .words, then: { try await $0.click("Remove Reyes-Lindqvist") }),
        shot("73-words-removed-larger", .words, on: low, then: { try await $0.click("Remove Reyes-Lindqvist") }) { $0.textScale = 1.6 },
        shot("73-snippet-removed", .words, on: one, then: { try await $0.click("Remove workshop address") }),
        shot("72-words-adding", .words, then: { stage in
            try await stage.focusField("Name or word")
            try await stage.press("Whitlock".typed + [Stage.enter] + "wit lock".typed)
        }),
        shot("71-words-empty", .words, on: one) { $0.terms = [] },

        shot("80-settings", .settings) { $0.imports = .found(found); $0.microphones = [.init(id: "built-in", name: "MacBook Pro Microphone")]; $0.microphoneID = "built-in" },
        shot("81-settings-end", .settings, on: one, then: { try await $0.scrollToEnd() }) { $0.imports = .found(found) },
        shot("81-settings-rival", .settings) { $0.rival = "Wispr Flow"; $0.cleanerID = "none"; $0.imports = .finished(found) },
        shot("81-settings-rival-end", .settings, on: one, then: { try await $0.scrollToEnd() }) { $0.rival = "Wispr Flow"; $0.imports = .finished(found) },
        shot("87-settings-life", .settings, on: [("", CGSize(width: 1120, height: 1500)), ("-narrow", CGSize(width: 640, height: 1700))]) { $0.life = .off("That isn’t the line from your database. It’s an address with a key after it, like https://example.com/#hos_…") },
        shot("87-settings-life-sending", .settings, on: [("", CGSize(width: 1120, height: 1500)), ("-narrow", CGSize(width: 640, height: 1700))]) { $0.life = .on(.init(host: "meetings.example", there: 15, waiting: 12)) },
        shot("87-settings-life-done", .settings, on: [("", CGSize(width: 1120, height: 1500)), ("-narrow", CGSize(width: 640, height: 1700))]) { $0.life = .on(.init(host: "meetings.example", there: 27)) },
        shot("87-settings-life-key", .settings, on: [("", CGSize(width: 1120, height: 1500)), ("-narrow", CGSize(width: 640, height: 1700))]) { $0.life = .on(.init(host: "meetings.example", there: 27, waiting: 1, trouble: "Your database no longer accepts this key. Make a new one there and paste the new line.", needsLine: true)) },
        shot("82-settings-key", .settings) { $0.writers = Sample.writers(claude: .needs("Add your API key")); $0.cleanerID = "ollama" },
        shot("83-settings-download", .settings, on: one) { $0.transcribers[0].readiness = .needs("Download it first"); $0.transcribers[0].downloadSize = "about 600 MB"; $0.cleanerID = "none" },
        shot("84-settings-downloading", .settings, on: one) { $0.transcribers[0].readiness = .needs("Download it first"); $0.transcribers[0].downloadSize = "about 600 MB"; $0.downloads = ["parakeet": 0.38] },
        shot("86-settings-download-apple", .settings, on: one) {
            $0.transcriberID = "apple"; $0.transcribers[1].readiness = .needs("Download Apple’s speech model for English"); $0.transcribers[1].downloadSize = "free from Apple"
        },
        shot("85-settings-download-failed", .settings, on: one) {
            $0.transcribers[0].readiness = .needs("Download it first"); $0.transcribers[0].downloadSize = "about 600 MB"
            $0.downloadProblem = "The download stopped because this Mac went offline. What arrived is kept, so it carries on from there."
        },

        shot("85-settings-download-failed-larger", .settings, on: low) {
            $0.transcribers[0].readiness = .needs("Download it first"); $0.transcribers[0].downloadSize = "about 600 MB"; $0.textScale = 1.6
            $0.downloadProblem = "The download stopped because this Mac went offline. What arrived is kept, so it carries on from there."
        },

        shot("90-search", on: one) { $0.isSearching = true },
        shot("91-search-found") { $0.isSearching = true; $0.query = "break clause"; $0.hits = Sample.search("") },
        shot("92-search-nothing", on: one) { $0.isSearching = true; $0.query = "marzipan" },

        shot("95-larger-today", on: one) { $0.textScale = 1.4 },
        shot("96-larger-notes", lease, on: one) { $0.textScale = 1.4 },
        shot("97-larger-live", lease, on: one) { live($0); $0.textScale = 1.4 },
        shot("97-larger-live-narrow", lease, on: [("", narrow)]) { live($0); $0.textScale = 1.4 },
        shot("98-larger-settings", .settings, on: one) { $0.textScale = 1.4 },
        shot("98-larger-settings-most", .settings, on: [("", regular), ("-narrow", narrow)]) { $0.textScale = 1.6; $0.rival = "Wispr Flow" },
        shot("98-larger-settings-most-end", .settings, on: low, then: { try await $0.scrollToEnd() }) { $0.textScale = 1.6; $0.imports = .finished(found) },
        shot("99-larger-search", on: low) { $0.isSearching = true; $0.query = "break clause"; $0.hits = Sample.search(""); $0.textScale = 1.6 },
    ]

    private static func first(_ model: WindowModel, _ steps: [WindowModel.Step] = Sample.steps()) {
        model.isNew = true
        model.steps = steps
        model.calendar = .off; model.upcoming = []; model.meetings = []; model.dictations = []; model.terms = []
        if steps.contains(where: { $0.kind == .speech && $0.state != .done }) { model.transcribers[0].downloadSize = "about 600 MB" }
    }

    private static func notReady(_ model: WindowModel) {
        model.writers.insert(Sample.claudeCode, at: 0)
        model.noteWriterID = "claude-code"
    }

    /// An answer drawn from two meetings.
    private static func across(_ model: WindowModel) {
        let oak = model.meetings[2], delivery = UUID(), prices = UUID(), lease = Sample.lineID(9)
        model.answer = .init(question: "What did we agree with Owen about oak?", text: "- Prime boards go up 6% in April, so the big order goes in this month. [[line:\(prices.uuidString)]] [[line:\(delivery.uuidString)]]\n- Owen still has to say whether he can deliver before 10. [[line:\(lease.uuidString)]]", isWriting: false,
                             sources: [prices: .init(meetingID: oak.id, title: oak.title, date: oak.start), delivery: .init(meetingID: oak.id, title: oak.title, date: oak.start),
                                       lease: .init(meetingID: Sample.leaseID, title: "Workshop lease", date: Sample.at(day: 0, 9, 34))])
    }

    /// A name nobody has taught it, heard as two ordinary words.
    private static func misheard(_ model: WindowModel) {
        model.dictations[4].text = "Can you ask Hana wit lock for the photo of the joint from this morning? The one with the gap."
        model.actions.deleteDictation = { _ in print("a key meant for a field deleted a dictation") }
    }

    private static func long(_ model: WindowModel) {
        let extra = (1 ... 14).map { part in
            "\n## Part \(part)\n" + (0 ..< 4).map { "- \(["The extractor can’t keep up with two sanders running together, so finishing moves to its own room with its own fan, and nobody sands after four.", "Dev measures the ducts on Friday.", "Quotes from three firms before anything is ordered, including one that has fitted a workshop this size before.", "Nothing decided yet."][$0]) [[line:\(Sample.lineID(($0 + part) % 20).uuidString)]]" }.joined(separator: "\n")
        }.joined(separator: "\n")
        model.meetings[0] = Sample.lease(notes: Sample.leaseNotes + "\n" + extra, title: "Finishing room, dust, airflow, the planer and everything else we said we’d get to before the end of the month")
        model.meetings[0].people += [Sample.hana, Sample.dev, Sample.priya, Sample.owen]
        model.lines = (0 ..< 1200).map { index in
            let line = Sample.leaseLines[index % Sample.leaseLines.count]
            return Line(id: index < 21 ? line.id : UUID(), meetingID: line.meetingID, voice: line.voice, start: Double(index) * 7, end: Double(index) * 7 + 6, text: line.text)
        }
    }

    // MARK: Words arriving

    /// The live transcript in motion: a few seconds of a call at the pace the speech engine really gives it, one picture every tenth of a second.
    private static func film(to folder: URL) async throws {
        let model = Sample.model()
        model.place = lease
        live(model)
        let them = Line.Voice.other(number: 2, name: nil), theirs = UUID(), mine = UUID(), clock = ContinuousClock()
        func line(_ id: UUID, _ voice: Line.Voice, _ start: Double, _ text: String) -> Line { Line(id: id, meetingID: Sample.leaseID, voice: voice, start: start, end: start + 5, text: text) }
        let last = line(theirs, them, 722, "The other thing is power. The new planer needs three-phase, and we’ve only got it on the east wall.")
        func say(_ text: String) { model.live?.coming = [line(theirs, them, 722, text)] }
        let script: [(Double, () -> Void)] = [
            (0.4, { say("The") }),
            (1.0, { say("The other thing is power") }),
            (1.6, { say("The other thing is power. The new planer") }),
            (2.2, { say("The other thing is power. The new planer needs three-phase, and we’ve") }),
            (2.9, { say(last.text) }),
            (3.3, { model.live?.coming.append(line(mine, .me, 728, "Right")) }),
            (3.7, { model.live?.coming.removeAll { $0.id == theirs }; model.lines.append(last) }),
            (4.1, { model.live?.coming = [line(mine, .me, 728, "Right, I’ll ask about that")] }),
            (4.8, { model.live?.coming = []; model.lines.append(line(mine, .me, 728, "Right, I’ll ask about that.")) }),
        ]
        model.live?.coming = []
        let stage = Stage(model, size: regular)
        try await stage.settle(0.6)
        let began = clock.now
        var next = 0
        for frame in 0 ..< 56 {
            let now = (clock.now - began) / .seconds(1)
            while next < script.count, script[next].0 <= now { script[next].1(); next += 1 }
            try stage.save(to: folder.appending(path: String(format: "film-%02d.png", frame)))
            try await clock.sleep(until: began + .milliseconds(100 * (frame + 1)))
        }
    }

    // MARK: Undo

    /// ⌘Z does the Undo that's on screen, and leaves a field alone.
    private static func undo() async throws {
        func check(_ what: String, _ isRight: Bool) { print(isRight ? "right:" : "WRONG:", what) }
        func open(_ place: WindowModel.Place) async throws -> (WindowModel, Stage) {
            let model = Sample.model()
            model.place = place
            let stage = Stage(model, size: regular)
            try await stage.settle()
            return (model, stage)
        }

        var (model, stage) = try await open(.dictations)
        let dictations = model.dictations
        try await stage.press([Stage.down, Stage.down, Stage.back])
        check("Delete takes a dictation out", model.dictations.count == dictations.count - 1)
        stage.undo()
        check("⌘Z puts it back where it was", model.dictations.map(\.id) == dictations.map(\.id) && !model.canUndo)

        (model, stage) = try await open(.words)
        let terms = Set(model.terms)
        try await stage.click("Remove Reyes-Lindqvist")
        check("a word can be removed", Set(model.terms) != terms && model.canUndo)
        try await stage.type("Hana", into: "Name or word")
        stage.undo()
        try await stage.settle()
        check("⌘Z in a field leaves the page alone", Set(model.terms) != terms && model.canUndo)
        check("⌘Z in a field takes back the typing", stage.typed != "Hana")
        stage.leaveField()
        stage.undo()
        check("⌘Z outside it puts the word back", Set(model.terms) == terms && !model.canUndo)

        (model, stage) = try await open(.dictations)
        model.fixed = .init(wrong: "wit lock", right: "Whitlock", spot: .dictation(model.dictations[4].id), elsewhere: 0)
        model.deletedDictation = model.dictations.removeLast()
        stage.undo()
        check("the newest goes first", model.deletedDictation == nil && model.fixed != nil)
        model.place = .words
        check("only what's on screen", !model.canUndo)
        model.place = .dictations
        stage.undo()
        check("then the one before it", model.fixed == nil && !model.canUndo)
    }

    // MARK: Speed

    /// Long lists and fast typing, timed. Each number is the main thread's time for one step.
    private static func speed() async throws {
        let model = Sample.model()
        model.dictations = Sample.dictations(5000)
        model.place = .dictations
        let clock = ContinuousClock()
        var stage: Stage!
        let opened = clock.measure { stage = Stage(model, size: regular) }
        try await stage.settle()
        let steps = stage.scrollSteps(300)
        print("5,000 dictations | opens in", opened.formatted(.units(allowed: [.milliseconds])), "| one scroll step: middle", steps.middle, "worst", steps.worst)

        let writing = Sample.model()
        live(writing, jotted: String(repeating: Sample.leaseJotted + "\n", count: 200))
        writing.place = lease
        let page = Stage(writing, size: regular)
        try await page.settle()
        let keys = page.typeKeys(200)
        print("800 lines of typing | one key: middle", keys.middle, "worst", keys.worst)
    }
}

/// One window that is never shown.
final class Stage {
    let model: WindowModel
    private let window: NSWindow
    private var host: NSView { window.contentView! }

    init(_ model: WindowModel, size: CGSize) {
        self.model = model
        window = WindowHost.make(model: model, size: size)
        host.layoutSubtreeIfNeeded()
    }

    func settle(_ seconds: Double = 0.25) async throws {
        try await Task.sleep(for: .seconds(seconds))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
    }

    func save(to file: URL) throws {
        let frame = host.superview ?? host
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(frame.bounds.width * 2), pixelsHigh: Int(frame.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        image.size = frame.bounds.size
        frame.cacheDisplay(in: frame.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: file)
    }

    // MARK: A pointer that doesn't move the real one

    /// Everything VoiceOver would find, with its name, kind and place on screen.
    private var heard: [(name: String, role: String, frame: CGRect, element: NSObject)] {
        var all: [(String, String, CGRect, NSObject)] = []
        func look(_ element: NSObject, _ depth: Int) {
            // SwiftUI's nodes answer these questions without declaring the protocol, so they're asked by name.
            func ask(_ question: String) -> Any? { element.responds(to: NSSelectorFromString(question)) ? element.value(forKey: question) : nil }
            guard depth < 60, ask("accessibilityRole") as? String != "AXScrollBar" else { return }
            let words = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { ask($0) as? String }.filter { !$0.isEmpty }
            all.append((words.joined(separator: " | "), ask("accessibilityRole") as? String ?? "", ask("accessibilityFrame") as? CGRect ?? .zero, element))
            for child in ask("accessibilityChildren") as? [NSObject] ?? [] { look(child, depth + 1) }
        }
        look(host, 0)
        return all
    }

    /// Controls with nothing for VoiceOver to say.
    func unnamed() -> [String] {
        let controls: Set = ["AXButton", "AXMenuButton", "AXPopUpButton", "AXTextField", "AXTextArea", "AXCheckBox"]
        return heard.filter { controls.contains($0.role) && $0.name.isEmpty && host.bounds.width > 0 }.map { "\($0.role) at \(Int($0.frame.midX)), \(Int($0.frame.midY))" }
    }

    private func place(of words: String) -> CGPoint? {
        guard let frame = heard.first(where: { $0.name.contains(words) && $0.role != "AXGroup" })?.frame else { print("couldn’t find “\(words)”"); return nil }
        return window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Whether a click on some words reaches the page, not the title bar over it.
    func reaches(_ words: String) -> Bool {
        guard let point = place(of: words), let frame = host.superview, let hit = frame.hitTest(frame.convert(point, from: nil)) else { return false }
        return hit === host || hit.isDescendant(of: host)
    }

    /// A pointer arriving, told to the page alone. The real pointer stays where it is.
    private nonisolated final class Arrival: NSEvent {
        var home: NSWindow?, number = 0, area: NSTrackingArea?, spot = CGPoint.zero
        override var type: NSEvent.EventType { .mouseMoved }
        override var window: NSWindow? { home }
        override var windowNumber: Int { number }
        override var locationInWindow: CGPoint { spot }
        override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
        override var modifierFlags: NSEvent.ModifierFlags { [] }
        override var trackingArea: NSTrackingArea? { area }
    }

    func point(_ words: String) async throws {
        guard let spot = place(of: words) else { return }
        let arrival = Arrival()
        (arrival.home, arrival.number, arrival.area, arrival.spot) = (window, window.windowNumber, host.trackingAreas.first, spot)
        host.mouseEntered(with: arrival)
        host.mouseMoved(with: arrival)
        try await settle(0.9)
    }

    func click(_ words: String, exactly: Bool = false) async throws {
        guard let found = heard.first(where: { (exactly ? $0.name == words : $0.name.contains(words)) && $0.role != "AXGroup" }) else { print("couldn’t find “\(words)”"); return }
        if (found.element as AnyObject).accessibilityPerformPress?() != true { print("couldn’t press “\(words)”") }
        try await settle(0.6)
    }

    /// Keys go to whatever has the focus in this window, not to the app in front.
    func press(_ keys: [(code: UInt16, words: String)]) async throws {
        for key in keys {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                   characters: key.words, charactersIgnoringModifiers: key.words, isARepeat: false, keyCode: key.code) else { continue }
                window.sendEvent(event)
            }
            try await settle(0.1)
        }
    }

    var isNarrow: Bool { host.bounds.width < 1000 }

    /// Starts fixing a word on a line, the way VoiceOver does.
    func fixWord(in words: String) async throws {
        guard let found = heard.first(where: { $0.name.contains(words) && $0.role != "AXGroup" }) else { print("couldn’t find “\(words)”"); return }
        let actions = found.element.value(forKey: "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? []
        guard let action = actions.first(where: { $0.name == "Fix a word" }) else { print("nothing to fix on “\(words)”:", actions.map(\.name)); return }
        if let run = action.handler { _ = run() } else if let target = action.target, let selector = action.selector { _ = target.perform(selector, with: action) }
        try await settle(0.6)
    }

    func type(_ words: String, into field: String) async throws {
        try await focusField(field)
        try await press(words.typed)
    }

    static let down: (code: UInt16, words: String) = (125, "\u{F701}"), up: (code: UInt16, words: String) = (126, "\u{F700}"), tab: (code: UInt16, words: String) = (48, "\t"), enter: (code: UInt16, words: String) = (36, "\r"), back: (code: UInt16, words: String) = (51, "\u{7F}")

    private func find<V: NSView>(_: V.Type, in view: NSView, where fits: (V) -> Bool = { _ in true }) -> V? {
        if let view = view as? V, fits(view) { return view }
        for child in view.subviews { if let found = find(V.self, in: child, where: fits) { return found } }
        return nil
    }

    /// Puts the cursor in a field, by the name VoiceOver gives it.
    func focusField(_ words: String) async throws {
        guard let found = heard.first(where: { $0.name.contains(words) && $0.role == "AXTextField" }) else { print("couldn’t find “\(words)”"); return }
        (found.element as AnyObject).setAccessibilityFocused?(true)
        try await settle(0.3)
    }

    /// What ⌘Z does here.
    func undo() { WindowHost.undo(in: window, model: model) }
    var typed: String { (window.firstResponder as? NSText)?.string ?? "" }
    func leaveField() { window.makeFirstResponder(nil) }

    func scrollToEnd() async throws {
        guard let scroll = find(NSScrollView.self, in: host), let page = scroll.documentView else { return }
        scroll.contentView.scroll(to: CGPoint(x: 0, y: page.isFlipped ? page.frame.height + scroll.contentInsets.bottom - scroll.contentView.bounds.height : 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle(0.4)
    }

    private func measure(_ count: Int, _ step: (Int) -> Void) -> (middle: String, worst: String) {
        let clock = ContinuousClock()
        let times = (0 ..< count).map { index in clock.measure { step(index); CATransaction.flush() } }.sorted()
        func show(_ time: Duration) -> String { String(format: "%.1f ms", Double(time.components.attoseconds) / 1e15 + Double(time.components.seconds) * 1000) }
        return (show(times[count / 2]), show(times[count - 1]))
    }

    func scrollSteps(_ count: Int) -> (middle: String, worst: String) {
        guard let scroll = find(NSScrollView.self, in: host) else { return ("none", "none") }
        return measure(count) { index in
            scroll.contentView.scroll(to: CGPoint(x: 0, y: CGFloat(index) * 90))
            scroll.reflectScrolledClipView(scroll.contentView)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
    }

    func typeKeys(_ count: Int) -> (middle: String, worst: String) {
        guard let text = find(PageTextView.self, in: host) else { return ("none", "none") }
        return measure(count) { index in
            text.insertText(index % 6 == 5 ? " " : "a", replacementRange: text.selectedRange())
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
    }
}

private extension String {
    /// Each letter as a key press.
    var typed: [(code: UInt16, words: String)] { map { (0, String($0)) } }
}
