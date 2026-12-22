import Foundation

/// Decides what may appear in a report. Anything that could name a person, a number or a device is replaced.
public enum Redactor {
    /// Names with a space or an unusual character are hidden, except these ordinary system folders.
    private static let plainFolders: Set<String> = [
        "Application Support", "Group Containers", "Application Scripts", "Saved Application State",
        "HTTPStorages", "Autosave Information",
    ]

    /// One folder name, safe to show.
    public static func folder(_ name: String) -> String {
        if plainFolders.contains(name) { return name }
        if name.contains("@") { return "<hidden>" }
        let short = identifiers(name)
        let bare = short.replacingOccurrences(of: "<id>", with: "")
        return bare.range(of: "^[A-Za-z0-9._-]*$", options: .regularExpression) != nil ? short : "<hidden>"
    }

    public static func path(_ parts: [String]) -> String { parts.map(folder).joined(separator: "/") }

    /// A table or column name. Real ones are plain identifiers.
    public static func identifier(_ name: String) -> String {
        name.range(of: "^[A-Za-z_][A-Za-z0-9_]{0,79}$", options: .regularExpression) != nil ? identifiers(name) : "<hidden>"
    }

    /// Replaces device ids, UUIDs and anything as long as a phone number.
    private static func identifiers(_ text: String) -> String {
        var out = text
        for pattern in ["[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}", "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}",
                        "(?<![A-Za-z])[0-9A-Fa-f]{16,}(?![A-Za-z])", "[0-9](?:[-._]?[0-9]){4,}"] {
            out = out.replacingOccurrences(of: pattern, with: "<id>", options: .regularExpression)
        }
        return out
    }

    private static let knownTypes: Set<String> = [
        "amr", "awb", "m4a", "caf", "wav", "mp3", "aac", "aif", "aiff", "mov", "mp4", "m4v", "3gp",
        "transcript", "plist", "json", "txt", "vtt", "xml", "log", "archive", "data", "bin", "lock",
        "db", "db-wal", "db-shm", "db-journal", "sqlite", "sqlite-wal", "sqlite-shm", "sqlite3",
        "sqlitedb", "sqlitedb-wal", "sqlitedb-shm", "storedata", "storedata-wal", "storedata-shm",
        "jpg", "jpeg", "png", "heic", "gif", "savedstate", "strings",
    ]
    public static let audioTypes: Set<String> = ["amr", "awb", "m4a", "caf", "wav", "mp3", "aac", "aif", "aiff"]

    /// The extension if it is a well-known one. A file called "Call.Grandma" must not give anything away.
    public static func fileType(_ name: String) -> String? {
        let type = (name as NSString).pathExtension.lowercased()
        return knownTypes.contains(type) ? type : nil
    }
}

public func sizeText(_ bytes: Int64) -> String {
    let units = ["bytes", "KB", "MB", "GB", "TB"]
    var value = Double(bytes), unit = 0
    while value >= 1000, unit < units.count - 1 { value /= 1000; unit += 1 }
    return unit == 0 ? "\(bytes) bytes" : String(format: "%.1f %@", value, units[unit])
}
