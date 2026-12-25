import Foundation
import PillCore
import Testing
@testable import Meetings

@Suite struct CalendarTests {
    private let nine = Date(timeIntervalSince1970: 1_800_000_000)
    private func entry(_ uid: String = "a", _ title: String = "Planning", minutes: Double = 0, link: String? = nil, guests: [Entry.Guest] = [], calendar: String = "Work") -> Entry {
        Entry(uid: uid, title: title, start: nine.addingTimeInterval(minutes * 60), end: nine.addingTimeInterval(minutes * 60 + 1800), url: link, guests: guests, calendar: calendar, account: "Google")
    }

    @Test func `Google is told apart from iCloud and Exchange`() {
        let accounts = CalendarAccount.accounts([
            ("iCloud", true, ["Home"]), ("sam@pell-lane.example", true, ["Work", "Holidays"]), ("Office", false, ["Calendar"]),
            // Signed in, but with Calendars switched off or not here yet.
            ("late@pell-lane.example", true, []),
        ])
        #expect(accounts == [.init(name: "iCloud", kind: .other, calendars: ["Home"]), .init(name: "Office", kind: .other, calendars: ["Calendar"]),
                             .init(name: "sam@pell-lane.example", kind: .google, calendars: ["Holidays", "Work"])])
    }

    @Test(arguments: [
        ("https://meet.google.com/abc-defg-hij", "https://meet.google.com/abc-defg-hij"),
        ("Join: meet.google.com/abc-defg-hij.", "https://meet.google.com/abc-defg-hij"),
        ("Help https://support.google.com/a/users/answer/9282720\nJoin https://acme.zoom.us/j/123456789?pwd=abc&amp;uname=x", "https://acme.zoom.us/j/123456789?pwd=abc&uname=x"),
        ("<a href=\"https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=1\">Join</a>", "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=1"),
        ("https://nam02.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fmeet%2F2345&data=05", "https://teams.microsoft.com/meet/2345"),
        ("https://www.google.com/url?q=https://us02web.zoom.us/j/99&sa=D", "https://us02web.zoom.us/j/99"),
        ("(https://acme.webex.com/acme/j.php?MTID=m1)", "https://acme.webex.com/acme/j.php?MTID=m1"),
        ("https://acme.webex.com/meet/someone", "https://acme.webex.com/meet/someone"),
        ("https://whereby.com/room", "https://whereby.com/room"),
    ])
    func `finds the link that joins`(text: String, link: String) {
        #expect(JoinLink.find(in: [text])?.absoluteString == link)
    }

    @Test(arguments: ["Room 4, second floor", "https://zoom.us/u/abcd", "https://evil.example/zoom.us/j/123", "https://zoom.us.evil.example/j/123", "https://notzoom.us/j/1", "https://docs.google.com/document/d/1", "", "3/4 of the team"])
    func `leaves other links alone`(text: String) {
        #expect(JoinLink.find(in: [text]) == nil)
    }

    @Test func `the event's own link wins over ones in the notes`() {
        var one = entry(link: "https://meet.google.com/abc-defg-hij")
        one.notes = "Old link: https://zoom.us/j/1"
        #expect(one.link?.host() == "meet.google.com")
    }

    @Test func `skips all-day, cancelled and declined, soonest first`() {
        var allDay = entry("b"), cancelled = entry("c", "Off")
        allDay.isAllDay = true
        cancelled.isCancelled = true
        let declined = entry("d", "No thanks", guests: [.init(name: "Me", isMe: true, declined: true)])
        let shown = Entry.upcoming([entry("e", "Later", minutes: 60), allDay, cancelled, declined, entry()])
        #expect(shown.map(\.title) == ["Planning", "Later"])
    }

    @Test func `the same meeting on two calendars shows once, with the fuller copy`() {
        let guest = Entry.Guest(name: "Guest One", email: "one@example.com")
        let copies = [entry(calendar: "Home"), entry(link: "https://meet.google.com/abc-defg-hij", guests: [guest])]
        let shown = Entry.upcoming(copies)
        #expect(shown.count == 1)
        #expect(shown.first?.calendar == "Work")
        #expect(shown.first?.people == [Person(name: "Guest One", email: "one@example.com")])
        // Different ids, same title and time: a copy made by hand.
        #expect(Entry.upcoming([entry("x"), entry("y")]).count == 1)
        #expect(Entry.upcoming([entry("x"), entry("y", "Something else")]).count == 2)
    }

    @Test func `declined on one calendar counts, unless another copy says yes`() {
        let no = entry(guests: [.init(isMe: true, declined: true)]), yes = entry(guests: [.init(isMe: true)])
        #expect(Entry.upcoming([no, entry(calendar: "A colleague's")]).isEmpty)
        #expect(Entry.upcoming([no, yes]).count == 1)
    }

    @Test func `people leave out you, your other address, rooms and repeats`() {
        let shown = Entry.upcoming([entry(guests: [
            .init(name: "Me", email: "me@example.com", isMe: true), .init(name: "Also me", email: "Second@example.com"),
            .init(name: "Room 4", email: "room@example.com", isRoom: true), .init(name: "Guest One", email: "one@example.com"),
            .init(name: nil, email: "ONE@example.com"), .init(name: nil, email: "two@example.com"),
        ])], mine: ["second@example.com"])
        #expect(shown.first?.people == [Person(name: "Guest One", email: "one@example.com"), Person(name: "two@example.com", email: "two@example.com")])
    }

    @Test func `each date of a repeating meeting has its own id`() {
        var first = entry(), second = entry(minutes: 7 * 24 * 60)
        first.occurrence = first.start
        second.occurrence = second.start
        #expect(Set(Entry.upcoming([first, second]).map(\.id)).count == 2)
    }
}
