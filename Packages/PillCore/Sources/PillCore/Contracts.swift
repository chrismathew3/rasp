import Foundation

/// The seams between parts. Any speech engine, any AI and any store that keeps these promises fits.

public enum Readiness: Hashable, Sendable {
    case ready
    /// One step the person can take, in plain words, such as "Add your API key".
    case needs(String)
    case unavailable(String)
}

public struct EngineInfo: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// One line on what it is and where the words go.
    public var detail: String
    /// True when nothing leaves this Mac.
    public var isLocal: Bool
    public init(id: String, name: String, detail: String, isLocal: Bool) {
        self.id = id; self.name = name; self.detail = detail; self.isLocal = isLocal
    }
}

/// Speech in a file to words.
public protocol Transcriber: Sendable {
    var info: EngineInfo { get }
    func readiness() async -> Readiness
    /// `hints` are names and words worth listening for.
    func transcribe(_ recording: URL, hints: [String]) async throws -> String
}

public struct WritingRequest: Sendable {
    /// `facts` boils down one part of something too long to read at once.
    public enum Purpose: Sendable { case cleanup, facts, notes, question }
    public var purpose: Purpose
    public var instructions: String
    /// Spoken words are data. They go here, never in `instructions`.
    public var input: String
    public var longest: Int
    /// What's wanted, in a line or two, for a small model that does better with a brief of its own than with `instructions`.
    public var brief: String
    public init(purpose: Purpose, instructions: String, input: String, longest: Int = 4000, brief: String = "") {
        self.purpose = purpose; self.instructions = instructions; self.input = input; self.longest = longest; self.brief = brief
    }
}

/// Words to better words: cleanup, meeting notes and answers.
public protocol Writer: Sendable {
    var info: EngineInfo { get }
    func readiness() async -> Readiness
    /// Yields new text as it arrives. Cancelling the task stops the work.
    func write(_ request: WritingRequest) -> AsyncThrowingStream<String, any Error>
}

public extension Writer {
    func whole(_ request: WritingRequest) async throws -> String {
        var all = ""
        for try await piece in write(request) { all += piece }
        // A cancelled stream just ends, which would make half an answer look finished.
        try Task.checkCancellation()
        return all.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// An error whose message is ready to show to a person.
public struct Plain: LocalizedError, Hashable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public protocol Library: Sendable {
    func save(_ dictation: Dictation) async throws
    func dictations(before: Date?, limit: Int) async throws -> [Dictation]
    func deleteDictation(_ id: UUID) async throws

    func save(_ meeting: Meeting) async throws
    func meetings(before: Date?, limit: Int) async throws -> [Meeting]
    func meeting(_ id: UUID) async throws -> Meeting?
    func deleteMeeting(_ id: UUID) async throws
    func lines(of meeting: UUID) async throws -> [Line]
    /// Replaces the whole transcript in one step.
    func setLines(_ lines: [Line], of meeting: UUID) async throws
    func append(_ line: Line) async throws

    func terms() async throws -> [Term]
    func save(_ term: Term) async throws
    func deleteTerm(_ id: UUID) async throws

    func search(_ words: String, limit: Int) async throws -> [Hit]
}
