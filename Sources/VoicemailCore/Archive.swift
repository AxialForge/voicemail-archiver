import CryptoKit
import Foundation

/// One archive folder: `archive.db` (encrypted), `media/` (encrypted), `archive.json` (its ID, not secret).
public final class Archive {
    public let folder: URL
    public let id: String
    public let db: Database
    public let media: MediaStore
    let databaseKey: Data

    static let schemaVersion: Int64 = 3
    private static let info = "archive.json"

    /// Creates an archive and saves its key. Show `key.recoveryKey` to the user once.
    public static func create(at folder: URL, keyStore: (String) -> KeyStore) throws -> (archive: Archive, key: MasterKey) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { throw ArchiveError.cannotWrite(folder.path) }
        guard !exists(at: folder), !FileManager.default.fileExists(atPath: folder.appendingPathComponent("archive.db").path)
        else { throw ArchiveError.archiveExists(folder.path) }
        let id = UUID().uuidString, key = MasterKey()
        try keyStore(id).save(key)
        // The ID is written before the database, so an interrupted setup can still be opened.
        do {
            try JSONSerialization.data(withJSONObject: ["id": id, "format": 1, "kind": "voicemail"], options: [.sortedKeys])
                .write(to: folder.appendingPathComponent(info), options: .atomic)
        } catch { throw ArchiveError.cannotWrite(folder.path) }
        return (try Archive(folder: folder, id: id, key: key), key)
    }

    /// Message Archiver uses the same file name, so the kind counts too.
    public static func exists(at folder: URL) -> Bool { (try? archiveID(at: folder)) != nil }

    public static func open(at folder: URL, keyStore: (String) -> KeyStore) throws -> Archive {
        let id = try archiveID(at: folder)
        guard let key = try keyStore(id).load() else { throw ArchiveError.keyMissing }
        return try Archive(folder: folder, id: id, key: key)
    }

    public static func open(at folder: URL, key: MasterKey) throws -> Archive {
        try Archive(folder: folder, id: archiveID(at: folder), key: key)
    }

    private static func archiveID(at folder: URL) throws -> String {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(info)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["kind"] as? String == "voicemail", let id = object["id"] as? String
        else { throw ArchiveError.sourceNotFound(folder.path) }
        return id
    }

    private init(folder: URL, id: String, key: MasterKey) throws {
        self.folder = folder
        self.id = id
        let path = folder.appendingPathComponent("archive.db").path
        databaseKey = key.databaseKey
        db = try Database(path: path, key: databaseKey)
        do { _ = try db.integer("SELECT COUNT(*) FROM sqlite_master") } catch let e as DatabaseError where e.code == 26 { // NOTADB
            throw ArchiveError.wrongKey
        }
        chmod(path, 0o600)
        media = try MediaStore(root: folder.appendingPathComponent("media"), key: key)
        try db.execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL; PRAGMA foreign_keys = ON")
        let version = try db.integer("PRAGMA user_version")
        guard version <= Self.schemaVersion else { throw ArchiveError.newerArchive(version) }
        if version < 1 { try db.transaction { try db.execute(Self.schema1 + "PRAGMA user_version = 1;") } }
        if version < 2 { try db.transaction { try db.execute(Self.schema2 + "PRAGMA user_version = 2;") } }
        if version < 3 { try db.transaction { try db.execute(Self.schema3 + "PRAGMA user_version = 3;") } }
        // Later formats: add `if version < 4 { ... }`. Never edit an older step: real archives use them.
    }

    /// Moves everything from "archive.db-wal" into "archive.db", so that the main file alone is complete.
    /// SQLite does this by itself only after thousands of changes. If someone is reading right now, the next time will do.
    public func settle() {
        try? db.execute("PRAGMA busy_timeout = 300")
        _ = try? db.rows("PRAGMA wal_checkpoint(TRUNCATE)") { $0.int(0) }
        try? db.execute("PRAGMA busy_timeout = 10000")
    }

    /// One writer at a time, across processes. Released when dropped, or when the process dies.
    func lock() throws -> AnyObject {
        final class Lock { let fd: Int32; init(_ fd: Int32) { self.fd = fd }; deinit { close(fd) } }
        let fd = Darwin.open(folder.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ArchiveError.cannotWrite(folder.path) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ArchiveError.alreadyRunning }
        return Lock(fd)
    }

    static let schema3 = """
    -- Words this Mac wrote down itself. It can always be made again, so it needs no history. `sha256` is the recording it was made from.
    CREATE TABLE own_transcript (
      voicemail_id INTEGER PRIMARY KEY REFERENCES voicemail(id), sha256 TEXT NOT NULL, text TEXT NOT NULL, parts TEXT NOT NULL,
      confidence REAL, problem TEXT, made_at INTEGER NOT NULL);

    """

    static let schema2 = """
    -- When the words or the caller last changed here. A backup from before that moment does not have them.
    ALTER TABLE voicemail ADD COLUMN changed_at INTEGER;
    CREATE TABLE favorite (voicemail_id INTEGER PRIMARY KEY REFERENCES voicemail(id), added_at INTEGER NOT NULL);

    """

    static let schema1 = """
    CREATE TABLE run (
      id INTEGER PRIMARY KEY, trigger TEXT NOT NULL, started_at INTEGER NOT NULL, finished_at INTEGER, status TEXT NOT NULL,
      new_voicemails INTEGER NOT NULL DEFAULT 0, changed INTEGER NOT NULL DEFAULT 0, new_recordings INTEGER NOT NULL DEFAULT 0,
      missing_recordings INTEGER NOT NULL DEFAULT 0, note TEXT);

    -- All times are Unix milliseconds. `mailbox` is Apple's number: 0 inbox, 1 junk, 2 trash.
    CREATE TABLE voicemail (
      id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, kind TEXT NOT NULL,
      caller TEXT, recipient TEXT, received_at INTEGER NOT NULL, duration REAL NOT NULL,
      transcript TEXT, transcript_data BLOB,
      mailbox INTEGER NOT NULL, is_read INTEGER NOT NULL,
      trashed_at INTEGER,   -- when Apple says it was deleted, or when a check first saw it in the trash
      gone_at INTEGER,      -- when a check first found it missing from this Mac
      problem TEXT,         -- why there is no recording yet
      fingerprint TEXT NOT NULL, raw TEXT NOT NULL, first_run INTEGER NOT NULL REFERENCES run(id));
    CREATE INDEX voicemail_order ON voicemail(received_at);

    -- Normally one per voicemail. If Apple ever replaces a recording, both are kept.
    CREATE TABLE recording (
      voicemail_id INTEGER NOT NULL REFERENCES voicemail(id), sha256 TEXT NOT NULL, size INTEGER NOT NULL,
      type TEXT NOT NULL, saved_at INTEGER NOT NULL, PRIMARY KEY (voicemail_id, sha256));
    CREATE TABLE voicemail_version (
      id INTEGER PRIMARY KEY, voicemail_id INTEGER NOT NULL REFERENCES voicemail(id), replaced_at INTEGER NOT NULL,
      transcript TEXT, transcript_data BLOB, raw TEXT NOT NULL);

    -- The archive never loses history, even if app code has a bug.
    CREATE TRIGGER voicemail_keep BEFORE DELETE ON voicemail BEGIN SELECT RAISE(ABORT, 'archived voicemails cannot be deleted'); END;
    CREATE TRIGGER recording_keep BEFORE DELETE ON recording BEGIN SELECT RAISE(ABORT, 'archived recordings cannot be deleted'); END;
    CREATE TRIGGER version_keep BEFORE DELETE ON voicemail_version BEGIN SELECT RAISE(ABORT, 'archived versions cannot be deleted'); END;

    """
}

func nowMilliseconds() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

enum Fingerprint {
    static func of(_ text: String) -> String { hex(SHA256.hash(data: Data(text.utf8)).prefix(16)) }
}

/// Every original field, so a parsing mistake can be repaired later.
enum RawRow {
    static func json(_ values: [String: SQLValue]) -> String {
        var object: [String: Any] = [:]
        for (k, v) in values {
            switch v {
            case .null: continue
            case .int(let x): object[k] = x
            case .real(let x): if x.isFinite { object[k] = x }
            case .text(let s): object[k] = s
            // A recording kept inside the database is stored as a recording, not here.
            case .blob(let d): object[k] = d.count > 1_000_000 ? ["bytes": d.count] : ["base64": d.base64EncodedString()]
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
