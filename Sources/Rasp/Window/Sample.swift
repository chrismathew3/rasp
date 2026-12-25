import Foundation
import PillCore

/// Made-up data for `--window`. Nobody here exists: they run a small furniture workshop.
enum Sample {
    /// A Thursday morning, always the same one, so two runs can be compared.
    static let now = at(day: 0, 10, 18)

    static func at(day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        let calendar = Calendar.current
        let base = calendar.date(from: DateComponents(year: 2026, month: 3, day: 19))!
        return calendar.date(bySettingHour: hour, minute: minute, second: second, of: calendar.date(byAdding: .day, value: day, to: base)!)!
    }

    static let ines = Person(name: "Ines Calloway"), tomas = Person(name: "Tomas Reyes-Lindqvist"), hana = Person(name: "Hana Whitlock")
    static let dev = Person(name: "Dev Okonjo"), priya = Person(name: "Priya Nandak"), owen = Person(name: "Owen Farrar"), lucia = Person(name: "Lucía Ferro"), noor = Person(name: "Noor Abbasi")

    static func event(_ title: String, _ hour: Int, _ minute: Int, length: Int = 45, day: Int = 0, people: [Person] = [], link: Bool = true) -> Upcoming {
        Upcoming(id: title + "\(hour)", title: title, start: at(day: day, hour, minute), end: at(day: day, hour, minute).addingTimeInterval(Double(length) * 60), people: people,
                 join: link ? URL(string: "https://meet.example/\(hour)\(minute)") : nil, calendar: "Work", account: "studio@pell-lane.example")
    }

    static let upcoming = [
        event("Alder Street kitchen", 10, 30, people: [noor, hana]),
        event("Oak delivery with the yard", 13, 0, length: 20, people: [owen], link: false),
        event("Interview, second bench maker", 14, 30, people: [priya, dev, hana, lucia]),
        event("Shop photos, pick the final twelve", 16, 15, people: [lucia]),
        event("Quarter so far", 9, 30, day: 1, people: [hana]),
        event("Site visit, Alder Street", 11, 0, length: 90, day: 1, people: [noor, tomas], link: false),
        event("Bench talk", 15, 0, day: 1, people: [dev]),
        event("Oak prices with the yard", 9, 0, length: 30, day: 4, people: [owen]),
        event("Insurance renewal", 13, 30, length: 30, day: 4, people: [tomas]),
        event("Lease signing", 10, 0, day: 6, people: [ines, tomas]),
    ]

    // MARK: One meeting, all the way through

    static let leaseID = UUID(uuidString: "6F1D2C3A-0000-4000-8000-000000000001")!
    static func lineID(_ number: Int) -> UUID { UUID(uuidString: String(format: "6F1D2C3A-0000-4000-8000-1%011d", number))! }

    static let leaseLines: [Line] = {
        let ines = Line.Voice.other(number: 1, name: "Ines Calloway"), tomas = Line.Voice.other(number: 2, name: nil), me = Line.Voice.me
        let said: [(Line.Voice, Double, String)] = [
            (ines, 4, "Morning. Can you hear me all right? I'm on the train until eleven."),
            (me, 11, "You're clear. Tomas is here as well."),
            (tomas, 15, "Hi both."),
            (ines, 19, "Good. So I spoke to the landlord yesterday, and the short version is they want to keep you."),
            (ines, 27, "They'll hold the rent where it is until the end of March, but only if we sign for three years instead of two."),
            (me, 41, "Three is longer than I wanted. What happens if we outgrow the place?"),
            (ines, 48, "There's a break clause at eighteen months. You'd give them four months' notice and that's it, no penalty."),
            (tomas, 63, "And the loading bay? We can't take the oak through the front door again."),
            (ines, 70, "The bay is yours from seven to ten every morning. They wouldn't move on afternoons."),
            (me, 79, "Seven to ten works if the yard can deliver early. I'll ask Owen this afternoon."),
            (tomas, 88, "The other thing is power. The new planer needs three-phase and we've only got it on the east wall."),
            (ines, 101, "I raised that. They'll pay for the cable run if we pay the electrician, so call it eighteen hundred on your side."),
            (me, 114, "That's fair. Can we get that in writing before we sign anything?"),
            (ines, 120, "I'll have it added as an appendix. I should have the new draft on Monday."),
            (tomas, 133, "Who's signing, both of you?"),
            (me, 137, "Both of us. I'm away from the twenty-sixth, so it has to be next week."),
            (ines, 146, "Then let's say Wednesday at the latest. I'll send the draft Monday, you read it Tuesday."),
            (me, 155, "Done. One more thing, the insurance. Does the three-year term change it?"),
            (ines, 163, "It shouldn't, but ask them. They like to be told, and it's an easy way for a claim to go wrong later."),
            (tomas, 174, "I can call them. I have to ring them about the van anyway."),
            (ines, 181, "Perfect. I'm about to go into a tunnel, so if I vanish that's why."),
        ]
        return said.enumerated().map { index, entry in
            Line(id: lineID(index), meetingID: leaseID, voice: entry.0, start: entry.1 * 9, end: entry.1 * 9 + 6, text: entry.2)
        }
    }()

    private static func mark(_ numbers: Int...) -> String { numbers.map { " [[line:\(lineID($0).uuidString)]]" }.joined() }

    static let leaseJotted = """
    3 years, not 2
    break clause at 18 months
    ask Owen about early deliveries
    away from the 26th
    """

    static let leaseNotes = """
    ## The offer
    - 3 years, not 2
      - The rent holds at today's rate if the lease is signed before the end of March.\(mark(4))
    - break clause at 18 months
      - Four months' notice, with no penalty.\(mark(6))

    ## The building
    - The loading bay is yours from 7 to 10 every morning. The landlord won't move on afternoons.\(mark(8))
    - The new planer needs three-phase power, which only reaches the east wall today.\(mark(10))
    - The landlord pays for the cable run and you pay the electrician, about $1,800.\(mark(11))

    ## Next
    - ask Owen about early deliveries
    - [ ] Ines sends the new draft on Monday, with the power agreement as an appendix.\(mark(13, 12))
    - [ ] Tomas asks the insurer whether a three-year term changes the cover.\(mark(18, 19))
    - away from the 26th
      - So both signatures are due by Wednesday.\(mark(16, 15))
    """

    /// What Apple Intelligence makes of the same meeting: the lines that mattered, as they were said.
    static let pickedNotes: String = {
        let said = { @MainActor (number: Int) -> String in
            let line = leaseLines[number]
            let who = switch line.voice { case .me: "You"; case .other(_, let name): name.map { String($0.prefix { $0 != " " }) } ?? "Voice 2" }
            return "- \(who): “\(line.text)”\(mark(number))"
        }
        return """
        - 3 years, not 2
          \(said(4))
        - break clause at 18 months
          \(said(6))
        \(said(8))

        ## Power
        \(said(10))
        \(said(11))

        ## Next steps
        - ask Owen about early deliveries
          \(said(9))
        \(said(13))
        \(said(19))

        ## Your other notes
        - away from the 26th
        """
    }()

    static func lease(notes: String? = leaseNotes, jotted: String = leaseJotted, title: String = "Workshop lease", ended: Bool = true) -> Meeting {
        // Still going: it began twelve minutes before now.
        Meeting(id: leaseID, title: title, start: ended ? at(day: 0, 9, 34) : at(day: 0, 10, 6), end: ended ? at(day: 0, 10, 6) : nil, people: [ines, tomas], jotted: jotted, notes: notes, writer: "Claude", templateID: "general")
    }

    /// The same call with only Ines on the other side, so everyone in it has a name. The picture in the README is made of it.
    static let pairLines: [Line] = leaseLines.enumerated().compactMap { index, line in
        var line = line
        switch index {
        case 1: line.text = "You're clear. Go ahead."
        case 2: return nil
        case 7, 10: line.voice = .me
        case 19: (line.voice, line.text) = (.me, "I'll call them. I have to ring them about the van anyway.")
        default: if line.voice != .me { line.voice = .other(number: nil, name: ines.name) }
        }
        return line
    }

    static let pair: Meeting = {
        var meeting = lease(notes: leaseNotes.replacingOccurrences(of: "Tomas asks the insurer", with: "Ask the insurer"))
        meeting.people = [ines]
        return meeting
    }()

    // MARK: Lists

    static let meetings: [Meeting] = {
        let told: [(String, Int, Int, Int, Int, [Person], String?)] = [
            ("Bench maker, first interview", -1, 15, 30, 48, [priya, dev], "- Priya has eleven years on bespoke joinery and wants four days a week."),
            ("Oak prices for the spring", -1, 11, 0, 22, [owen], "- Prime boards go up 6% in April, so the big order goes in this month."),
            ("Shop page, second draft", -2, 16, 45, 35, [lucia, hana], "- The long bench leads the page, and the price sits next to the name."),
            ("Quarter so far", -3, 9, 30, 41, [hana], "- Orders are up on last year, but two large ones slipped into April."),
            ("Van insurance", -3, 8, 45, 9, [], nil),
            ("Finishing room, dust and airflow", -6, 14, 0, 63, [tomas, dev, owen, ines, priya], "- The extractor is undersized for two sanders running together."),
            ("Catalogue photos with Lucía", -7, 10, 15, 28, [lucia], "- Shoot in the workshop on the 2nd, in morning light, with no props."),
            ("School visit, what to show thirty nine-year-olds", -8, 13, 20, 17, [dev], "- Three stations: planing, joints and oiling."),
            ("Accountant", -9, 11, 40, 52, [hana], "- The planer can be written off this year if it's paid for before the 5th."),
        ]
        return [lease()] + told.enumerated().map { index, m in
            Meeting(id: UUID(uuidString: String(format: "7A000000-0000-4000-8000-%012d", index))!, title: m.0, start: at(day: m.1, m.2, m.3),
                    end: at(day: m.1, m.2, m.3).addingTimeInterval(Double(m.4) * 60), people: m.5, notes: m.6, writer: index > 6 ? nil : "Claude", origin: index > 6 ? .wispr : .here)
        }
    }()

    private static let spoken: [(String, String, String?)] = [
        ("Hi Owen, could you deliver before ten from next week? We've lost the loading bay in the afternoons.", "Mail", "hi owen um could you deliver before ten from next week we've lost the loading bay in the in the afternoons"),
        ("Yes, Thursday works.", "Messages", nil),
        ("The drawer fronts are 18 mm, not 20. Please check the cutting list before you start on the second batch.", "Messages", "the drawer fronts are eighteen mil not twenty please check the cutting list before you start on the second batch"),
        ("Move the bench photo above the price, and make the first line of the description shorter. People are reading the first six words and then scrolling, so the first six words have to say what it is, what it's made of and how long it takes. Everything after that can stay as it is for now.", "Notes", nil),
        ("oak side table care instructions", "Safari", nil),
        ("Thanks for coming in yesterday, Priya. We'd both like you to spend a day in the workshop before we decide anything. Would next Tuesday suit you?", "Mail", nil),
        ("Remind me to call the insurer about the van.", "Reminders", nil),
        ("Add a line to the quote for delivery and fitting, 240 dollars, and send it again.", "Mail", nil),
        ("Can you send me the photo of the joint from this morning? The one with the gap.", "Messages", nil),
        ("Fix the total in the footer. It adds the deposit twice when the order has more than one item.", "Terminal", nil),
    ]

    static func dictations(_ count: Int) -> [PillCore.Dictation] {
        var date = at(day: 0, 10, 12), all: [PillCore.Dictation] = []
        all.reserveCapacity(count)
        for index in 0 ..< count {
            let (text, app, heard) = spoken[(index * 7 + index / 10) % spoken.count]
            all.append(PillCore.Dictation(id: UUID(uuidString: String(format: "5B000000-0000-4000-8000-%012d", index))!, date: date, heard: heard ?? text, text: text, app: AppRef(id: app, name: app), seconds: 6))
            date = date.addingTimeInterval(-Double(240 + (index * 7919) % 5400))
            // Back to the evening before once the working day runs out.
            let calendar = Calendar.current
            if calendar.component(.hour, from: date) < 8 || calendar.component(.hour, from: date) > 18 {
                let start = calendar.startOfDay(for: date), day = calendar.component(.hour, from: date) < 8 ? calendar.date(byAdding: .day, value: -1, to: start)! : start
                date = calendar.date(bySettingHour: 17, minute: (index * 13) % 60, second: 0, of: day)!
            }
        }
        return all
    }

    static let terms: [Term] = [
        Term(said: "Calloway", written: "Calloway"), Term(said: "you honour", written: "Yohana"), Term(said: "yo hanna", written: "Yohana"),
        Term(said: "read as Lynn quest", written: "Reyes-Lindqvist"), Term(said: "raise Lindquist", written: "Reyes-Lindqvist"), Term(said: "Nandak", written: "Nandak"),
        Term(said: "pal lane", written: "Pell Lane"), Term(said: "scarf joint", written: "scarf joint"), Term(said: "three phase", written: "three-phase"), Term(said: "hard wax soil", written: "hardwax oil"),
        Term(said: "Lucía", written: "Lucía"), Term(said: "tenon", written: "tenon"),
        Term(kind: .snippet, said: "workshop address", written: "Unit 4, 19 Pell Lane, second gate on the left"),
        Term(kind: .snippet, said: "lead time", written: "Everything is made to order, so please allow six to eight weeks from the day we have your deposit."),
        Term(kind: .snippet, said: "sign off", written: "Thanks, and see you in the workshop."),
    ]

    static let templates = [
        Template(id: "general", name: "General notes", guidance: "Decisions first, then what was discussed, then who does what."),
        Template(id: "interview", name: "Interview", guidance: ""), Template(id: "one", name: "One to one", guidance: ""), Template(id: "call", name: "Sales call", guidance: ""),
    ]

    static let transcribers = [
        WindowModel.Choice(info: EngineInfo(id: "parakeet", name: "Parakeet", detail: "Runs on this Mac.", isLocal: true), readiness: .ready),
        WindowModel.Choice(info: EngineInfo(id: "apple", name: "Apple", detail: "Runs on this Mac.", isLocal: true), readiness: .ready),
    ]
    static func writers(claude: Readiness = .ready) -> [WindowModel.Choice] {
        [
            .init(info: EngineInfo(id: "claude", name: "Claude", detail: "Sent to Anthropic.", isLocal: false), readiness: claude, takesKey: true, sentTo: "Anthropic"),
            .init(info: EngineInfo(id: "gpt", name: "ChatGPT", detail: "Sent to OpenAI.", isLocal: false), readiness: .needs("Add your API key"), takesKey: true, sentTo: "OpenAI"),
            .init(info: EngineInfo(id: "apple-intelligence", name: "Apple Intelligence", detail: "Runs on this Mac.", isLocal: true), readiness: .ready),
            .init(info: EngineInfo(id: "ollama", name: "Ollama", detail: "Runs on this Mac.", isLocal: true), readiness: .needs("Open Ollama first")),
        ]
    }

    static let cleaners: [WindowModel.Choice] = [
        .init(info: EngineInfo(id: "none", name: "No AI", detail: "Your own words, with the ums taken out", isLocal: true), readiness: .ready),
    ] + writers().filter { $0.id != "gpt" }

    /// Not set up on this Mac yet.
    static let claudeCode = WindowModel.Choice(info: EngineInfo(id: "claude-code", name: "Claude Code", detail: "Uses your Claude plan.", isLocal: false), readiness: .needs("Install Claude Code, then sign in to it"), sentTo: "Anthropic")

    static func steps(microphone: WindowModel.Step.State = .todo, keys: WindowModel.Step.State = .todo, speech: WindowModel.Step.State = .todo,
                      callSound: WindowModel.Step.State = .todo, calendar: WindowModel.Step.State = .todo) -> [WindowModel.Step] {
        [.init(kind: .microphone, state: microphone), .init(kind: .keys, state: keys), .init(kind: .speech, state: speech), .init(kind: .callSound, state: callSound), .init(kind: .calendar, state: calendar)]
    }

    static func model() -> WindowModel {
        let model = WindowModel()
        model.now = now
        model.upcoming = upcoming
        model.calendar = .on(accounts: [.init(name: "iCloud", kind: .other, calendars: ["Home"]), .init(name: "studio@pell-lane.example", kind: .google, calendars: ["Holidays in the United Kingdom", "Work"])])
        model.meetings = meetings
        model.dictations = dictations(60)
        model.terms = terms
        model.templates = templates
        model.lines = leaseLines
        model.recordings = [leaseID]
        model.transcribers = transcribers
        model.cleaners = cleaners
        model.writers = writers()
        model.transcriberID = "parakeet"
        model.cleanerID = "apple-intelligence"
        model.noteWriterID = "claude"
        model.loudness = { side, step in
            let base = side == .me ? 0.25 : 0.75
            return min(1, max(0, base + 0.35 * sin(Double(step) * 1.3 + (side == .me ? 0 : 1))))
        }
        // Enough of the real thing for a click in a picture to have its effect.
        model.actions.fixWord = { [weak model] wrong, right, spot in
            guard let model else { return }
            if case .dictation(let id) = spot, let index = model.dictations.firstIndex(where: { $0.id == id }) {
                model.dictations[index].text = model.dictations[index].text.replacingOccurrences(of: wrong, with: right)
            } else {
                for index in model.lines.indices { model.lines[index].text = model.lines[index].text.replacingOccurrences(of: wrong, with: right) }
                model.meetings[0].notes = model.meetings[0].notes?.replacingOccurrences(of: wrong, with: right)
            }
            model.fixed = .init(wrong: wrong, right: right, spot: spot, elsewhere: 3)
        }
        model.actions.deleteDictation = { [weak model] id in
            guard let model, let index = model.dictations.firstIndex(where: { $0.id == id }) else { return }
            model.deletedDictation = model.dictations.remove(at: index)
        }
        model.actions.undoDelete = { [weak model] in
            guard let model, let old = model.deletedDictation else { return }
            model.dictations.insert(old, at: model.dictations.firstIndex { $0.date < old.date } ?? model.dictations.endIndex)
            model.deletedDictation = nil
        }
        model.actions.undoFix = { [weak model] in model?.fixed = nil }
        model.actions.deleteTerm = { [weak model] id in model?.terms.removeAll { $0.id == id } }
        model.actions.save = { [weak model] term in
            guard let model else { return }
            if let index = model.terms.firstIndex(where: { $0.id == term.id }) { model.terms[index] = term } else { model.terms.insert(term, at: 0) }
        }
        return model
    }

    static func search(_ words: String) -> [Hit] {
        [
            Hit(place: .line(meeting: leaseID, line: lineID(6)), title: "Workshop lease", excerpt: "There's a ⟦break clause⟧ at eighteen months. You'd give them four months' notice and that's it, no penalty.", date: at(day: 0, 9, 41)),
            Hit(place: .meeting(leaseID), title: "Workshop lease", excerpt: "3 years, not 2, with a ⟦break clause⟧ at 18 months", date: at(day: 0, 9, 34)),
            Hit(place: .dictation(UUID()), title: "Mail", excerpt: "…happy with the rent, but I'd like the ⟦break clause⟧ to work for both of us before I send it back to…", date: at(day: -1, 17, 22)),
            Hit(place: .line(meeting: UUID(), line: UUID()), title: "Accountant", excerpt: "…if there's a ⟦break clause⟧ you can spread the fit-out over the shorter term, which helps this year…", date: at(day: -9, 11, 58)),
        ]
    }
}
