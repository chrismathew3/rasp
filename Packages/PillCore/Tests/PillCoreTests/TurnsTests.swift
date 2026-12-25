import Synchronization
import Testing
import PillCore

@Suite struct TurnsTests {
    /// What the turns saw. In a class of its own, because Xcode 26 won't send a bare Atomic or Mutex into a Task.
    private final class Seen: Sendable {
        let inside = Atomic(0), order = Mutex<[Int]>([])
    }

    @Test func `one at a time, in order`() async throws {
        let turns = Turns(), seen = Seen()
        var all: [Task<Void, any Error>] = []
        for number in 0 ..< 8 {
            all.append(Task {
                try await turns.take {
                    #expect(seen.inside.add(1, ordering: .sequentiallyConsistent).newValue == 1)
                    try await Task.sleep(for: .milliseconds(3))
                    seen.order.withLock { $0.append(number) }
                    seen.inside.subtract(1, ordering: .sequentiallyConsistent)
                }
            })
            try await Task.sleep(for: .milliseconds(1))
        }
        for each in all { try await each.value }
        #expect(seen.order.withLock(\.self) == Array(0 ..< 8))
    }

    @Test func `a failure is the caller's, and the next one still goes`() async throws {
        struct Broken: Error {}
        let turns = Turns()
        await #expect(throws: Broken.self) { try await turns.take { throw Broken() } }
        try await turns.take {}
    }

    @Test(.timeLimit(.minutes(1))) func `one that's stuck doesn't hold up the rest`() async throws {
        let turns = Turns(patience: .milliseconds(50))
        let stuck = Task { try await turns.take { try await Task.sleep(for: .seconds(30)) } }
        try await Task.sleep(for: .milliseconds(20))
        let start = ContinuousClock.now
        try await turns.take {}
        #expect(start.duration(to: .now) < .seconds(2))
        stuck.cancel()
    }
}
