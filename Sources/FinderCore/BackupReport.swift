import Foundation

/// Looks for voicemail in one iPhone or iPad backup. Files there have scrambled names, and Manifest.db says what each one is.
struct BackupReport {
    var lines: [String] = []
    var found: [VoicemailCount] = []

    init(folder: String, label: String, home: String) {
        let settings = FileManager.default.contents(atPath: folder + "/Manifest.plist")
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let encrypted = settings?["IsEncrypted"] as? Bool
        lines.append("protected with a password: " + (encrypted.map { $0 ? "yes" : "no" } ?? "unknown"))
        let manifest = folder + "/Manifest.db"
        guard access(manifest, F_OK) == 0 else { lines.append("It has no list of files, so it is unfinished or very old."); return }
        if encrypted == true { lines.append("Its list of files is locked with that password, so this app cannot look inside."); return }

        struct Item { let id: String; let parts: [String] }
        var groups: [String: [Item]] = [:]
        do {
            let db = try ReadOnlyDatabase(path: manifest)
            lines.append("files in the backup: \(try db.number("SELECT count(*) FROM Files"))")
            try db.each("""
                SELECT fileID, domain, relativePath FROM Files
                WHERE flags = 1 AND (relativePath LIKE '%voicemail%' OR relativePath LIKE '%FaceTimeMessageStore%' OR relativePath LIKE '%com.apple.FaceTime%')
                """, seconds: 60) { row in
                guard let id = row.text(0), id.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil,
                      let domain = row.text(1), let path = row.text(2) else { return }
                // Other makers' apps are not our business.
                guard !domain.hasPrefix("AppDomain") || domain.contains("com.apple.") else { return }
                let parts = path.split(separator: "/").map(String.init)
                groups[domain + "/" + parts.dropLast().joined(separator: "/"), default: []].append(Item(id: id, parts: parts))
            }
        } catch { lines.append("Its list of files could not be read: \((error as? ReadError)?.message ?? "unknown reason")."); return }

        if groups.isEmpty { lines.append("No voicemail files in it.") }
        for (key, items) in groups.sorted(by: { $0.key < $1.key }) {
            var types: [String: FolderScan.Tally] = [:], absent = 0, databases: [(String, String)] = [], names = Set<String>()
            for item in items {
                let real = "\(folder)/\(item.id.prefix(2))/\(item.id)"
                var info = stat()
                guard lstat(real, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { absent += 1; continue }
                let name = item.parts.last ?? ""
                names.insert(name)
                let cloud = FolderScan.isCloudOnly(info)
                let type = Redactor.fileType(name) ?? (cloud ? "other" : FileKind.sniff(real))
                types[type, default: .init()].count += 1
                types[type]!.bytes += Int64(info.st_size)
                types[type]!.inCloud += cloud ? 1 : 0
                if !cloud, ReadOnlyDatabase.looksLikeSQLite(real) { databases.append((real, name)) }
            }
            let place = Redactor.path(key.split(separator: "/").map(String.init))
            lines.append("\(place): " + (types.isEmpty ? "no files" : FolderScan.text(types)) + (absent > 0 ? "; \(absent) listed but not there" : ""))
            for (path, _) in databases.sorted(by: { $0.1 < $1.1 }) {
                let report = DatabaseReport(path: path, label: "\(label), \(place)", home: home, files: names)
                lines.append("database in \(place):")
                lines += report.lines.map { "  " + $0 }
                if let count = report.found { found.append(count) }
            }
        }
    }
}
