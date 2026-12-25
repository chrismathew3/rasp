import Foundation
import LibraryStore
import PillCore
import Testing

/// Before a new version is installed: opens a copy of a real library and checks that nothing goes missing on the way to the new format.
/// Runs only when LIBRARY_COPY names one. It says how many there are, never what's in them.
struct RealCopyTests {
    static let copy = ProcessInfo.processInfo.environment["LIBRARY_COPY"].map { URL(filePath: $0) }

    @Test(.enabled(if: copy != nil)) func `a copy of a real library opens with everything in it`() async throws {
        let library = try SQLiteLibrary(at: try #require(Self.copy))
        let meetings = try await library.meetings(before: nil, limit: 100_000)
        var lines = 0
        for meeting in meetings { lines += try await library.lines(of: meeting.id).count }
        let dictations = try await library.dictations(before: nil, limit: 100_000).count, words = try await library.terms().count
        let waiting = try await library.errands()
        print("meetings \(meetings.count) lines \(lines) dictations \(dictations) words \(words) finished \(meetings.count { $0.end != nil }) to send \(waiting.waiting) sent \(waiting.there)")
        #expect(waiting.there == 0)
    }
}
