import Press
import SwiftUI

struct Toast: Identifiable {
    struct Action {
        let label: String
        /// Not what most people should press, so it doesn't look like it.
        var isQuiet = false
        let run: () -> Void
    }
    let id = UUID()
    var title: String
    var detail: String?
    var action: Action?
}

@Observable final class PillModel {
    enum Mode: Equatable { case idle, holding, handsFree, working }
    /// A meeting being recorded shows on the resting pill, so it's never running unseen.
    enum Meeting: Equatable { case none, recording, paused, trouble }
    var mode: Mode = .idle
    var hovering = false
    /// Something that just happened. It goes away by itself.
    var toast: Toast?
    /// Something that stays wrong until it's put right. It waits behind anything newer, and comes back.
    var standing: Toast? { didSet { if standing?.id != oldValue?.id { isHushed = false } } }
    /// The person has read the standing card and closed it. It comes back when they point at the pill.
    var isHushed = false
    /// The person is looking at our own window, which says these things better.
    var appIsInFront = false
    var card: Toast? { toast ?? (mode == .idle && !appIsInFront && (!isHushed || hovering) ? standing : nil) }
    var restsVisible = true
    var meeting: Meeting = .none
    /// How loud the meeting is right now, 0 to 1.
    @ObservationIgnored var meetingLevel: () -> Double = { 0 }

    var start: () -> Void = {}
    var finish: () -> Void = {}
    var cancel: () -> Void = {}
    var dismissToast: () -> Void = {}

    var size: CGSize {
        switch mode {
        case .idle: hovering ? CGSize(width: 64, height: 26) : meeting == .trouble ? CGSize(width: 40, height: 16) : CGSize(width: 40, height: 8)
        case .holding, .working: CGSize(width: 76, height: 30)
        case .handsFree: CGSize(width: 136, height: 38)
        }
    }
}

struct PillView: View {
    static let canvas = CGSize(width: 480, height: 210)
    static let lift: CGFloat = 10

    let model: PillModel
    let meter: Meter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var morph: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.82)
    }

    var body: some View {
        VStack(spacing: 10) {
            if let toast = model.card {
                ToastCard(toast: toast, dismiss: model.dismissToast)
                    .id(toast.id)
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)))
            } else if model.mode == .idle, model.hovering {
                Hint(meeting: model.meeting).transition(.opacity)
            }
            pill
        }
        .padding(.bottom, Self.lift)
        .frame(width: Self.canvas.width, height: Self.canvas.height, alignment: .bottom)
        .animation(morph, value: model.mode)
        .animation(morph, value: model.hovering)
        .animation(morph, value: model.card?.id)
        .animation(morph, value: model.meeting)
        .preferredColorScheme(.dark)
    }

    /// Lit up instead of dark: the recording needs someone.
    private var isAlarm: Bool { model.meeting == .trouble && model.mode == .idle }

    private var words: String {
        switch model.meeting {
        case .none: "Dictation"
        case .recording: "Dictation. A meeting is being recorded"
        case .paused: "Dictation. A meeting recording is paused"
        case .trouble: "Dictation. The meeting recording has a problem"
        }
    }

    private var pill: some View {
        ZStack {
            Capsule().fill(isAlarm ? Palette.ink : Palette.paper)
            Capsule().strokeBorder(Palette.ink.opacity(model.mode == .idle && !model.hovering ? 0.38 : 0.16), lineWidth: 1)
            content.transition(.opacity.animation(.easeOut(duration: 0.1)))
        }
        .frame(width: model.size.width, height: model.size.height)
        .shadow(color: .black.opacity(model.mode == .idle ? 0.18 : 0.32), radius: model.mode == .idle ? 3 : 9, y: model.mode == .idle ? 1 : 3)
        .contentShape(Capsule())
        .onTapGesture { if model.mode == .idle { model.start() } }
        .opacity(model.mode == .idle && !model.restsVisible && !model.hovering && model.meeting == .none ? 0 : 1)
        .accessibilityElement(children: model.mode == .handsFree ? .contain : .ignore)
        .accessibilityLabel(model.mode == .idle ? words + ". Start dictating" : model.mode == .working ? "Writing it down" : "Listening")
        .accessibilityAddTraits(model.mode == .idle ? .isButton : [])
        .accessibilityAction { if model.mode == .idle { model.start() } }
    }

    @ViewBuilder private var content: some View {
        switch model.mode {
        case .idle:
            if model.meeting == .trouble { Image(systemName: "exclamationmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Palette.paper) }
            else if model.hovering { Bars(meter: nil, wave: false) }
            else if model.meeting != .none { MeetingLight(isPaused: model.meeting == .paused, level: model.meetingLevel, isStill: reduceMotion) }
        case .holding:
            Bars(meter: meter, wave: false)
        case .working:
            Bars(meter: nil, wave: !reduceMotion)
        case .handsFree:
            HStack(spacing: 0) {
                RoundButton(symbol: "xmark", label: "Cancel dictation", ground: Palette.faint, mark: Palette.ink, run: model.cancel)
                Spacer(minLength: 0)
                Bars(meter: meter, wave: false)
                Spacer(minLength: 0)
                RoundButton(symbol: "stop.fill", label: "Finish and paste", ground: Palette.ink, mark: Palette.paper, run: model.finish)
            }
            .padding(.horizontal, 5)
        }
    }
}

/// Your voice, rippling out from the middle: the centre bar is now, each step outward is a little earlier.
private struct Bars: View {
    let meter: Meter?
    let wave: Bool
    private static let count = 9, width: CGFloat = 2.5, gap: CGFloat = 2.5, low: CGFloat = 3, high: CGFloat = 18

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: meter == nil && !wave)) { time in
            let clock = time.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let middle = Self.count / 2
                for index in 0 ..< Self.count {
                    let distance = abs(index - middle)
                    var height = Self.low
                    var strength = meter == nil ? 0.55 : 1
                    if let meter {
                        let level = CGFloat(meter.level(stepsAgo: distance * 3))
                        height += (Self.high - Self.low) * level * (1 - 0.11 * CGFloat(distance))
                    } else if wave {
                        let phase = clock * 1.5 - Double(index) / Double(Self.count)
                        strength = 0.25 + 0.75 * pow(max(0, sin(phase * 2 * .pi)), 2)
                    }
                    let x = CGFloat(index) * (Self.width + Self.gap)
                    let bar = CGRect(x: x, y: (size.height - height) / 2, width: Self.width, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: Self.width / 2), with: .color(Palette.ink.opacity(strength)))
                }
            }
        }
        .frame(width: CGFloat(Self.count) * Self.width + CGFloat(Self.count - 1) * Self.gap, height: Self.high)
        .accessibilityHidden(true)
    }
}

/// The resting pill during a meeting: a lit bar that widens from the middle as people talk. Paused, it's only a dash.
private struct MeetingLight: View {
    let isPaused: Bool
    let level: () -> Double
    let isStill: Bool

    var body: some View {
        // Ten frames a second is plenty for something this small that may run all afternoon.
        TimelineView(.animation(minimumInterval: 0.1, paused: isPaused || isStill)) { _ in
            Capsule().fill(Palette.ink.opacity(isPaused ? 0.45 : 1))
                .frame(width: isPaused ? 8 : isStill ? 24 : 12 + 20 * min(1, max(0, level())), height: 3)
        }
        .accessibilityHidden(true)
    }
}

private struct RoundButton: View {
    let symbol: String, label: String
    let ground: Color, mark: Color
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(mark)
                .frame(width: 28, height: 28)
                .background(ground, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(Pressed())
        .accessibilityLabel(label)
    }

    private struct Pressed: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.9 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

private struct Hint: View {
    let meeting: PillModel.Meeting

    var body: some View {
        HStack(spacing: 5) {
            if meeting != .none { Text(meeting == .paused ? "Meeting paused." : meeting == .trouble ? "Recording has a problem." : "Recording a meeting.").foregroundStyle(Palette.ink) }
            Text("Hold")
            Text("fn").fontWeight(.semibold).foregroundStyle(Palette.ink)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Palette.faint, in: RoundedRectangle(cornerRadius: Radius.chip))
            Text(meeting == .none ? "to talk, or click to go hands-free" : "to dictate")
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.ink.opacity(0.8))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Palette.paper, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.ink.opacity(0.14)))
    }
}

private struct ToastCard: View {
    let toast: Toast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(toast.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
                if let detail = toast.detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Palette.dim).lineLimit(3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let action = toast.action {
                Button { action.run() } label: {
                    Text(action.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(action.isQuiet ? Palette.ink : Palette.paper)
                        .fixedSize()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(action.isQuiet ? .clear : Palette.ink, in: Capsule())
                        .overlay(Capsule().strokeBorder(Palette.ink.opacity(action.isQuiet ? 0.24 : 0)))
                }
                .buttonStyle(.plain)
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.dim)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 11)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.ink.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .frame(maxWidth: 436)
    }
}
