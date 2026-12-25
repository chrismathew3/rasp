import Foundation

/// The `[[line:<uuid>]]` markers that tie a note to the moment it came from.
public enum Marks {
    /// Transcribing a meeting again gives every line a new id. This points each marker at the new line spoken closest to
    /// the same moment, by the same side, so the notes stay traceable. A marker with nowhere to go is left as it is.
    public static func move(_ notes: String, from old: [Line], to new: [Line]) -> String {
        guard !new.isEmpty else { return notes }
        let before = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }, already = Set(new.map(\.id))
        return notes.replacing(/\[\[line:([0-9A-Fa-f-]{36})\]\]/) { mark in
            guard let id = UUID(uuidString: String(mark.output.1)), !already.contains(id), let line = before[id] else { return String(mark.output.0) }
            let sameSide = new.filter { ($0.voice == .me) == (line.voice == .me) }
            let nearest = (sameSide.isEmpty ? new : sameSide).min { gap($0, line) < gap($1, line) }!
            return "[[line:\(nearest.id.uuidString)]]"
        }
    }

    /// Seconds between two lines, or less than nothing the more they overlap.
    private static func gap(_ a: Line, _ b: Line) -> Double { max(a.start, b.start) - min(a.end, b.end) }
}
