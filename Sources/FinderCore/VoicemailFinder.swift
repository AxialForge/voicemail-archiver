import Foundation

public struct FinderReport {
    public struct Section: Identifiable { public let id: Int; public let title: String; public let lines: [String] }
    public var sections: [Section] = []
    public var found: [VoicemailCount] = []
    public var refused = 0
    public var stopped = false
    public var backups = 0

    /// One or two plain sentences for the owner.
    public var summary: String {
        if stopped { return "You stopped the search, so this is not complete." }
        let blocked = refused > 0 ? " macOS did not allow \(refused == 1 ? "one place" : "\(refused) places")." : ""
        let rows = found.filter { $0.rows > 0 }
        guard !rows.isEmpty else { return "No voicemail store with anything in it was found." + blocked }
        return rows.map { "\($0.place): \($0.rows) entries, \($0.withRecording) with a recording, \($0.withTranscript) with a transcript." }.joined(separator: "\n") + blocked
    }

    public func text(answers: [String] = []) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var out = ["Voicemail Finder report", "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"] + answers
        out += ["", "SUMMARY", summary]
        for section in sections { out += ["", section.title] + section.lines.map { "  " + $0 } }
        out += ["", "This report holds folder names, file types, sizes, counts, and table and column names.",
                "It holds no callers, numbers, dates of calls, transcripts or sound."]
        return out.joined(separator: "\n")
    }
}

/// Looks through the places where a Mac may keep voicemail. Opens everything read-only.
public struct VoicemailFinder {
    /// The first two are the likeliest: macOS 27's `facetimemessagestored` service may only write to
    /// `com.apple.FaceTime` in Application Support, and its data model has sound, caller, date, length and transcript.
    static let places = [
        "Library/Application Support/com.apple.FaceTime", "Library/Application Support/FaceTime",
        "Library/Group Containers/group.com.apple.FaceTime",
        "Library/Group Containers/group.com.apple.telephonyutilities.callservicesd",
        "Library/Caches/com.apple.facetimemessagestored", "Library/Caches/CloudKit/com.apple.facetimemessagestored",
        "Library/Application Support/CallHistoryDB", "Library/CallServices",
        "Library/Voicemail", "Library/Application Support/Voicemail",
        "Library/Containers/com.apple.mobilephone", "Library/Containers/com.apple.FaceTime",
    ]
    static let backups = "Library/Application Support/MobileSync/Backup"

    let home: String
    public init(home: URL) { self.home = home.standardizedFileURL.path }

    public enum DiskAccess { case on, off, unknown }

    /// Files that only a program with Full Disk Access may open. Which of them exist differs per macOS version:
    /// macOS 27 no longer has the one in the home folder.
    static let protectedFiles = [
        "/Library/Application Support/com.apple.TCC/TCC.db",
        NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
    ]

    /// Opens and closes a protected file. Nothing is read from it.
    /// A missing file proves nothing, so it must never count as "off".
    public static func diskAccess(files: [String]? = nil) -> DiskAccess {
        var refused = false
        for path in files ?? protectedFiles {
            let file = open(path, O_RDONLY)
            if file >= 0 { close(file); return .on }
            if errno == EPERM || errno == EACCES { refused = true }
        }
        return refused ? .off : .unknown
    }

    public func run(progress: (String) -> Void = { _ in }, stop: () -> Bool = { false }) -> FinderReport {
        var report = FinderReport()
        func add(_ title: String, _ lines: [String]) { report.sections.append(.init(id: report.sections.count, title: title, lines: lines)) }

        for place in Self.places {
            if stop() { break }
            progress(place)
            let title = "~/" + Redactor.path(place.split(separator: "/").map(String.init))
            let root = home + "/" + place
            let scan = FolderScan.run(root, stop: stop)
            switch scan.access {
            case .missing: add(title, ["Not on this Mac."]); continue
            case .refused: add(title, ["macOS did not allow it."]); report.refused += 1; continue
            case .ok: break
            }
            var lines = scan.lines()
            for path in scan.databases where !stop() {
                let parts = path.dropFirst(root.count + 1).split(separator: "/").map(String.init)
                let name = Self.databaseName(parts.last ?? "")
                let inside = parts.count > 1 ? Redactor.path(Array(parts.dropLast())) + "/" : ""
                let database = DatabaseReport(path: path, label: title, home: home)
                lines.append("database \(inside)\(name):")
                lines += database.lines.map { "  " + $0 }
                if let count = database.found { report.found.append(count) }
            }
            add(title, lines)
        }

        otherGroups(&report, progress: progress, stop: stop)
        phoneBackups(&report, progress: progress, stop: stop)
        report.stopped = stop()
        return report
    }

    /// Database names are shown only if they are Apple's own. Others are just "a database".
    static func databaseName(_ name: String) -> String {
        let known = ["FaceTimeMessageStore.sqlitedb", "FaceTimeMessageStore-local.sqlitedb", "FaceTimeMessageStore-temp.sqlitedb",
                     "FaceTimeMessageStore-local-properties.sqlitedb", "CallHistory.storedata", "CallHistoryTemp.storedata", "voicemail.db"]
        return known.contains(name) ? name : "(other name)"
    }

    /// Apple's other shared folders. Only names are checked, and only a folder that mentions voicemail is described.
    private func otherGroups(_ report: inout FinderReport, progress: (String) -> Void, stop: () -> Bool) {
        let folder = "Library/Group Containers", title = "Apple's other folders in ~/Library/Group Containers"
        guard !stop() else { return }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: home + "/" + folder) else {
            var info = stat()
            let missing = lstat(home + "/" + folder, &info) != 0 && errno == ENOENT
            if !missing { report.refused += 1 }
            report.sections.append(.init(id: report.sections.count, title: title, lines: [missing ? "Not on this Mac." : "macOS did not allow it."]))
            return
        }
        let apple = names.filter { $0.contains("com.apple.") && !Self.places.contains(folder + "/" + $0) }.sorted()
        var lines: [String] = [], refused = 0
        for name in apple where !stop() {
            progress(folder + "/" + Redactor.folder(name))
            let scan = FolderScan.run(home + "/" + folder + "/" + name, namesOnly: true, limit: 50_000, stop: stop)
            if scan.access == .refused { refused += 1 }
            if scan.mentionsVoicemail { lines += ["\(Redactor.folder(name)) mentions voicemail:"] + scan.lines(maximum: 20).map { "  " + $0 } }
        }
        if lines.isEmpty { lines = ["None of the \(apple.count) mentions voicemail."] }
        if refused > 0 { lines.append("\(refused) could not be opened.") }
        report.sections.append(.init(id: report.sections.count, title: title, lines: lines))
    }

    private func phoneBackups(_ report: inout FinderReport, progress: (String) -> Void, stop: () -> Bool) {
        guard !stop() else { return }
        progress("iPhone backups")
        let root = home + "/" + Self.backups
        var lines: [String] = []
        do {
            let folders = try FileManager.default.contentsOfDirectory(atPath: root).sorted().filter {
                var info = stat()
                return !$0.hasPrefix(".") && lstat(root + "/" + $0, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
            }
            report.backups = folders.count
            for (index, name) in folders.enumerated() where !stop() {
                let label = "iPhone or iPad backup \(index + 1)"
                let backup = BackupReport(folder: root + "/" + name, label: label, home: home)
                lines += ["\(label):"] + backup.lines.map { "  " + $0 }
                report.found += backup.found
            }
            if folders.isEmpty { lines = ["The folder exists, but there is no backup in it."] }
        } catch {
            let missing = (error as NSError).code == NSFileReadNoSuchFileError
            if !missing { report.refused += 1 }
            lines = [missing ? "Not on this Mac." : "macOS did not allow it."]
        }
        report.sections.append(.init(id: report.sections.count, title: "iPhone backups, ~/" + Self.backups, lines: lines))
    }
}
