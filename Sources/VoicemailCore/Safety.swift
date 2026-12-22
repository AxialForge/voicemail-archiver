import Foundation

/// Answers one question: if this voicemail is erased from the Phone app for good, is it still here, and in a backup?
/// Every doubt counts as no.
public struct SafetyReport: Equatable, Sendable {
    public enum Kind: Sendable { case archived, recording, backup }
    public struct Check: Equatable, Sendable, Identifiable {
        public let kind: Kind, passed: Bool, detail: String
        public var id: Kind { kind }
    }
    public let checks: [Check]
    public var isSafe: Bool { checks.count == 3 && checks.allSatisfy(\.passed) }

    /// What the archive knows about one voicemail.
    public struct Facts: Equatable, Sendable {
        public enum Recording: Equatable, Sendable { case whole, missing(String), damaged }
        public var recording: Recording
        /// When the archive last gained anything of it: the voicemail, its recording or its words.
        public var lastChangeAt: Int64
        public init(recording: Recording, lastChangeAt: Int64) { (self.recording, self.lastChangeAt) = (recording, lastChangeAt) }
    }

    /// The latest checks. The same for every voicemail.
    public struct Checks: Equatable, Sendable {
        public var archivedThrough: Int64?, lastWasGood: Bool
        public init(archivedThrough: Int64?, lastWasGood: Bool) { (self.archivedThrough, self.lastWasGood) = (archivedThrough, lastWasGood) }
    }

    /// What is known about one backup place.
    public struct Backup: Equatable, Sendable {
        public let name: String
        /// Start of the newest backup that was read back whole. Anything archived after this moment is not proven to be in it.
        public let verifiedThrough: Date?
        public let verifiedAt: Date?
        public let isOnSameDisk: Bool
        /// False while a cloud drive has only taken the files, but not sent them.
        public let isUploaded: Bool
        public init(name: String, verifiedThrough: Date?, verifiedAt: Date?, isOnSameDisk: Bool, isUploaded: Bool) {
            (self.name, self.verifiedThrough, self.verifiedAt, self.isOnSameDisk, self.isUploaded) = (name, verifiedThrough, verifiedAt, isOnSameDisk, isUploaded)
        }
    }

    /// A check older than this may have missed something. A verification older than this has to be done again.
    static let checkAge: TimeInterval = 86_400, verifyAge: TimeInterval = 30 * 86_400

    public static func evaluate(_ f: Facts, checks c: Checks, backups: [Backup], now: Date = Date()) -> SafetyReport {
        let nowMS = Int64(now.timeIntervalSince1970 * 1000)
        let archived: Check = if let through = c.archivedThrough, c.lastWasGood {
            through > nowMS || nowMS - through > Int64(checkAge * 1000) ? .init(kind: .archived, passed: false, detail: "The last good check is more than a day old. Check again first.")
                : .init(kind: .archived, passed: true, detail: "The caller, date, length and words are saved, as of the last check.")
        } else { .init(kind: .archived, passed: false, detail: "The last check did not finish. Check again first.") }

        let recording: Check = switch f.recording {
        case .whole: .init(kind: .recording, passed: true, detail: "It was read back from the archive just now, and every byte is right.")
        case .missing(let why): .init(kind: .recording, passed: false, detail: "The recording is \(why). Play it once in the Phone app, then check again.")
        case .damaged: .init(kind: .recording, passed: false, detail: "The stored recording is damaged or gone. Keep the voicemail in the Phone app, and restore the archive from a backup.")
        }
        return SafetyReport(checks: [archived, recording, backup(f, backups, now)])
    }

    private static func backup(_ f: Facts, _ all: [Backup], _ now: Date) -> Check {
        func no(_ text: String) -> Check { .init(kind: .backup, passed: false, detail: text) }
        let elsewhere = all.filter { !$0.isOnSameDisk }
        if elsewhere.isEmpty { return no(all.isEmpty ? "There is no backup." : "The only backup is on the same disk as the archive.") }
        let current = elsewhere.filter { b in b.verifiedThrough.map { $0 <= now && Int64($0.timeIntervalSince1970 * 1000) > f.lastChangeAt } ?? false }
        if current.isEmpty { return no("No backup that was checked has it yet. Click Back Up Now under Backup.") }
        let recent = current.filter { b in b.verifiedAt.map { $0 <= now && now.timeIntervalSince($0) < verifyAge } ?? false }
        if recent.isEmpty { return no("The backup has not been checked in the last 30 days. Click Verify under Backup.") }
        guard let good = recent.first(where: \.isUploaded) else { return no("The backup is still uploading to \(recent[0].name).") }
        return .init(kind: .backup, passed: true, detail: "It is in the backup on \(good.name), which was read back and is whole.")
    }
}

extension Archive {
    /// For every voicemail. `known` holds recordings already read back, so that each is read once per session.
    public func safetyFacts(known: inout Set<String>) throws -> [Int64: SafetyReport.Facts] {
        var stored: [Int64: [(sha: String, size: Int64, at: Int64)]] = [:]
        try db.each("SELECT voicemail_id, sha256, size, saved_at FROM recording") { stored[$0.int(0), default: []].append(($0.text(1) ?? "", $0.int(2), $0.int(3))) }
        var out: [Int64: SafetyReport.Facts] = [:]
        // A run without an end was cut short. Its start is too early to rely on, but then the recording's own time is later.
        for (id, problem, change) in try db.rows("""
            SELECT v.id, v.problem, MAX(COALESCE(r.finished_at, r.started_at), COALESCE(v.changed_at, 0),
                   COALESCE((SELECT MAX(replaced_at) FROM voicemail_version x WHERE x.voicemail_id = v.id), 0))
            FROM voicemail v JOIN run r ON r.id = v.first_run
            """, [], { ($0.int(0), $0.text(1), $0.int(2)) }) {
            let files = stored[id] ?? []
            var state = SafetyReport.Facts.Recording.missing(problem ?? "not copied yet")
            if !files.isEmpty {
                state = .whole
                for f in files {
                    // The size is looked at every time, the content once.
                    let isThere = (Files.size(media.url(for: f.sha)) ?? 0) > f.size
                    if isThere, !known.contains(f.sha), (try? media.read(f.sha) { _ in }) != nil { known.insert(f.sha) }
                    if !isThere || !known.contains(f.sha) { known.remove(f.sha); state = .damaged }
                }
            }
            out[id] = .init(recording: state, lastChangeAt: max(change, files.map(\.at).max() ?? 0))
        }
        return out
    }
}
