import Foundation

/// Words this Mac wrote down itself, for a voicemail that came without a transcript.
/// Kept apart from Apple's: if one arrives later, Apple's is shown.
public struct OwnTranscript: Equatable, Sendable {
    /// Empty if no words were heard.
    public let text: String
    public let parts: [Transcript.Part]
    /// 0 to 1, how sure the speech model was on average.
    public let confidence: Double?
    /// Why it could not be written.
    public let problem: String?

    public init(parts: [Transcript.Part], confidence: Double?) {
        let clean = parts.map { Transcript.Part(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), start: $0.start) }.filter { !$0.text.isEmpty }
        (self.parts, text, self.confidence, problem) = (clean, clean.map(\.text).joined(separator: " "), confidence, nil)
    }
    init(text: String, parts: [Transcript.Part], confidence: Double?, problem: String?) { (self.text, self.parts, self.confidence, self.problem) = (text, parts, confidence, problem) }
}

extension Archive {
    /// Voicemails with a recording, without words from Apple, that this Mac has not tried yet.
    func withoutTranscript(only id: Int64? = nil) throws -> [(id: Int64, sha256: String)] {
        try db.rows("""
            SELECT v.id, (SELECT r.sha256 FROM recording r WHERE r.voicemail_id = v.id ORDER BY r.saved_at DESC, r.rowid DESC LIMIT 1) AS sha
            FROM voicemail v WHERE v.transcript IS NULL AND sha IS NOT NULL
              AND CASE WHEN ?1 IS NULL THEN NOT EXISTS (SELECT 1 FROM own_transcript o WHERE o.voicemail_id = v.id AND o.sha256 = sha) ELSE v.id = ?1 END
            ORDER BY v.received_at DESC
            """, [id.map { .int($0) } ?? .null]) { ($0.int(0), $0.text(1) ?? "") }
    }

    func save(_ t: OwnTranscript, for id: Int64, sha256: String) throws {
        let parts = String(decoding: (try? JSONEncoder().encode(t.parts)) ?? Data("[]".utf8), as: UTF8.self)
        try db.run("INSERT OR REPLACE INTO own_transcript (voicemail_id, sha256, text, parts, confidence, problem, made_at) VALUES (?,?,?,?,?,?,?)",
                   .int(id), .text(sha256), .text(t.text), .text(parts), t.confidence.map { .real($0) } ?? .null, t.problem.map { .text($0) } ?? .null, .int(nowMilliseconds()))
    }
}

/// The recording cannot be turned into sound. Trying again would not help.
public struct UnreadableSound: Error { public init() {} }

/// Writes the missing transcripts, one voicemail at a time.
public final class TranscriptWriter {
    private let archive: Archive, listen: (Data) async throws -> OwnTranscript
    public init(archive: Archive, listen: @escaping (Data) async throws -> OwnTranscript) { (self.archive, self.listen) = (archive, listen) }

    /// Returns how many were handled. With `only`, that one is done again even if it was tried before.
    @discardableResult
    public func run(only id: Int64? = nil) async throws -> Int {
        var done = 0
        for (id, sha) in try archive.withoutTranscript(only: id) {
            try Task.checkCancellation()
            var sound = Data()
            // A damaged recording is reported elsewhere. It must not stop the others.
            guard (try? archive.media.read(sha) { sound.append($0) }) != nil else { continue }
            var result: OwnTranscript
            do { result = try await listen(sound) } catch is UnreadableSound { result = .init(text: "", parts: [], confidence: nil, problem: "This Mac cannot read the sound in it.") }
            try archive.save(result, for: id, sha256: sha)
            done += 1
        }
        if done > 0 { archive.settle() }
        return done
    }
}
