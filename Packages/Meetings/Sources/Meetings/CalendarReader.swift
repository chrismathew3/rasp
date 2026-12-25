import AppKit
import EventKit
import PillCore

/// Meetings from every calendar set up on this Mac: Google, iCloud, Exchange and the rest.
public actor CalendarReader {
    public enum State: Hashable, Sendable {
        /// Not asked yet.
        case off
        /// Turned down. Only System Settings can change it now.
        case refused
        case on(accounts: [CalendarAccount])
    }

    private var store: EKEventStore?

    public init() {}

    public var state: State {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .on(accounts: accounts())
        case .notDetermined: .off
        default: .refused
        }
    }

    /// Asks for permission the first time, then answers straight away.
    @discardableResult
    public func connect() async -> State {
        if state == .off {
            _ = try? await EKEventStore().requestFullAccessToEvents()
            // A store made before permission stays empty.
            store = nil
        }
        return state
    }

    /// Meetings in a span of time, soonest first. Leaves out all-day, cancelled and declined ones, and shows each once.
    public func upcoming(from start: Date, to end: Date) -> [Upcoming] {
        guard case .on(let accounts) = state, let store = opened() else { return [] }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        return Entry.upcoming(events.map(Entry.init), mine: Set(accounts.map { $0.name.lowercased() }))
    }

    /// Nudges macOS to fetch now, such as while an account is being added.
    public func fetch() { opened()?.refreshSourcesIfNecessary() }

    /// Sends a value whenever anything on the calendar changes.
    public func changes() -> AsyncStream<Void> {
        _ = opened()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { send in
            let task = Task {
                for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in () }) { send.yield() }
            }
            send.onTermination = { _ in task.cancel() }
        }
    }

    /// Opens the place in System Settings where a Google or other account is added to the Mac.
    @MainActor public static func openInternetAccounts() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
    }

    /// Google sends other apps only the calendars ticked on this page of its own.
    @MainActor public static func openGoogleChoices() {
        NSWorkspace.shared.open(URL(string: "https://calendar.google.com/calendar/syncselect")!)
    }

    private func opened() -> EKEventStore? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        if store == nil { store = EKEventStore() }
        return store
    }

    private func accounts() -> [CalendarAccount] {
        CalendarAccount.accounts((opened()?.sources ?? []).filter { $0.sourceType != .birthdays && $0.sourceType != .subscribed }.map {
            ($0.title, $0.sourceType == .calDAV, $0.calendars(for: .event).map(\.title))
        })
    }
}

extension CalendarAccount {
    /// One for each name that has calendars. macOS doesn't say which are Google's, only which speak CalDAV: iCloud, and then nearly always Google.
    static func accounts(_ sources: [(name: String, isCalDAV: Bool, calendars: [String])]) -> [CalendarAccount] {
        Dictionary(grouping: sources.filter { !$0.calendars.isEmpty }, by: { $0.name }).map { name, same in
            CalendarAccount(name: name, kind: name.lowercased() != "icloud" && same.contains { $0.isCalDAV } ? .google : .other,
                            calendars: Set(same.flatMap { $0.calendars }).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// One calendar event as plain values, so the rules below can be tested without a calendar.
struct Entry {
    struct Guest {
        var name: String?
        var email: String?
        var isMe = false
        var isRoom = false
        var declined = false
    }

    var uid: String
    /// Set for one date of a repeating meeting.
    var occurrence: Date?
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    var isCancelled = false
    var url: String?
    var location: String?
    var notes: String?
    var guests: [Guest] = []
    var calendar: String
    var account: String

    static func upcoming(_ entries: [Entry], mine: Set<String> = []) -> [Upcoming] {
        var groups: [[Entry]] = []
        for entry in entries where !entry.isAllDay && !entry.isCancelled {
            if let same = groups.firstIndex(where: { $0[0].isSameMeeting(as: entry) }) { groups[same].append(entry) } else { groups.append([entry]) }
        }
        return groups.compactMap { copies in
            // Declining on one calendar counts, unless another copy says yes.
            let replies = copies.flatMap(\.guests).filter(\.isMe)
            if !replies.isEmpty, replies.allSatisfy(\.declined) { return nil }
            return copies.max { ($0.link != nil ? 1 : 0, $0.guests.count) < ($1.link != nil ? 1 : 0, $1.guests.count) }?.upcoming(mine)
        }
        .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    var link: URL? { JoinLink.find(in: [url, location, notes]) }

    func isSameMeeting(as other: Entry) -> Bool {
        guard start == other.start else { return false }
        return uid == other.uid || (link != nil && link == other.link) || (end == other.end && title.lowercased() == other.title.lowercased())
    }

    private func upcoming(_ mine: Set<String>) -> Upcoming {
        var seen = Set<String>()
        let people = guests.compactMap { guest -> Person? in
            let email = guest.email?.lowercased()
            guard !guest.isMe, !guest.isRoom, !mine.contains(email ?? ""), let name = guest.name ?? guest.email, seen.insert(email ?? name).inserted else { return nil }
            return Person(name: name, email: email)
        }
        let id = occurrence.map { "\(uid)#\(Int($0.timeIntervalSince1970))" } ?? uid
        return Upcoming(id: id, title: title, start: start, end: end, people: people, join: link, calendar: calendar, account: account)
    }
}

extension Entry {
    init(_ event: EKEvent) {
        uid = event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? event.calendarItemIdentifier
        occurrence = event.hasRecurrenceRules || event.isDetached ? event.occurrenceDate : nil
        title = Meeting.name(event.title ?? "")
        start = event.startDate
        end = event.endDate
        isAllDay = event.isAllDay
        isCancelled = event.status == .canceled
        url = event.url?.absoluteString
        location = event.location
        notes = event.notes
        // The organiser isn't always on the guest list.
        guests = ((event.attendees ?? []) + [event.organizer].compactMap(\.self)).map(Guest.init)
        calendar = event.calendar?.title ?? ""
        account = event.calendar?.source?.title ?? ""
    }
}

extension Entry.Guest {
    init(_ person: EKParticipant) {
        name = person.name
        email = person.url.scheme?.lowercased() == "mailto" ? URLComponents(url: person.url, resolvingAgainstBaseURL: false)?.path : nil
        isMe = person.isCurrentUser
        isRoom = person.participantType == .room || person.participantType == .resource || email?.hasSuffix("@resource.calendar.google.com") == true
        declined = person.participantStatus == .declined
    }
}
