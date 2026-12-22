import Foundation
import VoicemailCore

/// The archive, off the main thread.
actor ArchiveReader {
    private let archive: Archive
    nonisolated let archiveID: String
    init(_ archive: Archive) { (self.archive, archiveID) = (archive, archive.id) }

    /// Recordings read back and found whole since the app started.
    private var known = Set<String>()

    func library() throws -> Library { Library(voicemails: try archive.voicemails(), runs: try archive.runs(), safety: try archive.safetyFacts(known: &known)) }
    func setFavorite(_ on: Bool, _ id: Int64) throws { try archive.setFavorite(on, id) }
    func status() throws -> (Archive.Status, Archive.Run?) { (try archive.status(), try archive.runs(limit: 1).first) }

    /// The whole recording, in memory only.
    func recording(_ v: Voicemail) throws -> Data {
        guard let r = v.recording else { throw ArchiveError.damagedMedia("\(v.id)") }
        var data = Data(capacity: Int(r.size))
        try archive.media.read(r.sha256) { data.append($0) }
        return data
    }

    func save(_ v: Voicemail, to url: URL, names: NameBook) throws { try Exporter(archive: archive, name: names.label(for:)).save(v, to: url) }
}

struct Library: Equatable, Sendable { var voicemails: [Voicemail] = [], runs: [Archive.Run] = [], safety: [Int64: SafetyReport.Facts] = [:] }
