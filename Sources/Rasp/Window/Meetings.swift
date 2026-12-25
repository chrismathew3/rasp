import PillCore
import Press
import SwiftUI

struct MeetingsPage: View {
    @Environment(WindowModel.self) private var model
    @State private var doomed: Meeting?
    @State private var covered: CGFloat = 104

    var body: some View {
        DayListPage(items: model.meetings, place: .meetings, date: \.start, bottom: covered,
                    open: { model.actions.openMeeting($0.id) }, delete: { doomed = $0 }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    PageTitle("Meetings")
                    Spacer(minLength: 12)
                    if model.live == nil, !model.meetings.isEmpty {
                        Button("Record now") { model.actions.record(nil) }.buttonStyle(.edged)
                    }
                }
                if model.meetings.isEmpty {
                    if model.isLoading {
                        Waiting("Opening your library").padding(.top, 28)
                    } else {
                        VStack(alignment: .leading, spacing: 26) {
                            EmptyNote(first: "Your first meeting will be here.", then: "Press record when a call starts. You get a transcript as people talk, and notes when it ends. Nobody joins the call.")
                            Button("Record now") { model.actions.record(nil) }.buttonStyle(.bone)
                        }
                        .padding(.top, 28)
                    }
                }
            }
        } row: { meeting, isChosen in
            MeetingRow(meeting: meeting, isLive: model.live?.meetingID == meeting.id, isChosen: isChosen) { doomed = meeting }
        }
        .dock(covering: $covered) {
            if model.meetings.contains(where: { $0.end != nil }) { AskDock(meeting: nil, hint: "Ask across every meeting", pointer: nil) }
        }
        .confirmationDialog("Delete “\(doomed?.name ?? "")”?", isPresented: Binding { doomed != nil } set: { if !$0 { doomed = nil } }, presenting: doomed) { meeting in
            Button("Delete", role: .destructive) { model.actions.delete(.meeting(meeting.id)) }
        } message: { Text(Say.deletes(alsoFromHub: model.isInLife($0.id))) }
    }
}

private struct MeetingRow: View {
    let meeting: Meeting
    let isLive: Bool
    let isChosen: Bool
    let delete: () -> Void
    @Environment(WindowModel.self) private var model
    @Environment(\.textScale) private var scale

    var body: some View {
        Button { model.actions.openMeeting(meeting.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(Say.clock(meeting.start)).type(.clock).foregroundStyle(Palette.dim).frame(width: Measure.clock * scale, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meeting.name).type(.name).foregroundStyle(Palette.ink).lineLimit(1)
                    if !meeting.people.isEmpty {
                        Text(Say.people(meeting.people, atMost: 4)).type(.small).foregroundStyle(Palette.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 16)
                Text(isLive ? "Recording" : meeting.length.map(Say.short) ?? "").type(.small)
                    .foregroundStyle(isLive ? Palette.ink : Palette.dim).fixedSize()
            }
            .padding(.vertical, 10)
        }
        .buttonStyle(RowStyle(isChosen: isChosen))
        .contextMenu {
            Button("Delete", role: .destructive, action: delete)
        }
    }
}
