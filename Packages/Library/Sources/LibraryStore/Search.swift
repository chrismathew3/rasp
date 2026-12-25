import Foundation
import PillCore

/// Looks in three indexes and puts the best and newest first.
enum Search {
    /// A common word can match hundreds of thousands of rows. Only this many of the newest are ranked, which keeps typing instant.
    private static let pool = 200

    private struct Found { var table: String, n: Int, score: Double, hit: Hit }

    static func run(_ typed: String, limit: Int, in db: Database) throws -> [Hit] {
        guard let match = query(typed) else { return [] }
        // One letter matches nearly everything, so there's no best, only newest.
        let ranked = typed.count > 1
        let found = try find("dictation", ranked ? "1, 0.5" : nil, "t.id, NULL, coalesce(t.appName, 'Dictation'), t.date")
            + find("meeting", ranked ? "8, 2, 2" : nil, "NULL, t.id, t.title, t.start")
            + find("line", ranked ? "1" : nil, "t.id, m.id, m.title, m.start + t.start", "JOIN meeting m ON m.n = t.meeting")
        let best = found.sorted { ($0.score, $0.hit.date) > ($1.score, $1.hit.date) }.prefix(limit)
        var excerpts: [String: [Int: String]] = [:]
        for (table, chosen) in Dictionary(grouping: best, by: \.table) { excerpts[table] = try excerpt(table, chosen.map(\.n)) }
        return best.map {
            var hit = $0.hit
            hit.excerpt = excerpts[$0.table]?[$0.n] ?? ""
            return hit
        }

        /// Cutting excerpts is slow, so it's only done for the ones being shown, in one go.
        func excerpt(_ table: String, _ rows: [Int]) throws -> [Int: String] {
            let cut = try db.rows("""
                SELECT rowid, snippet(\(table)_words, -1, '⟦', '⟧', '…', 14) FROM \(table)_words
                WHERE \(table)_words MATCH ? AND rowid BETWEEN ? AND ? AND +rowid IN (SELECT value FROM json_each(?))
                """, [match, rows.min(), rows.max(), "\(rows)"]) { ($0.int(0) ?? 0, ($0.text(1) ?? "").replacing(/\s+/, with: " ")) }
            return Dictionary(cut) { first, _ in first }
        }

        func find(_ table: String, _ weights: String?, _ columns: String, _ also: String = "") throws -> [Found] {
            try db.rows("""
                SELECT w.n, w.score, \(columns) FROM (
                    SELECT rowid AS n, \(weights.map { "-bm25(\(table)_words, \($0))" } ?? "1") AS score
                    FROM \(table)_words WHERE \(table)_words MATCH ? ORDER BY rowid DESC LIMIT ?
                ) w JOIN \(table) t ON t.n = w.n \(also)
                """, [match, max(limit, pool)]) { row in
                let place: Hit.Place = switch (row.uuid(2), row.uuid(3)) {
                case (let line?, let meeting?): .line(meeting: meeting, line: line)
                case (let dictation?, nil): .dictation(dictation)
                case (nil, let meeting): .meeting(meeting ?? UUID())
                }
                let title = row.text(4) ?? "", date = row.date(5)
                // A match from a year ago counts half as much as the same match today.
                let years = max(0, -date.timeIntervalSinceNow / 31_557_600)
                return Found(table: table, n: row.int(0) ?? 0, score: (row.double(1) ?? 0) / (1 + years),
                             hit: Hit(place: place, title: Meeting.name(title), excerpt: "", date: date))
            }
        }
    }

    /// Every word is quoted, so nothing typed can be read as search syntax. The last one also matches as a beginning.
    private static func query(_ typed: String) -> String? {
        let words = typed.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }.prefix(16)
            .map { "\"" + $0.filter { $0 != "\"" && $0 != "\0" } + "\"" }
        guard let last = words.last else { return nil }
        return (words.dropLast() + ["(\(last) OR \(last)*)"]).joined(separator: " AND ")
    }
}
