import AppKit
import SwiftUI

/// Floats over everything, on every Space, and never takes the keyboard from the app you're typing in.
final class PillPanel: NSPanel {
    private let model: PillModel
    private var watchers: [Any] = []

    init(model: PillModel, meter: Meter) {
        self.model = model
        super.init(contentRect: CGRect(origin: .zero, size: PillView.canvas), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = FirstClick(rootView: PillView(model: model, meter: meter))
        ignoresMouseEvents = true
        settle()

        // The window is bigger than the pill. Let clicks through everywhere the pill isn't.
        let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let watcher = NSEvent.addGlobalMonitorForEvents(matching: moved, handler: { [weak self] _ in self?.track() }) { watchers.append(watcher) }
        if let watcher = NSEvent.addLocalMonitorForEvents(matching: moved, handler: { [weak self] event in self?.track(); return event }) { watchers.append(watcher) }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Bottom centre of whichever screen the pointer is on, above the Dock.
    func settle() {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let origin = CGPoint(x: screen.visibleFrame.midX - PillView.canvas.width / 2, y: screen.visibleFrame.minY)
        if frame.origin != origin { setFrameOrigin(origin) }
    }

    private func track() {
        let pointer = NSEvent.mouseLocation
        if let screen, !screen.frame.contains(pointer), model.mode == .idle, model.toast == nil { settle() }
        let size = model.size
        let slack: CGFloat = model.mode == .idle ? 6 : 2
        let pill = CGRect(x: frame.midX - size.width / 2, y: frame.minY + PillView.lift, width: size.width, height: size.height).insetBy(dx: -slack, dy: -slack)
        let overPill = pill.contains(pointer)
        let overToast = model.card != nil && CGRect(x: frame.midX - 220, y: pill.maxY, width: 440, height: 120).contains(pointer)
        // A card that came back because of the pointer stays while the pointer is on it.
        let hovers = overPill || (overToast && model.hovering && model.toast == nil)
        if model.hovering != hovers { model.hovering = hovers }
        let passThrough = !(overPill || overToast)
        if ignoresMouseEvents != passThrough { ignoresMouseEvents = passThrough }
    }

    /// The first click should press the button, not just wake the window.
    private final class FirstClick<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
