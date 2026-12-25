/// Work that has to happen one after the other, in the order it was asked for.
public actor Turns {
    /// For getting Apple's speech engine ready. When two listeners get ready at the same moment, it can lose one of them: that one
    /// finishes with no words and no error, or never finishes. One after the other is fine, and they can listen at the same time.
    public static let speech = Turns()

    private var last: Task<Void, Never>?
    private let patience: Duration

    /// `patience` is how long to wait for whoever is in front, so that one that's stuck can't hold up everyone behind it.
    public init(patience: Duration = .seconds(5)) { self.patience = patience }

    public func take(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let before = last, patience = patience
        let mine = Task {
            if let before { await atMost(patience) { await before.value } }
            try await work()
        }
        last = Task { _ = await mine.result }
        try await mine.value
    }
}

/// Waits for `work`, but never longer than `limit`. Hardware and speech engines can hang, and a recording must still finish.
public func atMost(_ limit: Duration, _ work: @escaping @Sendable () async -> Void) async {
    let (done, signal) = AsyncStream<Void>.makeStream()
    let working = Task { await work(); signal.finish() }
    let waiting = Task { try? await Task.sleep(for: limit); signal.finish() }
    for await _ in done {}
    waiting.cancel()
    working.cancel()
}
