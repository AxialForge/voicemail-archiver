import Foundation

/// What is inside one folder and everything below it, counted without keeping file names.
struct FolderScan {
    struct Tally { var count = 0, bytes: Int64 = 0, inCloud = 0 }
    enum Access: Equatable { case ok, missing, refused }

    var access = Access.ok
    /// Safe folder path, then file type, then the numbers.
    var folders: [String: [String: Tally]] = [:]
    /// Full paths, used only while looking. They never reach a report.
    var databases: [String] = []
    var refused = 0
    var hitLimit = false
    var mentionsVoicemail = false

    /// A file that exists only in iCloud. Reading it would download it.
    static func isCloudOnly(_ info: stat) -> Bool { info.st_flags & UInt32(SF_DATALESS) != 0 }

    static func run(_ root: String, namesOnly: Bool = false, limit: Int = 300_000, stop: () -> Bool = { false }) -> FolderScan {
        var scan = FolderScan(), seen = 0
        var info = stat()
        guard lstat(root, &info) == 0 else { scan.access = errno == ENOENT ? .missing : .refused; return scan }
        var waiting: [[String]] = [[]]
        while let parts = waiting.popLast(), !stop() {
            let folder = ([root] + parts).joined(separator: "/")
            // Listing a folder that exists only in iCloud would fetch it.
            if lstat(folder, &info) == 0, isCloudOnly(info) { continue }
            guard let directory = opendir(folder) else {
                if parts.isEmpty { scan.access = .refused; return scan }
                scan.refused += 1; continue
            }
            defer { closedir(directory) }
            let label = Redactor.path(parts)
            if scan.folders[label] == nil { scan.folders[label] = [:] }
            while let entry = readdir(directory) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
                if name == "." || name == ".." { continue }
                seen += 1
                if seen > limit { scan.hitLimit = true; return scan }
                let lower = name.lowercased()
                if lower.contains("voicemail") || lower.contains("facetimemessagestore") { scan.mentionsVoicemail = true }
                let path = folder + "/" + name
                guard lstat(path, &info) == 0 else { continue }
                switch info.st_mode & S_IFMT {
                case S_IFDIR: waiting.append(parts + [name])   // Links are not followed: they lead to Documents, Desktop and so on.
                case S_IFREG:
                    let cloud = isCloudOnly(info)
                    let known = Redactor.fileType(name)
                    let type = known ?? (cloud || namesOnly ? "other" : FileKind.sniff(path))
                    var tally = scan.folders[label]![type] ?? Tally()
                    tally.count += 1; tally.bytes += Int64(info.st_size); tally.inCloud += cloud ? 1 : 0
                    scan.folders[label]![type] = tally
                    if !namesOnly, !cloud, info.st_size >= 512, type == "database" || ReadOnlyDatabase.looksLikeSQLite(path) { scan.databases.append(path) }
                default: break
                }
            }
        }
        scan.databases.sort()
        return scan
    }

    func lines(maximum: Int = 60) -> [String] {
        var out: [String] = []
        for (folder, types) in folders.sorted(by: { $0.key < $1.key }) where !types.isEmpty {
            out.append((folder.isEmpty ? "(top folder)" : folder) + ": " + FolderScan.text(types))
        }
        if out.isEmpty { out = ["No files."] }
        if out.count > maximum { out = out.prefix(maximum) + ["... and \(out.count - maximum) more folders"] }
        if refused > 0 { out.append("\(refused) folders inside could not be opened.") }
        if hitLimit { out.append("Too many files: stopped early.") }
        return out
    }

    static func text(_ types: [String: Tally]) -> String {
        types.sorted { $0.key < $1.key }.map { type, t in
            "\(t.count) \(type), \(sizeText(t.bytes))" + (t.inCloud > 0 ? " (\(t.inCloud) only in iCloud)" : "")
        }.joined(separator: "; ")
    }
}
