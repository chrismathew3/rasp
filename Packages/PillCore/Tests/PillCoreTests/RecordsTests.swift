import PillCore
import Testing

@Suite struct MeetingNameTests {
    @Test(arguments: [("", "Untitled meeting"), (" \n\t", "Untitled meeting"), ("Tea", "Tea"), (" Tea ", " Tea ")])
    func `a blank title is never shown as nothing`(title: String, name: String) {
        let meeting = Meeting(title: title)
        #expect(meeting.name == name)
        #expect(meeting.title == title)
    }

    @Test(arguments: [
        (nil, "", nil), ("", "", nil), (" \n", " ", nil),
        ("## Decided", "- frost", "## Decided"), (nil, "- frost", "- frost"), (" ", "- frost", "- frost"),
    ] as [(String?, String, String?)])
    func `written is the notes, then what was typed, then nothing`(notes: String?, jotted: String, written: String?) {
        #expect(Meeting(title: "Tea", jotted: jotted, notes: notes).written == written)
    }
}
