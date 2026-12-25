import AppKit
import ApplicationServices
import PillCore
import Synchronization

/// Puts text where the cursor is, then puts the clipboard back the way it was.
final class Paster {
    enum Outcome { case pasted, noTextBox, passwordBox, notTaken, notAllowed, switchedApps }

    static let shared = Paster()

    /// The outside world, so a check can stand in for it without touching the real clipboard or keyboard.
    struct World {
        var board = NSPasteboard.general
        var isAllowed: @MainActor () -> Bool = { AXIsProcessTrusted() }
        var field: @MainActor () -> FocusedField = { .current() }
        var appInFront: @MainActor () -> AppRef? = { AppRef.inFront }
        var press: @MainActor () -> Void = { Paster.pressCommandV() }
    }

    private let world: World
    private var line: Task<Void, Never>?
    /// What was on the clipboard before our text, while our text is still on it.
    private var owed: (items: [NSPasteboardItem], change: Int, giveBack: Task<Void, Never>?)?

    /// How long the pill waits before saying an app didn't take the text, and how long a frozen app can still have it.
    private static let patience = Duration.seconds(2), lastChance = Duration.seconds(30)

    init(_ world: World = World()) { self.world = world }

    /// One paste at a time. Once it's this one's turn nothing cancels it, because ⌘V can't be taken back and the app must
    /// find the right words behind it. `app` is where the words were meant for; leave it out to paste wherever the person is.
    func deliver(_ text: String, into app: AppRef? = nil) async -> Outcome {
        let ahead = line
        let job = Task {
            await ahead?.value
            return await paste(text, into: app)
        }
        line = Task { _ = await job.value }
        return await job.value
    }

    /// Puts the person's own clipboard back at once, such as when quitting.
    func giveBack() {
        guard let owed else { return }
        owed.giveBack?.cancel()
        self.owed = nil
        // If something else was copied since, that's what they want now.
        if world.board.changeCount == owed.change { restore(owed.items) }
    }

    private func paste(_ text: String, into app: AppRef?) async -> Outcome {
        guard world.isAllowed() else { return .notAllowed }
        await Self.modifiersReleased()
        if let app, let now = world.appInFront(), now.id != app.id { return .switchedApps }
        let field = world.field()
        if field.isPassword { return .passwordBox }
        if field.isClearlyNotText { return .noTextBox }

        // The last text may still be there for an app that's slow to take it.
        giveBack()
        let board = world.board, before = snapshot()
        let offer = Offer(TextRules.spaced(text, after: field.previousCharacter))
        let item = NSPasteboardItem()
        item.setDataProvider(offer, forTypes: [.string])
        // Clipboard managers skip anything marked transient.
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        board.clearContents()
        guard board.writeObjects([item]) else { restore(before); return .notTaken }
        owed = (before, board.changeCount, nil)

        world.press()
        if await offer.isRead(within: Self.patience) {
            // Some apps read the clipboard twice.
            try? await Task.sleep(for: .milliseconds(250))
            giveBack()
            return .pasted
        }
        // A frozen app acts on ⌘V when it wakes. It has to find these words then, not whatever was copied before.
        owed?.giveBack = Task {
            _ = await offer.isRead(within: Self.lastChance)
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { giveBack() }
        }
        return .notTaken
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down) else { continue }
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: KeyTap.signature)
            event.post(tap: .cgSessionEventTap)
        }
    }

    /// ⌃⌘V is still under the person's fingers when we get here. Wait, or the app sees ⌃⌘V instead of ⌘V.
    private static func modifiersReleased() async {
        for _ in 0 ..< 50 {
            let held = CGEventSource.flagsState(.hidSystemState).intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand])
            if held.isEmpty { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func snapshot() -> [NSPasteboardItem] {
        (world.board.pasteboardItems ?? []).map { old in
            let copy = NSPasteboardItem()
            for type in old.types {
                if let data = old.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    private func restore(_ items: [NSPasteboardItem]) {
        world.board.clearContents()
        if !items.isEmpty { world.board.writeObjects(items) }
    }

    /// Hands over the text only when an app asks, which is how we know the paste landed.
    private nonisolated final class Offer: NSObject, NSPasteboardItemDataProvider, Sendable {
        private let text: String
        private let read = Atomic<Bool>(false)
        init(_ text: String) { self.text = text }
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            item.setString(text, forType: type)
            read.store(true, ordering: .relaxed)
        }

        func isRead(within limit: Duration) async -> Bool {
            let end = ContinuousClock.now + limit
            while !read.load(ordering: .relaxed) {
                guard ContinuousClock.now < end, !Task.isCancelled else { return false }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }
    }
}

extension AppRef {
    static var inFront: AppRef? {
        NSWorkspace.shared.frontmostApplication.flatMap { app in app.localizedName.map { AppRef(id: app.bundleIdentifier ?? $0, name: $0) } }
    }
}

struct FocusedField {
    var role: String?
    var isPassword = false
    var canType = false
    var previousCharacter: Character?
    var appID: String?

    /// Only the certain cases. Many apps describe their editors badly, so when in doubt we paste.
    var isClearlyNotText: Bool {
        if canType { return false }
        guard let role else { return appID == "com.apple.finder" }
        return ["AXButton", "AXCheckBox", "AXRadioButton", "AXImage", "AXList", "AXOutline", "AXBrowser", "AXMenuItem",
                "AXMenuButton", "AXPopUpButton", "AXSlider", "AXTabGroup", "AXToolbar"].contains(role)
    }

    static func current() -> FocusedField {
        var field = FocusedField(appID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        guard let raw = value(system, kAXFocusedUIElementAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return field }
        let element = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        field.role = value(element, kAXRoleAttribute) as? String
        field.isPassword = value(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
        var settable: DarwinBoolean = false
        field.canType = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success && settable.boolValue
        if !field.isPassword { field.previousCharacter = previousCharacter(in: element) }
        return field
    }

    private static func previousCharacter(in element: AXUIElement) -> Character? {
        guard let raw = value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &selection), selection.location > 0 else { return nil }
        var before = CFRange(location: selection.location - 1, length: 1)
        guard let range = AXValueCreate(.cfRange, &before) else { return nil }
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, range, &text) == .success
        else { return nil }
        return (text as? String)?.last
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }
}
