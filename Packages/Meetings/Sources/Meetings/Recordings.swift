import Foundation
import PillCore

/// The sound of one meeting: two separate files on the same clock, so it can always be transcribed again.
public struct Recording: Identifiable, Hashable, Sendable {
    public var meetingID: UUID
    public var started: Date
    public var seconds: Double
    /// The microphone.
    public var me: URL
    /// Everything else the Mac played.
    public var them: URL
    /// True when the app or the Mac stopped before the meeting did.
    public var wasCutOff: Bool
    public var id: UUID { meetingID }
}

/// The recordings kept on this Mac, one private folder per meeting.
public struct Recordings: Sendable {
    public static let week: TimeInterval = 7 * 86_400
    public let folder: URL

    /// Leave `folder` out to use the app's own place in Application Support.
    public init(folder: URL? = nil) {
        self.folder = folder ?? URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "Meetings").appending(path: "Recordings")
    }

    /// Newest first. Leaves out the one being recorded right now.
    public func all() -> [Recording] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { UUID(uuidString: $0.lastPathComponent) }
            .filter { !isBusy($0) }
            .compactMap(recording)
            .sorted { $0.started > $1.started }
    }

    /// Repairs recordings that a crash or power cut ended. Call it at launch, before `removeOld`.
    public func recoverUnfinished() -> [Recording] {
        all().filter(\.wasCutOff).compactMap { cut in
            guard let end = try? Self.finish(cut.me, cut.them) else { return nil }
            guard end > 0 else { try? delete(cut.meetingID); return nil }
            try? FileManager.default.removeItem(at: marker(cut.meetingID))
            var whole = cut
            whole.seconds = end
            return whole
        }
    }

    public func delete(_ meetingID: UUID) throws {
        guard !isBusy(meetingID) else { throw Plain("That meeting is still being recorded.") }
        try FileManager.default.removeItem(at: place(meetingID))
    }

    /// Deletes finished recordings older than `age` and returns their meetings. One that was cut off stays until it's recovered.
    @discardableResult
    public func removeOld(olderThan age: TimeInterval = week, now: Date = .now) -> [UUID] {
        all().filter { !$0.wasCutOff && now.timeIntervalSince(lastTouched($0)) > age }
            .map(\.meetingID)
            .filter { (try? delete($0)) != nil }
    }

    // MARK: -

    /// Makes the folder for a meeting, or finds the one it already has, and marks it unfinished.
    func begin(_ meetingID: UUID) throws -> (me: WaveFile, them: WaveFile) {
        let place = place(meetingID)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var root = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        try Data().write(to: marker(meetingID))
        return (try WaveFile(url(meetingID, .me)), try WaveFile(url(meetingID, .them)))
    }

    func end(_ meetingID: UUID) -> Recording? {
        try? FileManager.default.removeItem(at: marker(meetingID))
        return recording(meetingID)
    }

    /// Repairs both files and makes them the same length.
    private static func finish(_ me: URL, _ them: URL) throws -> Double {
        let files = try [WaveFile(me), WaveFile(them)]
        let end = files.map(\.frames).max() ?? 0
        for file in files {
            file.append([Int16](repeating: 0, count: end - file.frames))
            try file.close()
        }
        return Double(end) / Double(WaveFile.rate)
    }

    private func recording(_ id: UUID) -> Recording? {
        let me = url(id, .me), them = url(id, .them)
        guard let made = [me, them].lazy.compactMap({ try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate }).first else { return nil }
        return Recording(meetingID: id, started: made, seconds: max(WaveFile.seconds(of: me), WaveFile.seconds(of: them)), me: me, them: them,
                         wasCutOff: FileManager.default.fileExists(atPath: marker(id).path))
    }

    private func lastTouched(_ recording: Recording) -> Date {
        [recording.me, recording.them]
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max() ?? .now
    }

    private func isBusy(_ id: UUID) -> Bool {
        let descriptor = open(url(id, .me).path, O_RDONLY)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_EX | LOCK_NB) != 0
    }

    private func place(_ id: UUID) -> URL { folder.appending(path: id.uuidString, directoryHint: .isDirectory) }
    private func url(_ id: UUID, _ side: Side) -> URL { place(id).appending(path: side.rawValue + ".wav") }
    private func marker(_ id: UUID) -> URL { place(id).appending(path: "unfinished") }
}
