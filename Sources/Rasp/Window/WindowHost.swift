import AppKit
import PillCore
import SwiftUI

/// Owns the main window and the menu bar that goes with it. Call `show()` to open it or bring it back.
final class WindowHost: NSObject, NSWindowDelegate, NSMenuItemValidation {
    private let model: WindowModel
    private var window: NSWindow?

    init(model: WindowModel) {
        self.model = model
        super.init()
        model.textScale = UserDefaults.standard.object(forKey: "TextScale") as? Double ?? 1
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        if NSApp.mainMenu == nil { NSApp.mainMenu = menu() }
        let window = window ?? Self.make(model: model)
        if self.window == nil {
            window.delegate = self
            if !window.setFrameUsingName("Main") { window.center() }
            window.setFrameAutosaveName("Main")
            self.window = window
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Back to being only a pill once the window is closed.
    func windowWillClose(_: Notification) { NSApp.setActivationPolicy(.accessory) }

    static func make(model: WindowModel, size: CGSize = CGSize(width: 1120, height: 760)) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = Brand.name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.047, green: 0.047, blue: 0.043, alpha: 1)
        window.contentMinSize = CGSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        let host = Content(rootView: MainWindow(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.setContentSize(size)
        return window
    }

    /// Lines the close, minimize and zoom buttons up with the strip across the top of every page. An empty toolbar would do
    /// it too, but AppKit then lays its own blur over anything that scrolls.
    private final class Content: NSHostingView<MainWindow> {
        override func layout() {
            super.layout()
            guard let window, !window.styleMask.contains(.fullScreen), let bar = window.standardWindowButton(.closeButton)?.superview?.superview, let frame = bar.superview else { return }
            let wanted = CGRect(x: 0, y: frame.bounds.height - Measure.strip, width: frame.bounds.width, height: Measure.strip)
            guard bar.frame != wanted else { return }
            bar.frame = wanted
            for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.setFrameOrigin(CGPoint(x: 20 + CGFloat(index) * 23 - (button.frame.width - 14) / 2, y: (Measure.strip - button.frame.height) / 2))
            }
        }
    }

    // MARK: Menu bar

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            items.forEach { item.submenu?.addItem($0) }
            bar.addItem(item)
        }
        func system(_ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            return item
        }
        add(Brand.name, [
            system("About \(Brand.name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), .separator(),
            command("Settings", ",") { $0.place = .settings }, .separator(),
            system("Hide \(Brand.name)", #selector(NSApplication.hide(_:)), "h"),
            system("Quit \(Brand.name)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("File", [
            command("Record now", "n") { if $0.live == nil { $0.actions.record(nil) } },
            system("Close window", #selector(NSWindow.performClose(_:)), "w"),
        ])
        let undo = system("Undo", #selector(undoLatest(_:)), "z")
        undo.target = self
        add("Edit", [
            undo, system("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            system("Cut", #selector(NSText.cut(_:)), "x"), system("Copy", #selector(NSText.copy(_:)), "c"),
            system("Paste", #selector(NSText.paste(_:)), "v"), system("Select all", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("View", [
            command("Search", "k") { $0.isSearching.toggle() }, .separator(),
            command("Today", "1") { $0.place = .today }, command("Meetings", "2") { $0.place = .meetings },
            command("Dictations", "3") { $0.place = .dictations }, command("Words", "4") { $0.place = .words },
            command("Back", "[") { if case .meeting = $0.place { $0.place = .meetings } }, .separator(),
            command("Transcript", "t") { $0.showsTranscript.toggle() }, .separator(),
            command("Bigger text", "+") { Self.scale($0, to: $0.textScale + 0.1) },
            command("Smaller text", "-") { Self.scale($0, to: $0.textScale - 0.1) },
            command("Usual size", "0") { Self.scale($0, to: 1) },
        ])
        add("Window", [
            system("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), system("Zoom", #selector(NSWindow.performZoom(_:)), ""),
        ])
        return bar
    }

    private func command(_ title: String, _ key: String, _ run: @escaping (WindowModel) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(chose(_:)), keyEquivalent: key)
        item.representedObject = Command(run: run)
        item.target = self
        return item
    }

    @objc private func chose(_ item: NSMenuItem) { (item.representedObject as? Command)?.run(model) }

    // MARK: Undo

    /// The text being edited in a window, if any. ⌘Z always belongs to it.
    private static func typing(in window: NSWindow?) -> NSText? { (window?.firstResponder as? NSText).flatMap { $0.isEditable ? $0 : nil } }

    /// Takes back typing while you type, and otherwise does the Undo that's on screen.
    static func undo(in window: NSWindow?, model: WindowModel) {
        if typing(in: window) == nil, model.undoLatest() { return }
        window?.firstResponder?.tryToPerform(Selector(("undo:")), with: nil)
    }

    @objc private func undoLatest(_: Any?) {
        guard let key = NSApp.keyWindow else { return }
        // A panel or a dialog in front keeps its own ⌘Z.
        if key === window { Self.undo(in: key, model: model) } else { key.firstResponder?.tryToPerform(Selector(("undo:")), with: nil) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(undoLatest(_:)) else { return true }
        guard let key = NSApp.keyWindow else { return false }
        if key === window, Self.typing(in: key) == nil, model.canUndo { return true }
        return (key.firstResponder?.undoManager ?? key.undoManager)?.canUndo == true
    }

    private struct Command { let run: (WindowModel) -> Void }

    private static func scale(_ model: WindowModel, to scale: Double) {
        model.textScale = min(max((scale * 10).rounded() / 10, 0.9), 1.6)
        UserDefaults.standard.set(model.textScale, forKey: "TextScale")
    }
}
