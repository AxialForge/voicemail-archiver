import Foundation
import SQLite3

public struct ReadError: Error { public let message: String }

/// Reads someone else's SQLite file without creating, changing or removing anything next to it.
///
/// A normal read-only connection may still create "-shm" and "-wal" files. `readonly_shm` and `immutable` prevent that.
final class ReadOnlyDatabase {
    private var handle: OpaquePointer?
    /// True if changes that Apple's program has not merged yet could not be read.
    private(set) var mayBeStale = false
    private var deadline = Date.distantFuture

    static func looksLikeSQLite(_ path: String) -> Bool { FileKind.header(path).starts(with: Array("SQLite format 3\0".utf8)) }

    init(path: String) throws {
        var wal = stat()
        let hasWal = lstat(path + "-wal", &wal) == 0 && wal.st_size > 0
        if hasWal, open(path, "readonly_shm=1") { return }
        guard open(path, "immutable=1") else { throw ReadError(message: "could not be read as a database") }
        mayBeStale = hasWal
    }

    deinit { sqlite3_close_v2(handle) }

    private func open(_ path: String, _ option: String) -> Bool {
        let safe = path.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(.init(charactersIn: "/-._~"))) ?? path
        let ok = sqlite3_open_v2("file:\(safe)?mode=ro&\(option)", &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK
        if ok {
            sqlite3_busy_timeout(handle, 2_000)
            // Runs every few thousand steps, and stops a query that takes too long.
            sqlite3_progress_handler(handle, 10_000, { context in
                Unmanaged<ReadOnlyDatabase>.fromOpaque(context!).takeUnretainedValue().deadline < Date() ? 1 : 0
            }, Unmanaged.passUnretained(self).toOpaque())
            if (try? each("SELECT count(*) FROM sqlite_master") { _ in }) != nil { return true }
        }
        sqlite3_close_v2(handle)
        handle = nil
        return false
    }

    struct Row {
        let statement: OpaquePointer
        func int(_ i: Int32) -> Int64? { sqlite3_column_type(statement, i) == SQLITE_NULL ? nil : sqlite3_column_int64(statement, i) }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
    }

    func each(_ sql: String, seconds: Double = 15, _ body: (Row) -> Void) throws {
        deadline = Date().addingTimeInterval(seconds)
        defer { deadline = .distantFuture }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ReadError(message: "a query failed (code \(sqlite3_extended_errcode(handle)))")
        }
        defer { sqlite3_finalize(statement) }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW { body(Row(statement: statement)); continue }
            if code == SQLITE_DONE { return }
            throw ReadError(message: code == SQLITE_INTERRUPT ? "took too long" : "a query failed (code \(code))")
        }
    }

    func number(_ sql: String) throws -> Int64 {
        var out: Int64 = 0
        try each(sql) { out = $0.int(0) ?? 0 }
        return out
    }

    static func quote(_ name: String) -> String { "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
}

enum FileKind {
    /// The first bytes, enough to tell the format. Never call this for a file that exists only in iCloud: it would download it.
    static func header(_ path: String) -> [UInt8] {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return [] }
        defer { close(file) }
        var bytes = [UInt8](repeating: 0, count: 16)
        let count = read(file, &bytes, 16)
        return Array(bytes.prefix(max(0, count)))
    }

    static func sniff(_ path: String) -> String {
        let h = header(path)
        func has(_ text: String, at: Int = 0) -> Bool { h.dropFirst(at).starts(with: Array(text.utf8)) }
        if has("SQLite format 3") { return "database" }
        if has("#!AMR") { return "amr (no extension)" }
        if has("caff") { return "caf (no extension)" }
        if has("RIFF") { return "wav (no extension)" }
        if has("M4A", at: 8) { return "m4a (no extension)" }
        if has("ftyp", at: 4) { return "mp4 or mov (no extension)" }
        if has("bplist") { return "plist (no extension)" }
        if h.starts(with: [0xFF, 0xD8, 0xFF]) || has("PNG", at: 1) { return "picture (no extension)" }
        return "other"
    }
}
