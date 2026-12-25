import Foundation
import PillCore
import Synchronization
import Testing
@testable import Engines

/// A pretend `claude` command that writes down how it was started, then runs `script`.
private final class FakeCommand {
    let folder: URL
    var program: URL { folder.appending(path: "claude") }

    init(_ script: String) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "fake-claude-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = """
        #!/bin/zsh
        here=${0:h}
        echo $$ > $here/pid; print -rl -- "$@" > $here/arguments; env > $here/environment; pwd > $here/folder; ls -A | wc -l > $here/files
        while (( $# )); do [[ $1 == --system-prompt-file ]] && cp $2 $here/instructions; shift; done
        \(script)
        """
        try Data(text.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func read(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }
    var isRunning: Bool { Int32(read("pid").trimmingCharacters(in: .whitespacesAndNewlines)).map { kill($0, 0) == 0 } ?? false }

    static func says(_ text: String) -> String {
        "print -r -- '{\"type\":\"stream_event\",\"event\":{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"\(text)\"}}}'"
    }
    static let ends = "print -r -- '{\"type\":\"result\",\"is_error\":false,\"result\":\"all of it\"}'"
}

@Suite(.timeLimit(.minutes(1))) struct ClaudeCodeTests {
    private let request = WritingRequest(purpose: .notes, instructions: "House rules.", input: "Spoken words.")

    @Test func `it gets the words on stdin, no tools and an empty folder`() async throws {
        let fake = try FakeCommand("cat > $here/input; \(FakeCommand.says("Hello ")); \(FakeCommand.says("there")); \(FakeCommand.ends)")
        #expect(try await ClaudeCode(program: fake.program).whole(request) == "Hello there")
        #expect(fake.read("input") == "Spoken words.")
        #expect(fake.read("instructions") == "House rules.")

        let arguments = fake.read("arguments").components(separatedBy: "\n")
        #expect(!fake.read("arguments").contains("Spoken") && !fake.read("arguments").contains("House rules"))
        for (flag, value) in [("--tools", ""), ("--setting-sources", ""), ("--model", "sonnet")] {
            #expect(arguments.firstIndex(of: flag).map { arguments[$0 + 1] } == value)
        }
        #expect(arguments.contains("--no-session-persistence") && arguments.contains("--strict-mcp-config"))
        #expect(fake.read("files").trimmingCharacters(in: .whitespacesAndNewlines) == "0")
        #expect(!fake.read("environment").contains("ANTHROPIC"))
        // The instructions file is gone again.
        let file = try #require(arguments.firstIndex(of: "--system-prompt-file").map { arguments[$0 + 1] })
        #expect(!FileManager.default.fileExists(atPath: file))
    }

    @Test func `a transcript bigger than a pipe gets through`() async throws {
        let fake = try FakeCommand("sleep 0.1; wc -c > $here/size; \(FakeCommand.ends)")
        _ = try await ClaudeCode(program: fake.program).whole(WritingRequest(purpose: .notes, instructions: "", input: String(repeating: "word ", count: 100_000)))
        #expect(fake.read("size").trimmingCharacters(in: .whitespacesAndNewlines) == "500000")
    }

    @Test func `quitting without reading is an error, not a crash`() async throws {
        let fake = try FakeCommand("exit 1")
        let big = WritingRequest(purpose: .notes, instructions: "", input: String(repeating: "word ", count: 100_000))
        #expect(await message { try await ClaudeCode(program: fake.program).whole(big) } == "Claude Code stopped before it finished. Update it, then try again.")
    }

    @Test func `being signed out says how to sign in`() async throws {
        let fake = try FakeCommand("""
        [[ $(head -1 $here/arguments) == auth ]] && { print '{"loggedIn": false}'; exit 1 }
        print -r -- '{"type":"result","subtype":"success","is_error":true,"result":"Failed to authenticate: OAuth session expired"}'
        """)
        let claude = ClaudeCode(program: fake.program)
        #expect(await message { try await claude.whole(request) }?.hasPrefix("Sign in to Claude Code") == true)
        guard case .needs = await claude.readiness() else { Issue.record("should need a sign-in"); return }
    }

    /// Ignores the polite request to stop, and has a child that keeps the pipe open.
    private static let stubborn = "trap '' TERM; \(FakeCommand.says("Hello")); sleep 5 & while true; do sleep 0.1; done"

    @Test func `cancelling stops the command, even a stubborn one`() async throws {
        let fake = try FakeCommand(Self.stubborn), claude = ClaudeCode(program: fake.program), heard = Mutex("")
        let time = try await timeToStop({ [request] in
            for try await words in claude.write(request) { heard.withLock { $0 += words } }
            try Task.checkCancellation()
        }, when: { heard.withLock { $0 == "Hello" } })
        #expect(time < .seconds(1))
        for _ in 0 ..< 300 where fake.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!fake.isRunning)
    }

    @Test func `a command that never finishes is given up on`() async throws {
        let fake = try FakeCommand(Self.stubborn)
        #expect(await message { try await ClaudeCode(program: fake.program, limit: .milliseconds(300)).whole(request) } != nil)
    }

    @Test func `not installed says so`() async {
        let missing = ClaudeCode(program: URL(filePath: "/nowhere/claude"))
        #expect(await message { try await missing.whole(request) } == "Install Claude Code, then sign in to it.")
    }
}
