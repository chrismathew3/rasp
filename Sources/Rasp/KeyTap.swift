import ApplicationServices
import Foundation
import PillCore
import Synchronization

/// Listens for fn on its own thread, so a busy app never slows down anyone's typing.
/// Looks at which key moved, never at what was typed. Nothing is stored or sent.
nonisolated final class KeyTap: @unchecked Sendable {
    enum Shortcut: Sendable { case pasteLast, stopWorking }

    /// Marks the ⌘V we post ourselves, so it isn't mistaken for the person typing.
    static let signature: Int64 = 0x50_49_4C_4C

    private enum Key {
        static let space: Int64 = 49, v: Int64 = 9, escape: Int64 = 53, fn: Int64 = 63
        /// macOS sends this by itself after a lone fn press, to open the emoji picker.
        static let globe: Int64 = 179
    }

    private let onEffect: @Sendable (Gesture.Effect) -> Void
    private let onShortcut: @Sendable (Shortcut) -> Void
    private let working = Atomic<Bool>(false)

    // Everything below belongs to the tap's thread.
    private var gesture = Gesture()
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private var timer: CFRunLoopTimer?
    private var ownsFn = false
    private var swallowed: Set<Int64> = []
    private var missedRelease = 0

    init(onEffect: @escaping @Sendable (Gesture.Effect) -> Void, onShortcut: @escaping @Sendable (Shortcut) -> Void) {
        self.onEffect = onEffect
        self.onShortcut = onShortcut
    }

    /// While a transcript is on its way, Esc stops it. The rest of the time Esc belongs to the app in front.
    func setWorking(_ value: Bool) { working.store(value, ordering: .relaxed) }

    func start() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            guard install() else { ready.signal(); return }
            loop = CFRunLoopGetCurrent()
            ready.signal()
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.name = "fn key"
        thread.start()
        ready.wait()
        return loop != nil
    }

    // MARK: Called by the pill's buttons

    func clickStart() {
        perform {
            guard let effect = self.gesture.clickStart(at: Self.now) else { return }
            self.apply(effect)
            self.onEffect(.lock)
        }
    }
    func ended() { perform { self.gesture.ended(); self.schedule() } }

    private func perform(_ work: @escaping @Sendable () -> Void) {
        guard let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(loop)
    }

    // MARK: Tap thread

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func install() -> Bool {
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<KeyTap>.fromOpaque(context).takeUnretainedValue()
                return owner.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        let clock = CFRunLoopTimerCreateWithHandler(nil, .greatestFiniteMagnitude, 1e9, 0, 0) { [weak self] _ in self?.tick() }
        timer = clock
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), clock, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func apply(_ effect: Gesture.Effect?) {
        if let effect { onEffect(effect) }
        schedule()
    }

    private func schedule() {
        guard let timer else { return }
        var wait: TimeInterval?
        if let deadline = gesture.deadline { wait = max(0, deadline - Self.now) }
        else if gesture.isHolding { wait = 0.5 }
        CFRunLoopTimerSetNextFireDate(timer, wait.map { CFAbsoluteTimeGetCurrent() + $0 } ?? .greatestFiniteMagnitude)
    }

    private func tick() {
        if gesture.isHolding, gesture.deadline == nil {
            // If macOS swallowed the release (sleep, a login window), don't leave the microphone on.
            let down = CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn)
            missedRelease = down ? 0 : missedRelease + 1
            if missedRelease >= 2 {
                missedRelease = 0
                ownsFn = false
                apply(gesture.fnUp(at: Self.now))
                return
            }
        }
        apply(gesture.tick(at: Self.now))
    }

    /// Returns true when the event is ours and no app should see it.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.signature { return false }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let modifiers = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])

        switch type {
        case .flagsChanged where key == Key.fn:
            if event.flags.contains(.maskSecondaryFn) {
                guard modifiers.isEmpty else { return false }
                ownsFn = true
                missedRelease = 0
                apply(gesture.fnDown(at: Self.now))
                return true
            }
            guard ownsFn else { return false }
            ownsFn = false
            apply(gesture.fnUp(at: Self.now))
            return true

        case .flagsChanged:
            if !modifiers.isEmpty { apply(gesture.otherKey(at: Self.now)) }
            return false

        case .keyDown:
            if key == Key.globe { return true }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return swallowed.contains(key) }
            if key == Key.escape, modifiers.isEmpty {
                if let effect = gesture.escape() {
                    apply(effect)
                } else if working.load(ordering: .relaxed) {
                    onShortcut(.stopWorking)
                } else {
                    return false
                }
                swallowed.insert(key)
                return true
            }
            if key == Key.space, ownsFn, let effect = gesture.space(at: Self.now) {
                apply(effect)
                swallowed.insert(key)
                return true
            }
            if key == Key.v, modifiers == [.maskCommand, .maskControl] {
                onShortcut(.pasteLast)
                swallowed.insert(key)
                return true
            }
            apply(gesture.otherKey(at: Self.now))
            return false

        case .keyUp:
            return key == Key.globe || swallowed.remove(key) != nil

        default:
            return false
        }
    }
}
