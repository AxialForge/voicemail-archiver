import Foundation

/// Apple's three mailboxes.
public enum Mailbox: Int64, Sendable, CaseIterable { case inbox = 0, spam = 1, deleted = 2 }

public struct Voicemail: Identifiable, Equatable, Sendable {
    public struct Recording: Equatable, Sendable { public let sha256: String, size: Int64, type: String }
    public let id: Int64, sourceID: String, isVideo: Bool
    public let caller: String?, recipient: String?
    public let receivedAt: Int64, duration: Double
    public let transcript: String?
    /// There is a transcript, but in a format this version cannot read.
    public let hasUnreadTranscript: Bool
    public let parts: [Transcript.Part]
    public let mailbox: Mailbox?
    public let isRead: Bool
    public let trashedAt: Int64?, goneAt: Int64?
    public let problem: String?
    /// The newest one.
    public let recording: Recording?
    public let isFavorite: Bool
    /// What this Mac wrote down, if Apple had nothing.
    public let own: OwnTranscript?

    /// Apple's words, or else this Mac's.
    public var words: String? { transcript ?? own.flatMap { $0.text.isEmpty ? nil : $0.text } }
    public var wordParts: [Transcript.Part] { transcript != nil ? parts : own?.parts ?? [] }
    public var isWrittenHere: Bool { transcript == nil && words != nil }
}

extension Archive {
    public struct Run: Identifiable, Equatable, Sendable {
        public let id: Int64, trigger: String, startedAt: Int64, finishedAt: Int64?, status: String
        public let newVoicemails: Int, changed: Int, newRecordings: Int, missingRecordings: Int, note: String?
        public var attempt: CheckSchedule.Attempt { .init(startedAt: Date(timeIntervalSince1970: Double(startedAt) / 1000), succeeded: status == "ok") }
    }

    public struct Status: Equatable, Sendable {
        public let archivedThrough: Int64?
        public let voicemails, withRecording, withTranscript, missingRecordings, goneButKept: Int
        /// Voicemails whose recording is exactly the same as another one's. It is stored once.
        public let identical: Int
        public let bytes: Int64
    }

    /// Newest first.
    public func voicemails() throws -> [Voicemail] {
        var recordings: [Int64: Voicemail.Recording] = [:]
        try db.each("SELECT voicemail_id, sha256, size, type FROM recording ORDER BY saved_at, rowid") {
            recordings[$0.int(0)] = .init(sha256: $0.text(1) ?? "", size: $0.int(2), type: $0.text(3) ?? "")
        }
        var own: [Int64: OwnTranscript] = [:]
        try db.each("SELECT voicemail_id, text, parts, confidence, problem FROM own_transcript") { r in
            let parts = r.text(2).flatMap { try? JSONDecoder().decode([Transcript.Part].self, from: Data($0.utf8)) } ?? []
            own[r.int(0)] = OwnTranscript(text: r.text(1) ?? "", parts: parts, confidence: r.isNull(3) ? nil : r.double(3), problem: r.text(4))
        }
        return try db.rows("""
            SELECT id, source_id, kind, caller, recipient, received_at, duration, transcript, transcript_data, mailbox, is_read, trashed_at, gone_at, problem,
                   EXISTS (SELECT 1 FROM favorite f WHERE f.voicemail_id = voicemail.id)
            FROM voicemail ORDER BY received_at DESC, id DESC
            """) { r in
            let data = r.blob(8)
            return Voicemail(id: r.int(0), sourceID: r.text(1) ?? "", isVideo: r.text(2) == "video", caller: r.text(3), recipient: r.text(4), receivedAt: r.int(5), duration: r.double(6),
                             transcript: r.text(7), hasUnreadTranscript: r.isNull(7) && data != nil && !data!.isEmpty, parts: Transcript(data)?.parts ?? [],
                             mailbox: Mailbox(rawValue: r.int(9)), isRead: r.int(10) != 0, trashedAt: r.optionalInt(11), goneAt: r.optionalInt(12), problem: r.text(13), recording: recordings[r.int(0)], isFavorite: r.int(14) == 1, own: own[r.int(0)])
        }
    }

    public func runs(limit: Int = 20) throws -> [Run] {
        try db.rows("SELECT id, trigger, started_at, finished_at, status, new_voicemails, changed, new_recordings, missing_recordings, note FROM run ORDER BY id DESC LIMIT ?", [.int(Int64(limit))]) {
            Run(id: $0.int(0), trigger: $0.text(1) ?? "", startedAt: $0.int(2), finishedAt: $0.optionalInt(3), status: $0.text(4) ?? "",
                newVoicemails: Int($0.int(5)), changed: Int($0.int(6)), newRecordings: Int($0.int(7)), missingRecordings: Int($0.int(8)), note: $0.text(9))
        }
    }

    public func status() throws -> Status {
        let all = try db.integer("SELECT COUNT(*) FROM voicemail"), with = try db.integer("SELECT COUNT(DISTINCT voicemail_id) FROM recording")
        return Status(archivedThrough: try db.first("SELECT started_at FROM run WHERE status = 'ok' ORDER BY id DESC LIMIT 1") { $0.int(0) },
                      voicemails: Int(all), withRecording: Int(with), withTranscript: Int(try db.integer("SELECT COUNT(*) FROM voicemail v WHERE transcript IS NOT NULL OR EXISTS (SELECT 1 FROM own_transcript o WHERE o.voicemail_id = v.id AND o.text <> '')")),
                      missingRecordings: Int(all - with), goneButKept: Int(try db.integer("SELECT COUNT(*) FROM voicemail WHERE gone_at IS NOT NULL")),
                      identical: Int(try db.integer("SELECT COUNT(*) - COUNT(DISTINCT sha256) FROM recording")),
                      bytes: try db.integer("SELECT COALESCE(SUM(size), 0) FROM (SELECT DISTINCT sha256, size FROM recording)"))
    }

    public func setFavorite(_ on: Bool, _ id: Int64) throws {
        if on { try db.run("INSERT OR IGNORE INTO favorite (voicemail_id, added_at) VALUES (?, ?)", .int(id), .int(nowMilliseconds())) }
        else { try db.run("DELETE FROM favorite WHERE voicemail_id = ?", .int(id)) }
        settle()
    }

    /// One phone number in any spelling, or an email address.
    public static func senderKey(_ s: String) -> String {
        if s.contains("@") { return s.lowercased() }
        let d = s.filter(\.isNumber)
        return d.count >= 10 ? String(d.suffix(10)) : d.isEmpty ? s.lowercased() : d
    }

    /// Reads every recording back and checks it. Returns what is wrong.
    public func verify() throws -> [String] {
        var out: [String] = try db.isSound() ? [] : ["The archive's database is damaged."]
        for (id, sha) in try db.rows("SELECT voicemail_id, sha256 FROM recording", [], { ($0.int(0), $0.text(1) ?? "") }) {
            do { try media.read(sha) { _ in } } catch { out.append("The recording of voicemail \(id) is damaged or missing.") }
        }
        return out
    }
}
