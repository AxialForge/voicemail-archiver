import Foundation

/// Reads the store that the Mac's Phone and FaceTime apps share. Apple does not document it:
/// see "Where the Mac keeps voicemail" in README.md. Read-only, always.
public struct VoicemailSource {
    public static let folder = "Library/Group Containers/group.com.apple.FaceTime/com.apple.facetimemessagestored"

    struct Item {
        let id: String, values: [String: SQLValue]
        /// Where the recording should be, best first, and the size Apple noted for it.
        let files: [URL], size: Int64?
        /// A recording kept inside the database, which Apple does for none so far.
        let inline: Data?
        let transcript: Data?

        func text(_ k: String) -> String? { if case .text(let s)? = values[k], !s.isEmpty { s } else { nil } }
        func int(_ k: String) -> Int64 { if case .int(let v)? = values[k] { v } else { 0 } }
        func double(_ k: String) -> Double? {
            switch values[k] {
            case .real(let v): v.isFinite ? v : nil
            case .int(let v): Double(v)
            default: nil
            }
        }
        /// Core Data counts seconds from 2001.
        func milliseconds(_ k: String) -> Int64? {
            guard let v = double(k), v > -978_307_200, v < 1e11 else { return nil }
            return Int64(((v + 978_307_200) * 1000).rounded())
        }
    }

    static let table = "ZSTOREDMESSAGE"
    static let needed: Set<String> = ["ZRECORDUUID", "ZFROM", "ZDATECREATED", "ZDURATION", "ZMAILBOXTYPE", "ZMESSAGETYPE", "ZMESSAGEFILE"]

    /// Every store on this Mac. There is one folder per Apple account.
    static func databases(home: String) throws -> [URL] {
        let root = URL(fileURLWithPath: home).appendingPathComponent(folder)
        let accounts: [String]
        do { accounts = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() } catch {
            // Without Full Disk Access macOS refuses. That is not the same as having no voicemail.
            let code = (error as NSError).code
            throw code == NSFileReadNoSuchFileError ? ArchiveError.sourceNotFound(root.path) : ArchiveError.noAccess(root.path)
        }
        var found: [URL] = []
        for name in accounts {
            let place = root.appendingPathComponent(name)
            // Files right in the folder count too, in case Apple drops the account level.
            let files = (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []
            found += files.filter { $0.hasPrefix("FaceTimeMessageStore") && $0.hasSuffix(".sqlitedb") }.sorted().map(place.appendingPathComponent)
            if name.hasPrefix("FaceTimeMessageStore"), name.hasSuffix(".sqlitedb") { found.append(place) }
        }
        guard !found.isEmpty else { throw ArchiveError.sourceNotFound(root.path + "/…/FaceTimeMessageStore-local.sqlitedb") }
        return found
    }

    static func items(home: String) throws -> [Item] {
        var out: [Item] = [], seen = Set<String>(), hasTable = false
        for url in try databases(home: home) {
            try withDatabase(url) { db in
                let columns = try db.columns(of: table)
                // Helper databases next to it may lack the table.
                guard !columns.isEmpty else { return }
                hasTable = true
                let missing = needed.subtracting(columns)
                guard missing.isEmpty else { throw ArchiveError.unsupportedSource(missing: missing.sorted()) }
                try db.each("SELECT * FROM \(table) ORDER BY ZDATECREATED, Z_PK") { row in
                    var values: [String: SQLValue] = [:]
                    for i in 0..<row.columnCount { values[row.columnName(i)] = row.value(i) }
                    let item = make(values, database: url)
                    if seen.insert(item.id).inserted { out.append(item) }
                }
            }
        }
        guard hasTable else { throw ArchiveError.unsupportedSource(missing: [table]) }
        return out
    }

    /// Normally the file itself. If the service that owns it left changes behind that cannot be read in place, a private copy.
    private static func withDatabase(_ url: URL, _ body: (Database) throws -> Void) throws {
        do {
            let db = try Database(path: url.path, mode: .foreign)
            _ = try db.integer("SELECT COUNT(*) FROM sqlite_master")
            // One moment in time for everything that is read.
            try db.execute("BEGIN")
            try body(db)
        } catch let first as DatabaseError {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("VoicemailArchiver-read-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: work) }
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let copy = work.appendingPathComponent("store.db")
                for end in ["", "-wal"] where FileManager.default.fileExists(atPath: url.path + end) {
                    try FileManager.default.copyItem(atPath: url.path + end, toPath: copy.path + end)
                }
                let db = try Database(path: copy.path)
                guard try db.rows("PRAGMA quick_check", [], { $0.text(0) }) == ["ok"] else { throw first }
                try body(db)
            } catch let e as ArchiveError { throw e } catch {
                if first.code == 23 || first.code == 14 { throw ArchiveError.noAccess(url.path) } // AUTH, CANTOPEN
                throw first
            }
        }
    }

    // MARK: One row

    private static func make(_ values: [String: SQLValue], database: URL) -> Item {
        let id = values["ZRECORDUUID"].flatMap(uuid) ?? "no-id-" + fallbackID(values)
        let folder = database.deletingLastPathComponent(), store = database.deletingPathExtension().lastPathComponent
        var files: [URL] = [], size: Int64?, inline: Data?
        switch values["ZMESSAGEFILE"] {
        case .blob(let d):
            if let r = Reference(d) {
                size = r.size
                files.append(folder.appendingPathComponent(".\(store)_SUPPORT/_FBF/\(r.name)"))
            } else if d.first == 2, let name = String(data: d.dropFirst().prefix { $0 != 0 }, encoding: .utf8), UUID(uuidString: name) != nil {
                files.append(folder.appendingPathComponent(".\(store)_SUPPORT/_EXTERNAL_DATA/\(name)")) // Core Data's usual way
            } else if d.count > 200 { inline = d.first == 1 ? d.dropFirst() : d }
        default: break
        }
        // The service also keeps readable copies, in folders named after the start of the ID.
        var transcript = ["ZTRANSCRIPTDATA", "ZTRANSCRIPT"].compactMap { key -> Data? in if case .blob(let d)? = values[key], !d.isEmpty { d } else { nil } }
        let assets = folder.appendingPathComponent("Assets/" + id.prefix(2))
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? []).sorted() where name.uppercased().contains(id) {
            let file = assets.appendingPathComponent(name)
            switch file.pathExtension.lowercased() {
            case "amr", "awb", "m4a", "caf", "wav", "mov", "mp4": files.append(file)
            case "transcript": if (Files.size(file) ?? .max) < 5_000_000, !isCloudOnly(file), let d = try? Data(contentsOf: file) { transcript.append(d) }
            default: break
            }
        }
        return Item(id: id, values: values, files: files, size: size, inline: inline, transcript: transcript.first { Transcript($0) != nil } ?? transcript.first)
    }

    private static func uuid(_ v: SQLValue) -> String? {
        switch v {
        case .blob(let d) where d.count == 16:
            let b = [UInt8](d)
            return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])).uuidString
        case .text(let s): return UUID(uuidString: s)?.uuidString
        default: return nil
        }
    }

    /// Date, caller and length together tell two voicemails apart well enough.
    private static func fallbackID(_ v: [String: SQLValue]) -> String {
        Fingerprint.of(["ZDATECREATED", "ZFROM", "ZDURATION"].map { "\(v[$0] ?? .null)" }.joined(separator: "|"))
    }

    /// A file that exists only in iCloud. Opening it would download it.
    static func isCloudOnly(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
    }
}

/// How Core Data points to a recording: 03 "###", the size in 8 bytes, the ID in 16 bytes, then the file's name.
struct Reference: Equatable {
    let size: Int64, name: String

    init?(_ d: Data) {
        let b = [UInt8](d)
        guard b.count >= 64, b.starts(with: [3, 0x23, 0x23, 0x23]) else { return nil }
        let size = (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[4 + $1]) << UInt64(8 * $1) }
        // The name must be an ID, so it can never lead out of the folder.
        guard size < 1 << 40, let name = String(bytes: b[28..<64], encoding: .utf8), UUID(uuidString: name) != nil else { return nil }
        (self.size, self.name) = (Int64(size), name)
    }
}

extension VoicemailSource {
    public enum State: Equatable, Sendable { case ready, noAccess, nothing }

    /// Whether the voicemails can be read. With `asksMac`, Full Disk Access is checked first, so that macOS never shows a question of its own.
    public static func state(home: String, asksMac: Bool) -> State {
        if asksMac, !hasFullDiskAccess() { return .noAccess }
        do { return try databases(home: home).isEmpty ? .nothing : .ready } catch ArchiveError.sourceNotFound { return .nothing } catch { return .noAccess }
    }

    /// Opens and closes a file that only programs with Full Disk Access may open. Nothing is read from it.
    /// Do not use the copy in the home folder: macOS 27 no longer has one.
    public static func hasFullDiskAccess() -> Bool {
        let file = Darwin.open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if file >= 0 { close(file); return true }
        return errno != EPERM && errno != EACCES // a missing file proves nothing
    }
}
