import Press
import SwiftUI

/// Press, sized for a Mac: the same paper, ink and springs with pointer-sized controls. Press's own controls are built
/// for thumbs, so these belong there as its Mac set once a second app needs them.

extension EnvironmentValues {
    @Entry var textScale: CGFloat = 1
    /// Buttons one above the other, where words without an edge line up with everything else.
    @Entry var hasStackedButtons = false
    /// True when the window is too narrow for the roomy sizes.
    @Entry var isCompact = false
    /// True when the window is too short to give a whole line to anything but the work.
    @Entry var isShort = false
}

enum Shade {
    /// Nothing to see, but still there for the keyboard to reach. At zero, macOS may pass a button by.
    static let unseen = 0.001
    /// Between ink and dim, for reading at length: what AI wrote, and other people's words. 7:1 on paper.
    static let written = Color(red: 0.627, green: 0.612, blue: 0.584)
    /// How strong a word is while it may still change. Still 4.5:1 on paper in either voice.
    static let coming = 0.72
    static let hover = Palette.ink.opacity(0.05)
    static let chosen = Palette.ink.opacity(0.085)
    /// The pressed-in edge of a control that isn't the one thing to do.
    static let edge = Palette.ink.opacity(0.16)
}

enum Measure {
    /// The widest a page's column gets. About 75 characters of body text.
    static let column: CGFloat = 660
    /// Clock times sit in the same place on every list.
    static let clock: CGFloat = 78
    static let strip: CGFloat = 52
    /// Narrower than this, the transcript opens over the page instead of beside it.
    static let roomy: CGFloat = 1040
    /// Shorter than this, a meeting being recorded keeps its name in the strip.
    static let tall: CGFloat = 620
    /// How far a row's highlight reaches past its words, so the words stay on the column's edge.
    nonisolated static let bleed: CGFloat = 12
}

struct TextRole {
    var size: CGFloat
    var weight: Font.Weight = .regular
    /// In ems. Large text closes up, small text opens.
    var tracking: CGFloat = 0
    /// Extra space between lines, in ems.
    var leading: CGFloat = 0
    var isMono = false

    /// The one sentence a screen exists to say.
    static let hero = TextRole(size: 42, weight: .medium, tracking: -0.026, leading: 0.02)
    static let heroCompact = TextRole(size: 32, weight: .medium, tracking: -0.022, leading: 0.03)
    static let title = TextRole(size: 28, weight: .semibold, tracking: -0.02, leading: 0.04)
    /// A setting said as a sentence.
    static let sentence = TextRole(size: 22, weight: .medium, tracking: -0.014, leading: 0.12)
    static let heading = TextRole(size: 16, weight: .semibold, tracking: -0.006, leading: 0.2)
    /// Notes, and anything read for more than a line.
    static let reading = TextRole(size: 15, leading: 0.34)
    static let name = TextRole(size: 14, weight: .medium, leading: 0.25)
    static let body = TextRole(size: 14, leading: 0.32)
    static let small = TextRole(size: 13, leading: 0.28)
    static let label = TextRole(size: 12, weight: .medium, tracking: 0.004, leading: 0.25)
    static let action = TextRole(size: 13, weight: .medium)
    /// Clock times only.
    static let clock = TextRole(size: 11.5, weight: .medium, isMono: true)
    static let elapsed = TextRole(size: 14, weight: .medium, isMono: true)

    func font(_ scale: CGFloat) -> Font {
        .system(size: size * scale, weight: weight, design: isMono ? .monospaced : .default)
    }
}

private struct RoleModifier: ViewModifier {
    let role: TextRole
    @Environment(\.textScale) private var scale

    func body(content: Content) -> some View {
        content.font(role.font(scale)).tracking(role.tracking * role.size * scale).lineSpacing(role.leading * role.size * scale)
    }
}

/// Bars are glanced at and headlines are large already. In a small window they stop growing before they crowd out the
/// words you're reading or typing, which keep the size you chose.
private struct Held: ViewModifier {
    @Environment(\.textScale) private var scale
    @Environment(\.isCompact) private var isCompact

    func body(content: Content) -> some View { content.environment(\.textScale, isCompact ? min(scale, 1.25) : scale) }
}

extension View {
    func held() -> some View { modifier(Held()) }

    func type(_ role: TextRole) -> some View { modifier(RoleModifier(role: role)) }

    /// Lines of even length, so no word is left alone on the last one.
    func balanced() -> some View { Balanced { fixedSize(horizontal: false, vertical: true) } }
}

/// Gives text the narrowest width that doesn't add a line.
struct Balanced: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        // Text with a line limit can't be measured this way: it cuts itself short instead of growing.
        guard let room = proposal.width, room.isFinite, room > 0 else { return text.sizeThatFits(proposal) }
        let full = text.sizeThatFits(.init(width: room, height: nil))
        var low = full.width * 0.5, high = full.width
        // One line can't be improved, and more than four is a paragraph.
        let line = text.sizeThatFits(.unspecified).height
        guard full.height > line * 1.4, full.height < line * 4.8 else { return full }
        for _ in 0 ..< 8 {
            let middle = (low + high) / 2
            if text.sizeThatFits(.init(width: middle, height: nil)).height > full.height + 1 { low = middle } else { high = middle }
        }
        return CGSize(width: ceil(high), height: full.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: bounds.height))
    }
}

// MARK: Buttons

/// A ring that only shows for the keyboard. Drawn outside the control so nothing moves. For use inside a control's style,
/// where "is focused" means the control itself.
private struct FocusRing<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View { content.focusEffectDisabled().ring(shape, isShown: isFocused) }
}

/// The same ring, put on a control from the outside, such as a menu that has no style of its own to draw in.
private struct OuterFocusRing<S: InsettableShape>: ViewModifier {
    let shape: S
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View { content.focused($isFocused).focusEffectDisabled().ring(shape, isShown: isFocused) }
}

private extension View {
    func ring(_ shape: some InsettableShape, isShown: Bool) -> some View {
        overlay { if isShown { shape.inset(by: -3).stroke(Palette.platinum, lineWidth: 2).allowsHitTesting(false).accessibilityHidden(true) } }
    }
}

extension View {
    /// A hairline just inside a shape.
    func edge(_ shape: some InsettableShape, _ color: Color, width: CGFloat = 1) -> some View {
        overlay { shape.inset(by: width / 2).stroke(color, lineWidth: width).allowsHitTesting(false).accessibilityHidden(true) }
    }

    func focusRing(_ shape: some InsettableShape) -> some View { modifier(FocusRing(shape: shape)) }
    func outerFocusRing(_ shape: some InsettableShape) -> some View { modifier(OuterFocusRing(shape: shape)) }
}

/// The one thing to do on a screen: a bone capsule, the pill turned inside out. One per screen.
struct BoneStyle: ButtonStyle {
    var isSmall = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isSmall: isSmall) }

    private struct Face: View {
        let configuration: Configuration
        let isSmall: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.textScale) private var scale
        @State private var isOver = false

        var body: some View {
            configuration.label
                .type(isSmall ? .action : TextRole(size: 14, weight: .semibold))
                .lineLimit(1).fixedSize()
                .foregroundStyle(isEnabled ? Palette.paper : Palette.dim)
                .padding(.horizontal, isSmall ? 14 : 20)
                .frame(height: (isSmall ? 30 : 40) * scale)
                .background(isEnabled ? (isOver ? Color(red: 0.97, green: 0.957, blue: 0.925) : Palette.ink) : Palette.card, in: Capsule(style: .circular))
                .edge(Capsule(style: .circular), isEnabled ? .clear : Palette.rule)
                .pressed(configuration.isPressed)
                .contentShape(Capsule(style: .circular))
                .focusRing(Capsule(style: .circular))
                .onHover { isOver = $0 }
        }
    }
}

/// Everything else you can do. Words with an edge, or words alone.
struct PlainStyle: ButtonStyle {
    enum Dress { case edged, bare, icon, quiet }
    var dress: Dress = .edged

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, dress: dress) }

    private struct Face: View {
        let configuration: Configuration
        let dress: Dress
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.textScale) private var scale
        @Environment(\.hasStackedButtons) private var isStacked
        @State private var isOver = false

        var body: some View {
            configuration.label
                .type(dress == .quiet ? .small : .action)
                .lineLimit(1).fixedSize()
                .foregroundStyle(isEnabled ? ((dress == .icon || dress == .quiet) && !isOver ? Palette.dim : Palette.ink) : Palette.quiet)
                .padding(.horizontal, dress == .edged ? 14 : dress == .icon ? 0 : 10)
                .frame(minWidth: 30 * scale).frame(height: 30 * scale)
                // A smallest width alone lets a crowded row squeeze the capsule tighter than its words.
                .fixedSize()
                .background(isOver && isEnabled ? Shade.chosen : .clear, in: Capsule(style: .circular))
                .edge(Capsule(style: .circular), dress == .edged ? Shade.edge : .clear)
                .pressed(configuration.isPressed)
                .contentShape(Capsule(style: .circular))
                .focusRing(Capsule(style: .circular))
                .onHover { isOver = $0 }
                .padding(.leading, isStacked && dress == .bare ? -10 : 0)
        }
    }
}

/// The same two buttons on a bone surface: the one thing to do is filled, everything else has an edge.
struct OnBoneStyle: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isMain: isMain) }

    private struct Face: View {
        let configuration: Configuration
        let isMain: Bool
        @Environment(\.textScale) private var scale
        @State private var isOver = false

        var body: some View {
            configuration.label.type(.action).lineLimit(1).fixedSize()
                .foregroundStyle(isMain ? Palette.ink : Palette.paper)
                .padding(.horizontal, 14).frame(height: 30 * scale)
                .background(isMain ? Palette.paper : isOver ? Palette.paper.opacity(0.1) : .clear, in: Capsule(style: .circular))
                .edge(Capsule(style: .circular), isMain ? .clear : Palette.paper.opacity(0.5))
                .pressed(configuration.isPressed)
                .contentShape(Capsule(style: .circular))
                .focusRing(Capsule(style: .circular))
                .onHover { isOver = $0 }
        }
    }
}

extension ButtonStyle where Self == OnBoneStyle {
    static var onBone: OnBoneStyle { OnBoneStyle() }
    static var mainOnBone: OnBoneStyle { OnBoneStyle(isMain: true) }
}

extension ButtonStyle where Self == BoneStyle {
    static var bone: BoneStyle { BoneStyle() }
    static var smallBone: BoneStyle { BoneStyle(isSmall: true) }
}

extension ButtonStyle where Self == PlainStyle {
    static var edged: PlainStyle { PlainStyle(dress: .edged) }
    static var bare: PlainStyle { PlainStyle(dress: .bare) }
    static var icon: PlainStyle { PlainStyle(dress: .icon) }
    /// Something you'll want now and then, sitting among small words.
    static var quiet: PlainStyle { PlainStyle(dress: .quiet) }
}

extension View {
    /// Press's touch-down: down fast, back a little slower, from wherever it is.
    fileprivate func pressed(_ isPressed: Bool) -> some View {
        scaleEffect(isPressed ? 0.97 : 1).animation(.easeOut(duration: isPressed ? 0.1 : 0.16), value: isPressed)
    }
}

/// A row's highlight, which reaches past the words so they stay on the column's edge.
nonisolated struct RowShape: InsettableShape {
    var by: CGFloat = 0
    var bleed = Measure.bleed, corner: CGFloat = 10
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect.insetBy(dx: by - bleed, dy: by), cornerRadius: max(0, corner - by), style: .continuous)
    }
    func inset(by amount: CGFloat) -> RowShape { RowShape(by: by + amount, bleed: bleed, corner: corner) }
    /// A line of notes: tighter, because they sit closer together.
    static let line = RowShape(bleed: 10, corner: 8)
}

/// A row you can click.
struct RowStyle: ButtonStyle {
    var isChosen = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isChosen: isChosen) }

    private struct Face: View {
        let configuration: Configuration
        let isChosen: Bool
        @State private var isOver = false

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .background(configuration.isPressed || isChosen ? Shade.chosen : isOver ? Shade.hover : .clear, in: RowShape())
                .focusRing(RowShape(by: 3))
                .onHover { isOver = $0 }
                .environment(\.isRowActive, isOver || isChosen)
        }
    }
}

extension EnvironmentValues {
    /// True while the pointer or the keyboard is on the enclosing row.
    @Entry var isRowActive = false
}

/// Press's switch at pointer size, in the same materials.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .center, spacing: 24) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule(style: .circular).fill(configuration.isOn ? Palette.steel : Palette.paper)
                        .edge(Capsule(style: .circular), configuration.isOn ? .clear : Palette.quiet, width: 1.5)
                        .frame(width: 36, height: 22)
                    Circle().fill(configuration.isOn ? .white : Palette.ink).frame(width: 14, height: 14).padding(4)
                }
                .focusRing(Capsule(style: .circular))
                .animation(Motion.tick, value: configuration.isOn)
                .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

// MARK: Words and what to do about them

/// Words, with their buttons at the far end. When there isn't room for both, the buttons go under the words, so larger
/// text wraps instead of being cut.
struct Beside<Words: View, Buttons: View>: View {
    /// How narrow the words may get before the buttons move, at the usual text size.
    var least: CGFloat = 230
    var below: Alignment = .trailing
    @ViewBuilder var words: Words
    @ViewBuilder var buttons: Buttons
    @Environment(\.textScale) private var scale

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                words.frame(idealWidth: least * scale, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) { buttons }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                words.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) { buttons }.fixedSize().frame(maxWidth: .infinity, alignment: below)
            }
        }
    }
}

/// A name and what to know about it, the way every dock and card says things.
struct TwoLines: View {
    let first: String
    var then: String?
    /// Cut to one line, for quoting something that can be any length.
    var isQuote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(first).type(.name).foregroundStyle(Palette.ink)
            if let then, !then.isEmpty { Text(isQuote ? then : then.settled).type(.small).foregroundStyle(Palette.dim).lineLimit(isQuote ? 1 : nil) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// A button that waits for the pointer. The keyboard finds it too, and it shows itself then.
struct Tucked: ViewModifier {
    let isShown: Bool, isSpoken: Bool
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.focused($isFocused).opacity(isShown || isFocused ? 1 : Shade.unseen).accessibilityHidden(!isShown && !isFocused && !isSpoken)
    }
}

extension View {
    /// Out of sight until the pointer is on its row or the keyboard is on it. VoiceOver skips it too, unless the row has no action of its own for this.
    func tucked(unless isShown: Bool, isSpoken: Bool = false) -> some View { modifier(Tucked(isShown: isShown, isSpoken: isSpoken)) }
}

// MARK: Pages

/// Every list-like screen: one centred column that starts in the same place, scrolling under a strip of paper.
struct PageColumn<Content: View>: View {
    var bottom: CGFloat = 72
    @ViewBuilder var content: Content
    @Environment(\.isCompact) private var isCompact

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: Measure.column, alignment: .leading)
                .padding(.horizontal, isCompact ? 32 : 48)
                .frame(maxWidth: .infinity)
                .padding(.top, isCompact ? 20 : 40)
        }
        // A margin, not padding, so whatever is brought into view stops above the dock.
        .contentMargins(.bottom, bottom, for: .scrollContent)
        .underStrip()
    }
}

/// Fades words into the surface behind them where they scroll away, instead of cutting them.
struct EdgeFade: View {
    let surface: Color, edge: Edge
    /// How far the fade reaches from its edge.
    var height: CGFloat = 18

    var body: some View {
        let isUpright = edge == .top || edge == .bottom
        let (start, end): (UnitPoint, UnitPoint) = switch edge {
        case .top: (.top, .bottom)
        case .bottom: (.bottom, .top)
        case .leading: (.leading, .trailing)
        case .trailing: (.trailing, .leading)
        }
        LinearGradient(colors: [surface, surface.opacity(0)], startPoint: start, endPoint: end)
            .frame(width: isUpright ? nil : height, height: isUpright ? height : nil).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Something on its way. It only says so once it's taken long enough to wonder about, so a quick start never flashes.
struct Waiting: View {
    let words: String
    init(_ words: String) { self.words = words }
    @State private var isSlow = false

    var body: some View {
        Text(words).type(.body).foregroundStyle(Palette.dim).opacity(isSlow ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(400))
                isSlow = true
            }
    }
}

extension View {
    /// Starts a scrolling page below the window's own controls, and fades what scrolls away instead of cutting it.
    func underStrip() -> some View {
        scrollEdgeEffectHidden()
            .overlay(alignment: .top) { EdgeFade(surface: Palette.paper, edge: .top) }
            .padding(.top, Measure.strip)
    }
}

struct PageTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).type(.title).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
    }
}

struct SectionName: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).type(.label).foregroundStyle(Palette.dim).accessibilityAddTraits(.isHeader)
    }
}

/// What a list says when there's nothing in it: what will be here, and how it gets here.
struct EmptyNote: View {
    let first: String, then: String
    @Environment(\.isCompact) private var isCompact

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(first).type(.sentence).foregroundStyle(Palette.ink).balanced()
            Text(then).type(.body).foregroundStyle(Palette.dim).frame(maxWidth: 460, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A field whose hint is a real grey. The system draws its own prompt, and draws it as bright as an answer.
struct HintedField: View {
    let hint: String
    @Binding var text: String
    var role: TextRole = .body
    var ink = Palette.ink
    var isSecret = false
    var label: String?
    /// Goes on to more lines instead of hiding what doesn't fit. Return still means done.
    var wraps = false

    var body: some View {
        ZStack(alignment: .leading) {
            if text.isEmpty { Text(hint).type(role).foregroundStyle(Palette.dim).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            Group {
                if isSecret { SecureField("", text: $text) } else { TextField("", text: $text, axis: wraps ? .vertical : .horizontal).lineLimit(wraps ? 6 : 1) }
            }
            .textFieldStyle(.plain).type(role).foregroundStyle(ink).tint(Palette.platinum)
            .focusEffectDisabled()
            .accessibilityLabel(label ?? hint)
        }
    }
}

/// A single-line field on paper, for typing one thing.
struct BoxedField: ViewModifier {
    var isFocused: Bool
    @Environment(\.textScale) private var scale

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .frame(height: 38 * scale)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .edge(RoundedRectangle(cornerRadius: 12, style: .continuous), isFocused ? Palette.dim : Palette.rule)
    }
}

// MARK: Sound and waiting

/// A voice as it's heard: the pill's bars, for one side. Still when there's nothing to show.
struct VoiceBars: View {
    enum Showing { case voice(WindowModel.Side), working, still }
    let showing: Showing
    var ink = Palette.ink
    var count = 5
    @Environment(WindowModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let width: CGFloat = 2.5, gap: CGFloat = 2.5, low: CGFloat = 3, high: CGFloat = 16

    private var isMoving: Bool {
        switch showing {
        case .voice: true
        case .working: !reduceMotion
        case .still: false
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isMoving)) { time in
            let clock = time.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                for index in 0 ..< count {
                    let distance = abs(index - count / 2)
                    var height = low, strength = 0.5
                    switch showing {
                    case .voice(let side):
                        let level = min(max(model.loudness(side, distance * 3), 0), 1)
                        height += (high - low) * level * (1 - 0.16 * CGFloat(distance))
                        strength = 1
                    case .working:
                        let phase = clock * 1.5 - Double(index) / Double(count)
                        strength = isMoving ? 0.25 + 0.75 * pow(max(0, sin(phase * 2 * .pi)), 2) : 0.6
                    case .still: break
                    }
                    let bar = CGRect(x: CGFloat(index) * (width + gap), y: (size.height - height) / 2, width: width, height: height)
                    context.fill(Path(roundedRect: bar, cornerRadius: width / 2), with: .color(ink.opacity(strength)))
                }
            }
        }
        .frame(width: CGFloat(count) * width + CGFloat(count - 1) * gap, height: high)
        .accessibilityHidden(true)
    }
}

/// How far along something is: a solid line that fills.
struct ProgressLine: View {
    let done: Double
    var body: some View {
        GeometryReader { space in
            Capsule(style: .circular).fill(Palette.faint)
                .overlay(alignment: .leading) {
                    Capsule(style: .circular).fill(Palette.ink).frame(width: max(4, space.size.width * min(max(done, 0), 1)))
                }
        }
        .frame(height: 4)
        .animation(Motion.room, value: done)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(done * 100)) percent")
    }
}
