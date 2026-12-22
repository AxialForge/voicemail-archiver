import Foundation

public struct RunSummary: Equatable, Sendable {
    public var newVoicemails = 0, changed = 0, newRecordings = 0, missingRecordings = 0
    public var notes: [String] = []
}

/// Copies whatever is new from the Mac into the archive. Safe to run at any time, any number of times, and safe to kill.
public final class Importer {
    let archive: Archive, home: String
    private var db: Database { archive.db }
    var now: () -> Int64 = nowMilliseconds
    /// Tests throw from here to imitate a crash.
    var checkpoint: (String) throws -> Void = { _ in }

    public init(archive: Archive, home: String = NSHomeDirectory()) { (self.archive, self.home) = (archive, home) }

    @discardableResult
    public func run(trigger: String = "manual") throws -> RunSummary {
        let lock = try archive.lock()
        defer { withExtendedLifetime(lock) {} }
        archive.media.removeLeftovers()
        try db.run("UPDATE run SET status = 'interrupted' WHERE status = 'running'")
        try db.run("INSERT INTO run (trigger, started_at, status) VALUES (?, ?, 'running')", .text(trigger), .int(now()))
        let run = db.lastInsertID
        var summary = RunSummary()
        func record(_ status: String) throws {
            try db.run("UPDATE run SET status = ?, finished_at = ?, new_voicemails = ?, changed = ?, new_recordings = ?, missing_recordings = ?, note = ? WHERE id = ?",
                       .text(status), .int(now()), .int(Int64(summary.newVoicemails)), .int(Int64(summary.changed)), .int(Int64(summary.newRecordings)),
                       .int(Int64(summary.missingRecordings)), summary.notes.isEmpty ? .null : .text(summary.notes.joined(separator: "\n")), .int(run))
        }
        do {
            let items = try VoicemailSource.items(home: home)
            try save(items, run: run, &summary)
            try checkpoint("voicemails saved")
            try saveRecordings(items, &summary)
            try record("ok")
            archive.settle()
            return summary
        } catch {
            summary.notes.append("\(error)")
            try? record("failed")
            throw error
        }
    }

    private struct Known { let id: Int64, fingerprint: String, mailbox: Int64, gone: Bool }

    private func save(_ items: [VoicemailSource.Item], run: Int64, _ summary: inout RunSummary) throws {
        var known: [String: Known] = [:]
        try db.each("SELECT source_id, id, fingerprint, mailbox, gone_at IS NOT NULL FROM voicemail") {
            known[$0.text(0) ?? ""] = Known(id: $0.int(1), fingerprint: $0.text(2) ?? "", mailbox: $0.int(3), gone: $0.int(4) == 1)
        }
        var new = 0, changed = 0
        // All together or not at all.
        try db.transaction {
            for item in items {
                let raw = RawRow.json(item.values), data = item.transcript, words = Transcript(data)?.text
                let fingerprint = Fingerprint.of(raw + "|" + (data.map { hex($0) } ?? ""))
                let mailbox = item.int("ZMAILBOXTYPE"), trashed: SQLValue = mailbox == 2 ? .int(item.milliseconds("ZDATEDELETED") ?? now()) : .null
                if let old = known[item.id] {
                    if old.gone { try db.run("UPDATE voicemail SET gone_at = NULL WHERE id = ?", .int(old.id)) }
                    guard old.fingerprint != fingerprint else { continue }
                    try keepOldVersion(old.id, words: words, data: data)
                    // Being heard or moved to the trash is no reason for a new backup. New words are.
                    try db.run("UPDATE voicemail SET changed_at = ?1 WHERE id = ?2 AND (transcript_data IS NOT ?3 AND ?3 IS NOT NULL OR caller IS NOT ?4 AND ?4 IS NOT NULL)",
                               .int(now()), .int(old.id), data.map { .blob($0) } ?? .null, .optional(item.text("ZFROM")))
                    // A transcript or caller that Apple takes away stays here.
                    try db.run("""
                        UPDATE voicemail SET caller = COALESCE(?, caller), recipient = COALESCE(?, recipient), duration = MAX(duration, ?),
                          transcript = COALESCE(?, transcript), transcript_data = CASE WHEN ?4 IS NULL AND transcript IS NOT NULL THEN transcript_data ELSE COALESCE(?, transcript_data) END,
                          mailbox = ?, is_read = ?, trashed_at = CASE WHEN ? = 2 THEN COALESCE(CASE WHEN mailbox = 2 THEN trashed_at END, ?) END, fingerprint = ?, raw = ? WHERE id = ?
                        """, .optional(item.text("ZFROM")), .optional(item.text("ZRECIPIENT")), .real(item.double("ZDURATION") ?? 0),
                        .optional(words), data.map { .blob($0) } ?? .null, .int(mailbox), .int(item.int("ZISREAD")), .int(mailbox), trashed,
                        .text(fingerprint), .text(raw), .int(old.id))
                    changed += 1
                } else {
                    try db.run("""
                        INSERT INTO voicemail (source_id, kind, caller, recipient, received_at, duration, transcript, transcript_data, mailbox, is_read, trashed_at, problem, fingerprint, raw, first_run)
                        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                        """, .text(item.id), .text(Self.kind(item)), .optional(item.text("ZFROM")), .optional(item.text("ZRECIPIENT")),
                        .int(item.milliseconds("ZDATECREATED") ?? 0), .real(item.double("ZDURATION") ?? 0), .optional(words), data.map { .blob($0) } ?? .null,
                        .int(mailbox), .int(item.int("ZISREAD")), trashed, .text("not copied yet"), .text(fingerprint), .text(raw), .int(run))
                    new += 1
                }
            }
            // Archived, but no longer on this Mac: gone there, kept here.
            if items.isEmpty, !known.isEmpty {
                summary.notes.append("There is no voicemail on this Mac right now. It may still be syncing, so nothing was marked as gone.")
            } else {
                let here = Set(items.map(\.id))
                for (id, old) in known where !old.gone && !here.contains(id) { try db.run("UPDATE voicemail SET gone_at = ? WHERE id = ?", .int(now()), .int(old.id)) }
            }
            try checkpoint("before commit")
        }
        (summary.newVoicemails, summary.changed) = (new, changed)
    }

    private static func kind(_ item: VoicemailSource.Item) -> String {
        let type = item.text("ZFILETYPE") ?? ""
        if type.contains("movie") || type.contains("video") || type.contains("mpeg-4") && !type.contains("audio") { return "video" }
        if type.contains("audio") { return "voicemail" }
        return item.int("ZMESSAGETYPE") == 0 ? "video" : "voicemail"
    }

    private func keepOldVersion(_ id: Int64, words: String?, data: Data?) throws {
        guard let old = try db.first("SELECT transcript, transcript_data, raw FROM voicemail WHERE id = ?", [.int(id)], { ($0.text(0), $0.blob(1), $0.text(2) ?? "{}") }),
              let before = old.1, let data, data != before else { return }
        try db.run("INSERT INTO voicemail_version (voicemail_id, replaced_at, transcript, transcript_data, raw) VALUES (?,?,?,?,?)",
                   .int(id), .int(now()), .optional(old.0), .blob(before), .text(old.2))
    }

    // MARK: Recordings

    private func saveRecordings(_ items: [VoicemailSource.Item], _ summary: inout RunSummary) throws {
        struct Row { let id: Int64, size: Int64? }
        var rows: [String: Row] = [:]
        try db.each("SELECT v.source_id, v.id, (SELECT r.size FROM recording r WHERE r.voicemail_id = v.id ORDER BY saved_at DESC LIMIT 1) FROM voicemail v") {
            rows[$0.text(0) ?? ""] = Row(id: $0.int(1), size: $0.optionalInt(2))
        }
        for item in items {
            // Another recording for the same voicemail would have another size.
            guard let row = rows[item.id], row.size == nil || item.size != nil && item.size != row.size else { continue }
            var stored: MediaStore.Stored?, type = "", problem: String?
            do { (stored, type) = try store(item) } catch let e as MediaStore.SourceUnreadable { problem = e.reason }
            // The file is on disk before its row is written, so a crash here only repeats work.
            if let stored {
                try db.transaction {
                    try db.run("INSERT OR IGNORE INTO recording (voicemail_id, sha256, size, type, saved_at) VALUES (?,?,?,?,?)",
                               .int(row.id), .text(stored.sha256), .int(stored.size), .text(type), .int(now()))
                    try db.run("UPDATE voicemail SET problem = NULL WHERE id = ?", .int(row.id))
                }
                summary.newRecordings += 1
            } else if row.size == nil { try db.run("UPDATE voicemail SET problem = ? WHERE id = ?", .optional(problem), .int(row.id)) }
            try checkpoint("recording saved")
        }
        summary.missingRecordings = Int(try db.integer("SELECT COUNT(*) FROM voicemail v WHERE NOT EXISTS (SELECT 1 FROM recording r WHERE r.voicemail_id = v.id)"))
    }

    private func store(_ item: VoicemailSource.Item) throws -> (MediaStore.Stored, String) {
        if let data = item.inline {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("VoicemailArchiver-inline-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: work) }
            guard FileManager.default.createFile(atPath: work.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw ArchiveError.cannotWrite(work.path) }
            return (try archive.media.store(work), SoundType.of(work) ?? "bin")
        }
        guard !item.files.isEmpty else { throw MediaStore.SourceUnreadable(reason: "no recording listed") }
        var reason = "not on this Mac"
        for file in item.files {
            guard let size = Files.size(file) else { continue }
            if VoicemailSource.isCloudOnly(file) { reason = "only in iCloud"; continue }
            // Apple notes the full size, so a half-downloaded file is noticed.
            if size == 0 || item.size != nil && item.size != size { reason = "not complete yet"; continue }
            guard let type = SoundType.of(file) else { reason = "in a format this version does not know"; continue }
            return (try archive.media.store(file), type)
        }
        throw MediaStore.SourceUnreadable(reason: reason)
    }
}

/// The real format, from the first bytes. Apple's files have no extension.
public enum SoundType {
    static func of(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url), let d = try? h.read(upToCount: 16) else { return nil }
        try? h.close()
        return of(d)
    }

    static func of(_ d: Data) -> String? {
        let b = [UInt8](d)
        func has(_ s: String, at i: Int = 0) -> Bool { b.count >= i + s.utf8.count && Array(b[i..<(i + s.utf8.count)]) == Array(s.utf8) }
        if has("#!AMR-WB\n") { return "awb" }
        if has("#!AMR\n") { return "amr" }
        if has("caff") { return "caf" }
        if has("RIFF"), has("WAVE", at: 8) { return "wav" }
        if has("ftyp", at: 4) { return has("M4A", at: 8) ? "m4a" : has("qt", at: 8) ? "mov" : "mp4" }
        if has("moov", at: 4) || has("wide", at: 4) || has("mdat", at: 4) || has("free", at: 4) { return "mov" }
        if has("ID3") || b.count > 1 && b[0] == 0xFF && b[1] & 0xE0 == 0xE0 { return "mp3" }
        return nil
    }
}
