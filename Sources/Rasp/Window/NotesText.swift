import Foundation
import PillCore
import Press
import SwiftUI

/// The `[[line:<uuid>]]` marks AI leaves so each line can be traced to the moment it was said. Never shown.
enum NoteMarks {
    static func strip(_ text: String) -> (text: String, lines: [UUID]) {
        guard text.contains("[[") else { return (text, []) }
        var lines: [UUID] = []
        for match in text.matches(of: /\[\[line:([0-9A-Fa-f\-]{36})\]\]/) {
            if let id = UUID(uuidString: String(match.1)), !lines.contains(id) { lines.append(id) }
        }
        // Marks with a bad id go too, and so does one that's still being written.
        let plain = text.replacing(/[ \t]*\[\[line:[^\]\n]*\]\]/, with: "").replacing(/[ \t]*\[\[[a-z:0-9A-Fa-f\-]*\]?$/, with: "")
        return (plain, lines)
    }
}

/// One line of notes, ready to draw.
struct NoteLine: Identifiable, Equatable {
    enum Kind: Equatable {
        case heading(Int), bullet(Int), numbered(String, Int), task(Bool, Int), paragraph
        /// It starts with a sign, so its words are set in.
        var isListed: Bool {
            switch self {
            case .bullet, .numbered, .task: true
            case .heading, .paragraph: false
            }
        }
        var depth: Int {
            switch self {
            case .bullet(let depth), .numbered(_, let depth), .task(_, let depth): depth
            case .heading, .paragraph: 0
            }
        }
    }

    var id: Int
    var kind: Kind
    /// Without marks or Markdown signs.
    var plain: String
    var text: AttributedString
    /// How many characters at the start the person typed. All of them for a line that's wholly theirs.
    var typed: Int
    var sources: [UUID]
    /// A blank line came before it.
    var startsGroup: Bool

    var isTyped: Bool { typed >= plain.count }

    var role: TextRole {
        switch kind {
        case .heading(1), .heading(2): .heading
        case .heading: TextRole(size: 15, weight: .semibold, leading: 0.3)
        default: .reading
        }
    }
}

struct NotePage: Equatable {
    var lines: [NoteLine] = []
    /// What the person typed that hasn't found its place yet, while the notes are still being written.
    var waiting: [NoteLine] = []
    var hasTyped = false, hasWritten = false, hasSources = false

    init() {}

    /// `jotted` decides authorship: words that were typed are the person's wherever the AI placed them.
    /// `isGrowing` while more is on its way, when the last line stops anywhere.
    init(notes: String, jotted: String, isGrowing: Bool = false) {
        let jots = jotted.split(separator: "\n").map { Self.read(String($0)) }.filter { !$0.body.isEmpty }
        let typed = jots.map(\.body)
        var placed: Set<String> = []
        let exact = Set(typed.map(Self.key))
        // Longest first, so the fullest match wins.
        let openings = typed.filter { $0.count > 3 }.sorted { $0.count > $1.count }
        var isAfterBlank = false
        let raws = notes.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, raw) in raws.enumerated() {
            let isLast = isGrowing && index == raws.count - 1
            let (stripped, sources) = NoteMarks.strip(isLast ? Self.closed(String(raw)) : String(raw))
            let (kind, body) = Self.read(stripped)
            // Only signs, such as a rule, or a heading that has no words yet.
            guard !body.allSatisfy({ "-#*[] ".contains($0) }) else { isAfterBlank = true; continue }
            // A line still being written wraps where it falls. Holding its last words together would make them jump about.
            let whole = isLast ? body.unitsKept : body.settled
            let text = (try? AttributedString(markdown: whole, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(whole)
            let plain = String(text.characters)
            var mine = 0
            if exact.contains(Self.key(body)) {
                mine = plain.count
                placed.insert(Self.key(body))
            } else if isLast, plain.count > 3, typed.contains(where: { $0.lowercased().hasPrefix(plain.spaced.lowercased()) }) {
                mine = plain.count
            } else if let opening = openings.first(where: { plain.count > $0.count && plain.spaced.lowercased().hasPrefix($0.lowercased()) }) {
                mine = opening.count
                placed.insert(Self.key(opening))
            }
            lines.append(NoteLine(id: lines.count, kind: kind, plain: plain, text: text, typed: mine, sources: sources, startsGroup: isAfterBlank))
            isAfterBlank = false
            if mine > 0 { hasTyped = true }
            var isHeading = false
            if case .heading = kind { isHeading = true }
            if mine < plain.count, !isHeading { hasWritten = true }
            if !sources.isEmpty { hasSources = true }
        }
        guard isGrowing else { return }
        for (kind, body) in jots where !placed.contains(Self.key(body)) {
            waiting.append(NoteLine(id: waiting.count, kind: kind, plain: body, text: AttributedString(body.settled), typed: body.count, sources: [], startsGroup: false))
        }
    }

    /// The end of a line that's still arriving, without signs that have opened and not closed.
    private static func closed(_ raw: String) -> String {
        var raw = raw.replacing(/[ \t]*\[$/, with: "").replacing(/(\S)[ \t]+\*{1,2}$/) { String($0.1) }
        if raw.ranges(of: "**").count % 2 == 1, let open = raw.range(of: "**", options: .backwards) { raw.removeSubrange(open) }
        return raw
    }

    private static func key(_ body: String) -> String {
        body.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: CharacterSet(charactersIn: " .,;:\t")).lowercased()
    }

    /// The Markdown sign at the start of a line, and what follows it.
    static func read(_ raw: String) -> (kind: NoteLine.Kind, body: String) {
        let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
        let depth = min(indent / 2, 4)
        let line = raw.trimmingCharacters(in: .whitespaces)
        if let match = line.prefixMatch(of: /(#{1,6})\s+/) { return (.heading(match.1.count), String(line[match.range.upperBound...])) }
        if let match = line.prefixMatch(of: /[-*•]\s+\[([ xX])\]\s*/) { return (.task(match.1 != " ", depth), String(line[match.range.upperBound...])) }
        if let match = line.prefixMatch(of: /[-*•]\s+/) { return (.bullet(depth), String(line[match.range.upperBound...])) }
        if let match = line.prefixMatch(of: /(\d{1,3})[.)]\s+/) { return (.numbered(String(match.1), depth), String(line[match.range.upperBound...])) }
        return (.paragraph, line)
    }
}

/// One line on the page. What the person typed is in full ink; what AI wrote is a step quieter.
struct NoteLineView: View {
    let line: NoteLine
    /// The clock on the moment it came from, such as "12:41".
    var moment: String?
    var isLit = false
    @Environment(\.textScale) private var scale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            NoteSign(line: line)
            Text(styled)
                .type(line.role)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Always there, so showing the time never moves the words.
            Text(moment ?? "").type(.clock).foregroundStyle(Palette.dim)
                .frame(width: 60 * scale, alignment: .trailing)
                .opacity(isLit ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.leading, CGFloat(line.kind.depth) * 22 * scale)
        .padding(.vertical, 4.5)
        .background(isLit ? Shade.hover : .clear, in: RowShape.line)
    }

    private var styled: AttributedString {
        var text = line.text
        text.foregroundColor = Shade.written
        if line.typed > 0 {
            let end = text.index(text.startIndex, offsetByCharacters: min(line.typed, text.characters.count))
            text[text.startIndex ..< end].foregroundColor = Palette.ink
        }
        for run in text.runs where run.link != nil {
            text[run.range].underlineStyle = .single
        }
        if case .heading = line.kind, line.typed == 0 { text.foregroundColor = Shade.written }
        return text
    }
}

/// What a line starts with: a dot, a number or a box.
struct NoteSign: View {
    let line: NoteLine
    @Environment(\.textScale) private var scale

    private var tone: Color { line.typed > 0 ? Palette.ink : Shade.written }

    @ViewBuilder var body: some View {
        switch line.kind {
        case .bullet:
            Circle().fill(tone).frame(width: 4, height: 4).padding(.leading, 5)
                .frame(width: 22 * scale, alignment: .leading)
                .alignmentGuide(.firstTextBaseline) { [scale] in $0[.bottom] + 3.5 * scale }
                .accessibilityHidden(true)
        case .numbered(let number, _):
            Text(number).type(.reading).foregroundStyle(tone).frame(minWidth: 22 * scale, alignment: .leading)
        case .task(let isDone, _):
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle").font(.system(size: 13 * scale)).foregroundStyle(tone).frame(width: 22 * scale, alignment: .leading)
                .accessibilityLabel(isDone ? "Done" : "To do")
        case .heading, .paragraph: EmptyView()
        }
    }
}
