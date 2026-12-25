import Foundation
import PillCore
import SQLite3

/// A thin skin over SQLite. Values are always bound, never pasted into the SQL.
final class Database {
    private var handle: OpaquePointer?
    private var prepared: [String: OpaquePointer] = [:]

    init(_ file: URL) throws {
        // No SQLite locking needed: each connection belongs to one actor or one task.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK else { throw failure }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit {
        prepared.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(handle)
    }

    func run(_ sql: String, _ values: (any Bindable)?...) throws { _ = try rows(sql, values) { _ in } }

    func rows<T>(_ sql: String, _ values: [(any Bindable)?] = [], _ read: (Row) throws -> T) throws -> [T] {
        let statement = try prepare(sql)
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        for (i, value) in values.enumerated() {
            guard (value?.bind(statement, Int32(i + 1)) ?? sqlite3_bind_null(statement, Int32(i + 1))) == SQLITE_OK else { throw failure }
        }
        var found: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: found.append(try read(Row(statement: statement)))
            case SQLITE_DONE: return found
            default: throw failure
            }
        }
    }

    /// The number of the last row that was really added, not one that was changed or ignored.
    var lastAdded: Int { Int(sqlite3_last_insert_rowid(handle)) }

    /// Several statements at once, with nothing to bind.
    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    /// All of it happens or none of it does.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try run("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try run("COMMIT")
            return result
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let ready = prepared[sql] { return ready }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil) == SQLITE_OK, let statement else { throw failure }
        prepared[sql] = statement
        return statement
    }

    private var failure: Plain {
        switch sqlite3_errcode(handle) {
        case SQLITE_FULL: Plain("There's no space left on this Mac, so that wasn't saved.")
        case SQLITE_CORRUPT, SQLITE_NOTADB: Plain("The library file is damaged and can't be read.")
        default: Plain("The library couldn't do that: \(String(cString: sqlite3_errmsg(handle))).")
        }
    }
}

struct Row {
    fileprivate let statement: OpaquePointer
    func text(_ i: Int32) -> String? {
        guard let start = sqlite3_column_text(statement, i) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(statement, i))), as: UTF8.self)
    }
    func double(_ i: Int32) -> Double? { isNull(i) ? nil : sqlite3_column_double(statement, i) }
    func int(_ i: Int32) -> Int? { isNull(i) ? nil : Int(sqlite3_column_int64(statement, i)) }
    func uuid(_ i: Int32) -> UUID? {
        guard sqlite3_column_bytes(statement, i) == 16, let bytes = sqlite3_column_blob(statement, i) else { return nil }
        return UUID(uuid: bytes.loadUnaligned(as: uuid_t.self))
    }
    func date(_ i: Int32) -> Date { Date(timeIntervalSinceReferenceDate: double(i) ?? 0) }
    private func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
}

/// Tells SQLite to keep its own copy of what it's given.
private let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

protocol Bindable { func bind(_ statement: OpaquePointer, _ i: Int32) -> Int32 }
extension String: Bindable {
    func bind(_ statement: OpaquePointer, _ i: Int32) -> Int32 {
        sqlite3_bind_text(statement, i, self, Int32(utf8.count), copied)
    }
}
extension Double: Bindable { func bind(_ statement: OpaquePointer, _ i: Int32) -> Int32 { sqlite3_bind_double(statement, i, self) } }
extension Int: Bindable { func bind(_ statement: OpaquePointer, _ i: Int32) -> Int32 { sqlite3_bind_int64(statement, i, Int64(self)) } }
extension UUID: Bindable {
    func bind(_ statement: OpaquePointer, _ i: Int32) -> Int32 {
        withUnsafeBytes(of: uuid) { sqlite3_bind_blob(statement, i, $0.baseAddress, 16, copied) }
    }
}
/// Dates are seconds since 2001, Apple's own count, so they come back exactly as they went in.
extension Date: Bindable { func bind(_ statement: OpaquePointer, _ i: Int32) -> Int32 { timeIntervalSinceReferenceDate.bind(statement, i) } }
