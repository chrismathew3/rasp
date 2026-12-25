import Foundation
import PillCore

/// The `claude` command already on this Mac, signed in to your own plan.
/// It gets no tools, no settings and no project: only the words, from an empty folder.
public struct ClaudeCode: Writer {
    public static let models = Models(cleanup: "haiku", notes: "sonnet")

    public let info = EngineInfo(id: "claude-code", name: "Claude Code", detail: "Uses the Claude plan you’re signed in to. Your words go to Anthropic.", isLocal: false)
    private let models: Models
    private let program: URL?
    private let limit: Duration

    public init(models: Models = ClaudeCode.models, program: URL? = nil) { self.init(models: models, program: program, limit: .seconds(300)) }
    init(models: Models = ClaudeCode.models, program: URL?, limit: Duration) { self.models = models; self.program = program; self.limit = limit }

    /// Apps opened from the Finder don't get the Terminal's PATH, so look where the installers put it.
    private var found: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let usual = [".local/bin", ".claude/local", ".npm-global/bin", ".bun/bin", ".volta/bin"].map { home.appending(path: $0) }
            + ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(filePath: $0) }
        return ([program].compactMap(\.self) + (program == nil ? usual.map { $0.appending(path: "claude") } : []))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static let signIn = "Sign in to Claude Code: open Terminal, type claude and follow the steps."

    public func readiness() async -> Readiness {
        guard let found else { return .needs("Install Claude Code, then sign in to it") }
        var reply = Data()
        try? await Self.run(found, ["auth", "status"], input: "", limit: .seconds(10)) { reply += $0 }
        let status = try? JSONSerialization.jsonObject(with: reply) as? JSON
        return status?["loggedIn"] as? Bool == false ? .needs(Self.signIn) : .ready
    }

    public func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error> {
        streaming { yield in
            guard let found else { throw Plain("Install Claude Code, then sign in to it.") }
            // Arguments are visible to every program on the Mac, so even the instructions go in a private file.
            let instructions = FileManager.default.temporaryDirectory.appending(path: "rasp-\(UUID()).txt")
            try Data(request.instructions.utf8).write(to: instructions, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: instructions) }

            var said = false, finished = false
            try await Self.run(found, [
                "-p", "--safe-mode", "--setting-sources", "", "--strict-mcp-config", "--tools", "", "--disable-slash-commands",
                "--no-session-persistence", "--system-prompt-file", instructions.path, "--model", models.pick(for: request.purpose),
                "--effort", "low", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
            ], input: request.input, limit: limit) { line in
                guard let event = try? JSONSerialization.jsonObject(with: line) as? JSON else { return }
                switch event["type"] as? String {
                case "stream_event" where event["event", "delta", "type"] as? String == "text_delta":
                    yield(event["event", "delta", "text"] as? String ?? "")
                    said = true
                case "result":
                    let result = event["result"] as? String ?? ""
                    if event["is_error"] as? Bool == true { throw Self.plain(result) }
                    if !said { yield(result) }
                    finished = true
                default: break
                }
            }
            guard finished else { throw Plain("Claude Code stopped before it finished. Update it, then try again.") }
        }
    }

    private static func plain(_ reason: String) -> Plain {
        let reason = reason.lowercased()
        func says(_ words: String...) -> Bool { words.contains(where: reason.contains) }
        if says("authenticate", "oauth", "/login", "api key") { return Plain(signIn) }
        if says("limit", "credit") { return Plain("You’ve reached your Claude plan’s limit. Try again later, or pick another AI.") }
        if says("too long") { return Trouble.tooLong.plain("Claude Code", model: "", onThisMac: false) }
        return Plain("Claude Code couldn’t write this. Try again in a moment.")
    }

    /// Runs the command and hands over what it prints, a line at a time. Stops it at the limit or if the task is cancelled.
    private static func run(_ program: URL, _ arguments: [String], input words: String, limit: Duration, line: (Data) throws -> Void) async throws {
        let process = Process(), input = Pipe(), output = Pipe(), files = FileManager.default
        // One folder for every run, so Claude Code never collects a list of them.
        let empty = files.temporaryDirectory.appending(path: "rasp-empty", directoryHint: .isDirectory)
        try files.createDirectory(at: empty, withIntermediateDirectories: true)
        guard try files.contentsOfDirectory(atPath: empty.path).isEmpty else { throw Plain("Claude Code needs an empty folder. Empty \(empty.path), then try again.") }
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = empty
        process.environment = [
            "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": files.temporaryDirectory.path,
            // An npm install of `claude` is a script that needs to find node.
            "PATH": [program.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":"),
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        ]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let (chunks, feed) = AsyncStream.makeStream(of: Data.self)
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard data.isEmpty else { feed.yield(data); return }
            handle.readabilityHandler = nil
            feed.finish()
        }
        defer { output.fileHandleForReading.readabilityHandler = nil }
        do { try process.run() } catch { throw Plain("Claude Code wouldn’t start. Reinstall it, then try again.") }
        let stop: @Sendable () -> Void = {
            process.terminate()
            // Something it started could hold the pipe open, so don't wait for the pipe to close.
            feed.finish()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
        let watch = Task {
            try await Task.sleep(for: limit)
            stop()
        }
        defer {
            watch.cancel()
            if process.isRunning { stop() }
        }

        // A long transcript is more than a pipe holds, so it's written off to the side. If the command quits early,
        // the write fails instead of ending the app.
        let writing = input.fileHandleForWriting
        _ = fcntl(writing.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global().async {
            try? writing.write(contentsOf: Data(words.utf8))
            try? writing.close()
        }

        try await withTaskCancellationHandler {
            var rest = Data()
            for await chunk in chunks {
                rest += chunk
                while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                    try line(Data(rest[..<end]))
                    rest = Data(rest[(end + 1)...])
                }
            }
            try Task.checkCancellation()
            if !rest.isEmpty { try line(rest) }
        } onCancel: {
            stop()
        }
    }
}
