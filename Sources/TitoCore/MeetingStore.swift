import Foundation
import SQLite3

public enum MeetingStoreError: Error, CustomStringConvertible {
    case sqlite(String)

    public var description: String {
        switch self {
        case .sqlite(let message): "Meeting database error: \(message)"
        }
    }
}

/// Saved meetings, in one SQLite file in Tito's own folder.
///
/// Each meeting is one row holding the whole record as JSON (easy to sync later), plus a
/// full-text index over its title, transcript and answers for search.
public final class MeetingStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// `path` is a file path, or ":memory:" for tests.
    public init(path: String) throws {
        guard sqlite3_open(path, &db) == SQLITE_OK else {
            throw MeetingStoreError.sqlite("couldn't open \(path)")
        }
        // secure_delete: a deleted meeting's text is overwritten, not left in free pages of the
        // file where a raw read could still find it (security review, 8 Dec).
        try exec("""
            PRAGMA secure_delete = ON;
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS meetings (
                id TEXT PRIMARY KEY, title TEXT NOT NULL, started_at REAL NOT NULL,
                duration REAL NOT NULL, answer_count INTEGER NOT NULL, body TEXT NOT NULL);
            CREATE VIRTUAL TABLE IF NOT EXISTS meeting_search USING fts5(id UNINDEXED, title, transcript, answers);
            """)
        // A schema version, so a later change can tell old databases from new and migrate them.
        // Version 1 is the layout above. (There was none before 26 Nov.)
        if try schemaVersion() == 0 { try exec("PRAGMA user_version = \(Self.currentSchema);") }
    }

    public static let currentSchema: Int32 = 1

    public func schemaVersion() throws -> Int32 {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &statement, nil) == SQLITE_OK else {
            throw MeetingStoreError.sqlite("couldn't read the schema version")
        }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_int(statement, 0) : 0
    }

    deinit {
        sqlite3_close(db)
    }

    public func save(_ record: MeetingRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body = String(decoding: try encoder.encode(record), as: UTF8.self)
        let id = record.id.uuidString
        try locked {
            try exec("BEGIN")
            do {
                try run("INSERT OR REPLACE INTO meetings VALUES (?, ?, ?, ?, ?, ?)",
                        [.text(id), .text(record.title), .double(record.startedAt.timeIntervalSince1970),
                         .double(record.duration), .int(record.answers.count), .text(body)])
                try run("DELETE FROM meeting_search WHERE id = ?", [.text(id)])
                let answers = record.answers.map { [$0.question ?? "", $0.subject, $0.markdown ?? ""].joined(separator: " ") }
                    + [record.notes?.markdown ?? ""]   // notes are found by search too
                try run("INSERT INTO meeting_search VALUES (?, ?, ?, ?)",
                        [.text(id), .text(record.title), .text(record.lines.map(\.text).joined(separator: " ")),
                         .text(answers.joined(separator: " "))])
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
        }
    }

    /// Newest first.
    public func list() throws -> [MeetingSummary] {
        try locked {
            try query("SELECT id, title, started_at, duration, answer_count FROM meetings ORDER BY started_at DESC", [], row: summary)
        }
    }

    /// How many meetings are saved, without loading them.
    public func count() throws -> Int {
        try locked {
            try query("SELECT COUNT(*) FROM meetings", []) { stmt in Int(sqlite3_column_int64(stmt, 0)) }
        }.first ?? 0
    }

    public func load(_ id: UUID) throws -> MeetingRecord? {
        let bodies = try locked {
            try query("SELECT body FROM meetings WHERE id = ?", [.text(id.uuidString)]) { stmt in
                String(cString: sqlite3_column_text(stmt, 0))
            }
        }
        guard let body = bodies.first else { return nil }
        return try JSONDecoder().decode(MeetingRecord.self, from: Data(body.utf8))
    }

    /// Every word must appear (as a word or the start of one) in the title, transcript or answers.
    public func search(_ text: String) throws -> [MeetingSummary] {
        let operators: Set<String> = ["and", "or", "not", "near"]
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !operators.contains($0) }
        guard !words.isEmpty else { return [] }
        let match = words.map { "\"\($0)\"*" }.joined(separator: " ")
        return try locked {
            try query("""
                SELECT m.id, m.title, m.started_at, m.duration, m.answer_count
                FROM meeting_search s JOIN meetings m ON m.id = s.id
                WHERE meeting_search MATCH ? ORDER BY m.started_at DESC
                """, [.text(match)], row: summary)
        }
    }

    public func delete(_ id: UUID) throws {
        try locked {
            try run("DELETE FROM meetings WHERE id = ?", [.text(id.uuidString)])
            try run("DELETE FROM meeting_search WHERE id = ?", [.text(id.uuidString)])
        }
    }

    // MARK: - SQLite plumbing

    private enum Value {
        case text(String)
        case double(Double)
        case int(Int)
    }

    private func summary(_ stmt: OpaquePointer) -> MeetingSummary {
        MeetingSummary(
            id: UUID(uuidString: String(cString: sqlite3_column_text(stmt, 0))) ?? UUID(),
            title: String(cString: sqlite3_column_text(stmt, 1)),
            startedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
            duration: sqlite3_column_double(stmt, 3),
            answerCount: Int(sqlite3_column_int64(stmt, 4))
        )
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(error)
            throw MeetingStoreError.sqlite(message)
        }
    }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw MeetingStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case .text(let s): sqlite3_bind_text(stmt, index, s, -1, Self.transient)
            case .double(let d): sqlite3_bind_double(stmt, index, d)
            case .int(let n): sqlite3_bind_int64(stmt, index, Int64(n))
            }
        }
        return stmt
    }

    private func run(_ sql: String, _ values: [Value]) throws {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw MeetingStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func query<T>(_ sql: String, _ values: [Value], row: (OpaquePointer) -> T) throws -> [T] {
        let stmt = try prepare(sql, values)
        defer { sqlite3_finalize(stmt) }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW { rows.append(row(stmt)) } else if rc == SQLITE_DONE { break } else {
                throw MeetingStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
        }
        return rows
    }
}
