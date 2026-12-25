import Foundation
import PillCore

/// One thing to tell the hub that keeps a copy of the meetings.
public struct Errand: Sendable {
    public enum Job: Sendable { case send(Meeting, [Line]), remove }
    public let id: UUID
    public let job: Job
    /// When this version was read. Always later than the last one for the same meeting, even if the Mac's clock went back.
    public let stamp: Date
    let turn: Int
}

/// The library notes every change to a meeting itself, in the same step as the change. So whatever edits, imports or deletes one,
/// now or in a later version of the app, nothing has to remember to say so, and nothing is lost by quitting or being offline.
extension SQLiteLibrary {
    /// The next thing to do, removals first and then the newest meeting. A meeting that's still going waits until it has ended.
    public func nextErrand(skipping: Set<UUID> = []) throws -> Errand? {
        try db.transaction {
            let due = try db.rows("""
                SELECT away.id, turn, stamp, gone OR stays FROM away LEFT JOIN meeting ON meeting.id = away.id
                WHERE \(Self.isDue) ORDER BY gone OR stays DESC, start DESC
                """) { (id: $0.uuid(0), turn: $0.int(1) ?? 0, stamp: $0.int(2) ?? 0, leaves: $0.int(3) == 1) }
            for one in due {
                guard let id = one.id, !skipping.contains(id) else { continue }
                if one.leaves { return Errand(id: id, job: .remove, stamp: .now, turn: one.turn) }
                guard let meeting = try meeting(id) else { continue }
                let stamp = max(Int(Date.now.timeIntervalSince1970 * 1000), one.stamp + 1)
                // Said before it's sent: if the answer never comes, it may still have arrived, and deleting it here has to delete it there.
                try db.run("UPDATE away SET sent = coalesce(sent, 0), stamp = ? WHERE id = ?", stamp, id)
                return Errand(id: id, job: .send(meeting, try lines(of: id)), stamp: Date(timeIntervalSince1970: Double(stamp) / 1000), turn: one.turn)
            }
            return nil
        }
    }

    /// The hub has it, or no longer does. Anything that changed on the way is still due.
    public func finished(_ errand: Errand) throws {
        try db.transaction {
            switch errand.job {
            case .send: try db.run("UPDATE away SET sent = ? WHERE id = ?", errand.turn, errand.id)
            case .remove:
                try db.run("DELETE FROM away WHERE id = ? AND gone = 1", errand.id)
                try db.run("UPDATE away SET sent = NULL WHERE id = ?", errand.id)
            }
        }
    }

    /// How many are at the hub, and how many errands are left.
    public func errands() throws -> (there: Int, waiting: Int) {
        try db.rows("SELECT total(sent > 0 AND NOT gone AND NOT stays), total(\(Self.isDue)) FROM away LEFT JOIN meeting ON meeting.id = away.id") {
            (Int($0.double(0) ?? 0), Int($0.double(1) ?? 0))
        }.first ?? (0, 0)
    }

    /// A meeting that stays on this Mac is never sent, and is removed if it was.
    public func keepHere(_ id: UUID, _ stays: Bool) throws { try db.run("UPDATE away SET stays = ? WHERE id = ?", stays ? 1 : 0, id) }

    public func keptHere() throws -> Set<UUID> { Set(try db.rows("SELECT id FROM away WHERE stays AND NOT gone") { $0.uuid(0) }.compactMap(\.self)) }

    /// Connected again. Everything is offered once more, in case the hub lost something meanwhile. A different hub has none of it.
    public func startOver(elsewhere: Bool) throws {
        try db.transaction {
            guard elsewhere else { return try db.run("UPDATE away SET sent = 0 WHERE sent IS NOT NULL") }
            try db.run("DELETE FROM away WHERE gone = 1")
            try db.run("UPDATE away SET sent = NULL")
        }
    }

    private static let isDue = "((gone OR stays) AND sent IS NOT NULL OR NOT gone AND NOT stays AND sent IS NOT turn AND \"end\" IS NOT NULL)"
}
