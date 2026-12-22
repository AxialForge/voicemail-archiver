import Foundation

/// What someone can copy into a public issue when a check fails: versions, the kind of failure, and how Apple's
/// store is laid out. Names of tables and columns only. Never a caller, a word, a date, a count, a path or an account.
public enum ProblemReport {
    public enum Help: Equatable, Sendable { case newVersion, fullDiskAccess, none }

    /// What is most likely to help.
    public static func help(for error: Error) -> Help {
        switch error {
        case ArchiveError.noAccess: .fullDiskAccess
        case ArchiveError.unsupportedSource, ArchiveError.sourceNotFound: .newVersion
        case is DatabaseError: .newVersion
        default: .none
        }
    }

    public static func text(for error: Error, home: String, mayRead: Bool, app: String) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var out = ["Voicemail Archiver \(app), macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(chip)", "Problem: \(kind(error))", ""]
        out += mayRead ? layout(home) : ["The store was not looked at: Full Disk Access is off."]
        return (out + ["", "This report has no callers, numbers, dates, words or recordings in it."]).joined(separator: "\n")
    }

    private static var chip: String {
        #if arch(arm64)
        "Apple silicon"
        #else
        "Intel"
        #endif
    }

    /// Error texts can hold paths, and paths hold user names. So only the kind is told.
    static func kind(_ error: Error) -> String {
        switch error {
        case ArchiveError.unsupportedSource(let missing): "unknown layout, missing \(missing.map(safe).joined(separator: ", "))"
        case ArchiveError.sourceNotFound: "no voicemail store found"
        case ArchiveError.noAccess: "no access"
        case ArchiveError.cannotWrite: "the archive cannot be written"
        case ArchiveError.wrongKey, ArchiveError.keyMissing, ArchiveError.badRecoveryKey: "the key"
        case ArchiveError.keychain(let code): "Keychain error \(code)"
        case ArchiveError.newerArchive(let v): "archive of a newer version, format \(v)"
        case let e as DatabaseError: "database error \(e.code)"
        default: "other"
        }
    }

    private static func layout(_ home: String) -> [String] {
        guard let files = try? VoicemailSource.databases(home: home) else { return ["No store in the expected place."] }
        var out: [String] = []
        for (n, url) in files.enumerated() {
            out.append("Database \(n + 1), \(safe(url.deletingPathExtension().lastPathComponent)):")
            guard let db = try? Database(path: url.path, mode: .foreign),
                  let tables = try? db.rows("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name", [], { $0.text(0) ?? "" }) else { out.append("  cannot be opened"); continue }
            for t in tables {
                // Apple's bookkeeping tables say nothing about voicemail.
                if ["ANSCK", "ACHANGE", "ATRANSACTION", "Z_", "sqlite_"].contains(where: t.hasPrefix) { continue }
                out.append("  \(safe(t)): " + ((try? db.columns(of: t)) ?? []).sorted().map(safe).joined(separator: ", "))
            }
        }
        return out
    }

    /// Real table and column names are plain identifiers. Anything else, or with a number as long as a phone number, is hidden.
    static func safe(_ name: String) -> String {
        name.range(of: "^[A-Za-z][A-Za-z0-9_-]{0,63}$", options: .regularExpression) != nil && name.range(of: "[0-9]([-_]?[0-9]){4,}", options: .regularExpression) == nil ? name : "(hidden)"
    }
}
