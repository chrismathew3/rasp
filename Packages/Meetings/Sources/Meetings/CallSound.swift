import Foundation
import Synchronization

/// Whether macOS lets this app hear what other apps play. It's a switch of its own, under Screen & System Audio Recording.
public enum CallSound {
    public enum Access: Int32, Sendable { case allowed, refused, notAsked, unknown }

    /// The argument that makes a copy of this app say what macOS answers, and leave. See `answerIfAsked`.
    static let question = "--call-sound"
    /// What a fresh copy was told last.
    private static let told = Mutex<Access?>(nil)

    /// The last answer. macOS gives a running app the answer it got at launch, even after the person has said yes, so
    /// `refresh` is what finds out.
    public static var access: Access { told.withLock(\.self) ?? look }

    /// macOS has no public way to ask, only silence when the answer is no. This looks up the function it uses itself, which
    /// never prompts. If a later macOS takes that away the answer is `unknown`, and the recorder still notices the silence.
    private static var look: Access { preflight.flatMap { Access(rawValue: $0("kTCCServiceAudioCapture" as CFString, nil)) } ?? .unknown }

    private typealias Look = @convention(c) (CFString, CFDictionary?) -> Int32
    private static let preflight: Look? = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY)
        .flatMap { dlsym($0, "TCCAccessPreflight") }.map { unsafeBitCast($0, to: Look.self) }

    /// Call this before anything else at launch. In the copy that `refresh` starts, it answers and never returns.
    public static func answerIfAsked() {
        if CommandLine.arguments.dropFirst().first == question { exit(look.rawValue) }
    }

    /// Asks through a new copy of this app, which gets today's answer. It takes a twentieth of a second and shows nothing.
    @discardableResult
    public static func refresh() async -> Access {
        guard let app = Bundle.main.executableURL, Bundle.main.bundleIdentifier != nil else { return access }
        let answer: Access? = await withCheckedContinuation { done in
            let copy = Process()
            copy.executableURL = app
            copy.arguments = [question]
            copy.terminationHandler = { done.resume(returning: $0.terminationReason == .exit ? Access(rawValue: $0.terminationStatus) : nil) }
            do { try copy.run() } catch { copy.terminationHandler = nil; done.resume(returning: nil) }
        }
        if let answer { told.withLock { $0 = answer } }
        return access
    }

    /// Listens for a moment and throws it away, which is what makes macOS ask. Comes back once there's an answer.
    public static func ask() async -> Access {
        let before = await refresh()
        guard before != .allowed, before != .refused else { return before }
        let capture = try? await MacEars().open(.them, microphoneUID: nil, attempt: 0) { _ in }
        // Someone may take a while to read the question.
        for _ in 0 ..< 120 where await refresh() == .notAsked { try? await Task.sleep(for: .milliseconds(500)) }
        await capture?.stop()
        return access
    }
}
