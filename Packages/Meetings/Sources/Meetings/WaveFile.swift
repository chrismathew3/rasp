import Foundation
import PillCore

/// A 16 kHz mono recording that can be read at any moment, even if the app or the Mac dies while writing it.
final class WaveFile {
    static let rate = 16_000
    private static let headerSize = 44
    /// Audio written since the last flush is all a power cut can take.
    private static let flushEvery = 3 * rate

    private let handle: FileHandle
    private var saved: Int
    /// Sound the disk had no room for. It's kept in memory and written as soon as there is some.
    private var unsaved: [Int16] = []
    /// Frames that have reached the disk itself, not just the system's memory.
    private(set) var safeFrames = 0

    var frames: Int { saved + unsaved.count }
    var isBehind: Bool { !unsaved.isEmpty }
    /// Seconds of sound that are only in memory.
    var behind: Double { Double(unsaved.count) / Double(Self.rate) }

    /// Opens the file at `url`, or creates it. An existing recording is carried on from its end.
    init(_ url: URL) throws {
        let descriptor = open(url.path, O_RDWR | O_CREAT, 0o600)
        guard descriptor >= 0 else { throw Plain("The recording couldn't be saved to disk.") }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // Held until this process closes the file or dies, so nothing recovers or deletes a recording in progress.
        // Listing recordings takes the same lock for an instant, so one refusal isn't an answer.
        var tries = 0
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            tries += 1
            guard tries < 50 else { throw Plain("That meeting is already being recorded.") }
            usleep(2000)
        }
        let size = Int(try handle.seekToEnd())
        saved = max(0, (size - Self.headerSize) / 2)
        try handle.truncate(atOffset: UInt64(Self.headerSize + saved * 2))
        try flush()
    }

    func append(_ samples: [Int16]) {
        unsaved += samples
        while isBehind {
            // A little at a time, so an hour held in memory isn't copied again on every try.
            let end = UInt64(Self.headerSize + saved * 2), next = unsaved.prefix(Self.flushEvery)
            do {
                try handle.seek(toOffset: end)
                try handle.write(contentsOf: next.withUnsafeBytes { Data($0) })
            } catch {
                // Half a write would shift everything after it.
                try? handle.truncate(atOffset: end)
                return
            }
            saved += next.count
            unsaved.removeFirst(next.count)
            if saved - safeFrames >= Self.flushEvery { try? flush() }
        }
    }

    func flush() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(frames: saved))
        // A plain fsync stops at the drive's own cache.
        if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
        safeFrames = saved
    }

    func close() throws {
        defer { try? handle.close() }
        try flush()
    }

    static func seconds(of url: URL) -> Double {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return Double(max(0, size - headerSize) / 2) / Double(rate)
    }

    private static func header(frames: Int) -> Data {
        var data = Data()
        func put(_ text: String) { data.append(contentsOf: text.utf8) }
        func put<T: FixedWidthInteger>(_ number: T) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        put("RIFF"); put(UInt32(clamping: headerSize - 8 + frames * 2)); put("WAVEfmt ")
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        put("data"); put(UInt32(clamping: frames * 2))
        return data
    }
}
