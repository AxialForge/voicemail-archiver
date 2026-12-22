import Foundation
import UniformTypeIdentifiers

/// What was found in one place, as counts.
public struct VoicemailCount: Equatable {
    public var place: String
    /// Rows in the store. For the Mac's store this includes FaceTime video messages.
    public var rows = 0
    /// Rows whose sound (or video) is really on this Mac.
    public var withRecording = 0
    public var withTranscript = 0
    public var deleted = 0
    public var spam: Int?
}

/// Describes a database: table names, column names, row counts. Never a value.
struct DatabaseReport {
    var lines: [String] = []
    var found: VoicemailCount?

    private struct Table { let name: String; let columns: [(name: String, type: String)] }

    /// - Parameter files: for iPhone backups, the names next to the database, as they were on the phone.
    init(path: String, label: String, home: String, files: Set<String>? = nil) {
        do {
            let db = try ReadOnlyDatabase(path: path)
            var tables: [Table] = []
            var names: [String] = []
            try db.each("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name") { names.append($0.text(0) ?? "") }
            for name in names {
                var columns: [(String, String)] = []
                try? db.each("PRAGMA table_info(\(ReadOnlyDatabase.quote(name)))") { columns.append(($0.text(1) ?? "", $0.text(2) ?? "")) }
                tables.append(Table(name: name, columns: columns))
            }
            if db.mayBeStale { lines.append("Its newest changes could not be read, so counts may be a little low.") }
            for table in tables {
                let count = (try? db.number("SELECT count(*) FROM \(ReadOnlyDatabase.quote(table.name))")).map { "\($0) rows" } ?? "rows not counted"
                var line = "table \(Redactor.identifier(table.name)), \(count)"
                if !Self.isBookkeeping(table.name) {
                    line += ": " + table.columns.map { Redactor.identifier($0.name) + Self.type($0.type) }.joined(separator: ", ")
                }
                lines.append(line)
            }
            for table in tables {
                let columns = Set(table.columns.map { $0.name.uppercased() })
                do {
                    if columns.isSuperset(of: ["ZMESSAGEFILE", "ZMAILBOXTYPE"]) {
                        try macStore(db, table.name, columns, path: path, label: label, home: home)
                    } else if table.name.lowercased() == "voicemail", columns.contains("FLAGS") {
                        try phoneStore(db, table.name, columns, path: path, label: label, files: files)
                    }
                } catch { lines.append("The voicemail table could not be counted: \((error as? ReadError)?.message ?? "unknown reason").") }
            }
        } catch { lines.append((error as? ReadError)?.message ?? "could not be read") }
    }

    /// Core Data and iCloud keep dozens of their own tables. Their columns say nothing about voicemail.
    private static func isBookkeeping(_ name: String) -> Bool {
        ["ANSCK", "ACHANGE", "ATRANSACTION", "sqlite_", "Z_"].contains { name.hasPrefix($0) }
    }

    private static func type(_ text: String) -> String {
        let clean = text.uppercased().filter { $0.isASCII && $0.isLetter }
        return clean.isEmpty || clean.count > 20 ? "" : " " + clean
    }

    /// The store that the Mac's Phone and FaceTime apps use.
    private mutating func macStore(_ db: ReadOnlyDatabase, _ table: String, _ columns: Set<String>, path: String, label: String, home: String) throws {
        let from = "FROM " + ReadOnlyDatabase.quote(table)
        func count(_ column: String, _ rule: String) throws -> Int {
            columns.contains(column) ? Int(try db.number("SELECT count(*) \(from) WHERE \(rule)")) : 0
        }
        var result = VoicemailCount(place: label, rows: Int(try db.number("SELECT count(*) \(from)")))

        // Core Data marks a recording kept inside the database with a first byte of 1,
        // and one kept as a separate file with a 2 followed by the file's name.
        let store = (path as NSString).lastPathComponent
        let outside = (path as NSString).deletingLastPathComponent + "/." + (store as NSString).deletingPathExtension + "_SUPPORT/_EXTERNAL_DATA/"
        var inside = 0, insideBytes: Int64 = 0, separate = 0, separateBytes: Int64 = 0, absent = 0, cloud = 0
        try db.each("""
            SELECT typeof(ZMESSAGEFILE), length(ZMESSAGEFILE), hex(substr(ZMESSAGEFILE, 1, 1)),
                   CASE WHEN length(ZMESSAGEFILE) < 4096 THEN CAST(substr(ZMESSAGEFILE, 2) AS TEXT) END,
                   CASE WHEN typeof(ZMESSAGEFILE) = 'text' THEN ZMESSAGEFILE END
            \(from) WHERE ZMESSAGEFILE IS NOT NULL
            """) { row in
            var file: String?
            if let address = row.text(4) {
                // An address of a file. Only files in this home folder are looked at.
                let target = URL(string: address).flatMap { $0.isFileURL ? $0.path : nil } ?? address
                file = target.hasPrefix(home + "/") && !target.contains("/../") ? target : nil
            } else if row.text(2) == "02" {
                file = row.text(3).flatMap { UUID(uuidString: $0) == nil ? nil : outside + $0 }
            } else {
                inside += 1; insideBytes += row.int(1) ?? 0; return
            }
            var info = stat()
            guard let file, lstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { absent += 1; return }
            if FolderScan.isCloudOnly(info) { cloud += 1; return }
            separate += 1; separateBytes += Int64(info.st_size)
        }
        result.withRecording = inside + separate
        let transcript = ["ZTRANSCRIPTDATA", "ZTRANSCRIPT"].filter(columns.contains).map { "\($0) IS NOT NULL" }.joined(separator: " OR ")
        if !transcript.isEmpty { result.withTranscript = Int(try db.number("SELECT count(*) \(from) WHERE \(transcript)")) }
        result.deleted = try count("ZDATEDELETED", "ZDATEDELETED IS NOT NULL")

        lines.append("VOICEMAIL TABLE \(Redactor.identifier(table)): \(result.rows) rows")
        lines.append("  recording inside the database: \(inside), \(sizeText(insideBytes))")
        lines.append("  recording as a separate file: \(separate), \(sizeText(separateBytes))")
        lines.append("  recording named but not on this Mac: \(absent + cloud)")
        lines.append("  no recording: \(result.rows - inside - separate - absent - cloud)")
        lines.append("  with a transcript: \(result.withTranscript); with a deletion date: \(result.deleted)")
        lines.append("  with a caller: \(try count("ZFROM", "ZFROM IS NOT NULL")); with a date: \(try count("ZDATECREATED", "ZDATECREATED IS NOT NULL")); with a length: \(try count("ZDURATION", "ZDURATION > 0"))")
        for column in ["ZMAILBOXTYPE", "ZMESSAGETYPE", "ZTRANSCRIPTIONSTATUS"] where columns.contains(column) {
            lines.append("  \(column) codes: " + (try codes(db, column, from)))
        }
        if columns.contains("ZFILETYPE") {
            var kinds: [String: Int64] = [:]
            try db.each("SELECT ZFILETYPE, count(*) \(from) GROUP BY 1") { kinds[Self.kind($0.text(0)), default: 0] += $0.int(1) ?? 0 }
            lines.append("  file formats: " + kinds.sorted { $0.key < $1.key }.map { "\($0.key) x \($0.value)" }.joined(separator: "; "))
        }
        found = result
    }

    /// The iPhone's own voicemail database, as found in a backup.
    private mutating func phoneStore(_ db: ReadOnlyDatabase, _ table: String, _ columns: Set<String>, path: String, label: String, files: Set<String>?) throws {
        let from = "FROM " + ReadOnlyDatabase.quote(table)
        var result = VoicemailCount(place: label, rows: Int(try db.number("SELECT count(*) \(from)")))
        // These two meanings come from another developer's findings and are not confirmed by Apple.
        result.deleted = Int(try db.number("SELECT count(*) \(from) WHERE flags & 8"))
        result.spam = Int(try db.number("SELECT count(*) \(from) WHERE flags & 128 AND NOT flags & 8"))
        let folder = (path as NSString).deletingLastPathComponent
        func exists(_ name: String) -> Bool { files?.contains(name) ?? (access(folder + "/" + name, F_OK) == 0) }
        var sound = 0, transcript = 0
        try db.each("SELECT ROWID \(from)") { row in
            let id = row.int(0) ?? 0
            if Redactor.audioTypes.contains(where: { exists("\(id).\($0)") }) { sound += 1 }
            if exists("\(id).transcript") { transcript += 1 }
        }
        result.withRecording = sound
        result.withTranscript = transcript
        lines.append("VOICEMAIL TABLE \(Redactor.identifier(table)): \(result.rows) rows")
        lines.append("  with a recording: \(sound); with a transcript: \(transcript)")
        lines.append("  marked deleted (flag 8): \(result.deleted); marked spam (flag 128, not deleted): \(result.spam ?? 0)")
        lines.append("  flags codes: " + (try codes(db, "flags", from)))
        found = result
    }

    /// Small whole numbers that Apple uses as codes, with how often each occurs.
    private func codes(_ db: ReadOnlyDatabase, _ column: String, _ from: String) throws -> String {
        var out: [String] = []
        try db.each("SELECT \(column), count(*) \(from) GROUP BY 1 ORDER BY 1 LIMIT 40") { row in
            let code = row.int(0).map { (-9_999...9_999).contains($0) ? String($0) : "large" } ?? "empty"
            out.append("\(code) x \(row.int(1) ?? 0)")
        }
        return out.isEmpty ? "none" : out.joined(separator: "; ")
    }

    /// Only formats that macOS knows are named.
    private static func kind(_ text: String?) -> String {
        guard let text else { return "empty" }
        guard let type = UTType(text) ?? UTType(filenameExtension: text) ?? UTType(mimeType: text), type.isDeclared else { return "unknown format" }
        return type.identifier + (type.conforms(to: .audio) ? " (sound)" : type.conforms(to: .movie) ? " (video)" : "")
    }
}
