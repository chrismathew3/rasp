import AppKit
import Press
import SwiftUI

/// Where you type during a meeting. The text lives in the text view, not in SwiftUI, so a key press never waits for a
/// screen update; changes are handed over a moment after you stop, and always before the page goes away.
struct Editor: NSViewRepresentable {
    let id: UUID
    let text: String
    let hint: String
    let onChange: (String) -> Void
    @Environment(\.textScale) private var scale
    @Environment(\.isCompact) private var isCompact

    func makeCoordinator() -> Keeper { Keeper() }

    func makeNSView(context: Context) -> NSScrollView {
        let view = PageTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = true
        view.isContinuousSpellCheckingEnabled = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.insertionPointColor = NSColor(Palette.platinum)
        view.selectedTextAttributes = [.backgroundColor: NSColor(Palette.ink).withAlphaComponent(0.22), .foregroundColor: NSColor(Palette.ink)]
        view.setAccessibilityLabel("What you type")
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        context.coordinator.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? PageTextView else { return }
        let keeper = context.coordinator
        if keeper.id != id { keeper.flush() }
        keeper.onChange = onChange
        view.hint = hint
        view.sideRoom = isCompact ? 32 : 48
        if view.scale != scale { view.scale = scale; view.restyle() }
        // Text from outside replaces what's here only for another meeting, or when nothing typed is waiting.
        if keeper.id != id || (!keeper.isWaiting && view.string != text && view.window?.firstResponder !== view) {
            keeper.id = id
            view.string = text
            view.undoManager?.removeAllActions()
            view.restyle()
        }
    }

    static func dismantleNSView(_: NSScrollView, coordinator: Keeper) { coordinator.flush() }

    final class Keeper: NSObject, NSTextViewDelegate {
        var id: UUID?
        var onChange: (String) -> Void = { _ in }
        weak var view: PageTextView?
        private(set) var isWaiting = false
        private var handover: Task<Void, Never>?

        func textDidChange(_: Notification) {
            isWaiting = true
            handover?.cancel()
            handover = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { self?.flush() }
            }
        }

        func textDidEndEditing(_: Notification) { flush() }

        func flush() {
            handover?.cancel()
            guard isWaiting, let view else { return }
            isWaiting = false
            onChange(view.string)
        }
    }
}

final class PageTextView: NSTextView {
    var hint = "" { didSet { if hint != oldValue { needsDisplay = true } } }
    var scale: CGFloat = 1
    var sideRoom: CGFloat = 48
    /// Room above the first line and below the last, so the fades at both ends only touch words that are scrolling away.
    static let edge: CGFloat = 14

    /// The words sit in the same centred column as every other page.
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        let side = max(sideRoom, (size.width - Measure.column) / 2)
        if abs(textContainerInset.width - side) > 0.5 { textContainerInset = NSSize(width: side, height: Self.edge) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        textContainer?.lineFragmentPadding = 0
        textStorage?.delegate = self
    }

    func restyle() {
        guard let storage = textStorage else { return }
        typingAttributes = Self.look(for: "", scale: scale)
        style(storage, in: NSRange(location: 0, length: storage.length))
        needsDisplay = true
    }

    private func style(_ storage: NSTextStorage, in range: NSRange) {
        let whole = storage.string as NSString
        whole.enumerateSubstrings(in: whole.paragraphRange(for: range), options: [.byParagraphs]) { [scale] line, _, enclosing, _ in
            storage.setAttributes(Self.look(for: line ?? "", scale: scale), range: enclosing)
        }
    }

    /// Headings weigh more and lists hang from their dash. The signs stay, because this is your text as you typed it.
    private static func look(for line: String, scale: CGFloat) -> [NSAttributedString.Key: Any] {
        let role: TextRole = line.hasPrefix("#") ? .heading : .reading
        let font = NSFont.systemFont(ofSize: role.size * scale, weight: line.hasPrefix("#") ? .semibold : .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = TextRole.reading.leading * TextRole.reading.size * scale
        paragraph.paragraphSpacing = 5 * scale
        if let sign = line.firstMatch(of: /^\s*([-*•]|\d{1,3}[.)])\s+(\[[ xX]\]\s*)?/) {
            paragraph.headIndent = (String(sign.0) as NSString).size(withAttributes: [.font: font]).width
        }
        return [.font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor(Palette.ink)]
    }

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        guard string.isEmpty else { return }
        var look = Self.look(for: "", scale: scale)
        look[.foregroundColor] = NSColor(Palette.quiet)
        (hint as NSString).draw(in: bounds.insetBy(dx: textContainerInset.width, dy: textContainerInset.height), withAttributes: look)
    }

    /// Return carries a list on, and Return on an empty item ends it.
    override func insertNewline(_ sender: Any?) {
        let whole = string as NSString, place = selectedRange()
        let paragraph = whole.paragraphRange(for: NSRange(location: place.location, length: 0))
        let line = whole.substring(with: paragraph).trimmingCharacters(in: .newlines)
        guard place.length == 0, let sign = line.firstMatch(of: /^(\s*)([-*•]|(\d{1,3})([.)]))(\s+)(\[[ xX]\]\s*)?/) else { return super.insertNewline(sender) }
        if line.trimmingCharacters(in: .whitespaces) == String(sign.0).trimmingCharacters(in: .whitespaces) {
            insertText("", replacementRange: NSRange(location: paragraph.location, length: (line as NSString).length))
            return
        }
        let mark = sign.3.flatMap { Int($0) }.map { "\($0 + 1)\(sign.4 ?? ".")" } ?? String(sign.2)
        super.insertNewline(sender)
        insertText(String(sign.1) + mark + String(sign.5) + (sign.6 == nil ? "" : "[ ] "), replacementRange: selectedRange())
    }
}

extension PageTextView: @preconcurrency NSTextStorageDelegate {
    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength _: Int) {
        if mask.contains(.editedCharacters) { style(storage, in: range) }
    }
}
