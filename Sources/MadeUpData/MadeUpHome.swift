import CoreData
import CryptoKit
import Foundation
import SQLite3

/// Builds a home folder with invented voicemails. Every private-looking value holds a marker from `secrets`,
/// so a test can prove that none of them reaches a report.
public enum MadeUpHome {
    public static let caller = "+15550100123"
    public static let person = "Canary Person"
    public static let words = "CANARYTRANSCRIPT please call back"
    public static let device = "00008150-000A1B2C3D4E5F60"
    public static let account = "0F8FAD5B-D9CB-469F-A165-70867728950E"
    public static let secrets = ["5550100123", "Canary", "CANARY", device, account, "0F8FAD5B", "canary"]
    static let sound = Data("#!AMR\n".utf8)

    /// Apple's own data model, from macOS itself. Absent before the Mac's Phone app existed.
    public static let appleModel = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/FaceTimeMessageStore.framework/Resources/MessageModel.momd")

    public static func folder(_ home: URL, _ path: String) throws -> URL {
        let url = home.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 6 entries: 2 large recordings kept as files, 2 small ones inside the database, 1 whose file is lost, 1 without a recording.
    /// 4 have a transcript, 1 is deleted.
    @discardableResult
    public static func addMacStore(_ home: URL) throws -> URL? {
        guard let model = NSManagedObjectModel(contentsOf: appleModel) else { return nil }
        let place = try folder(home, "Library/Application Support/com.apple.FaceTime")
        let file = place.appendingPathComponent("FaceTimeMessageStore.sqlitedb")
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: "Cloud", at: file)
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        try context.performAndWait {
            for i in 0..<6 {
                let m = NSEntityDescription.insertNewObject(forEntityName: "StoredMessage", into: context)
                m.setValue(caller, forKey: "from"); m.setValue(person, forKey: "provider")
                m.setValue(UUID(), forKey: "recordUUID"); m.setValue(Double(i + 5), forKey: "duration")
                m.setValue(Date(timeIntervalSince1970: 1_790_000_000 + Double(i)), forKey: "dateCreated")
                m.setValue(i == 5 ? 2 : 1, forKey: "mailboxType"); m.setValue(i % 2, forKey: "messageType")
                m.setValue(i == 4 ? "canary.secret-format" : "com.apple.m4a-audio", forKey: "fileType")
                if i < 4 { m.setValue(Data(words.utf8), forKey: "transcriptData") }
                if i == 5 { m.setValue(Date(), forKey: "dateDeleted") }
                if i < 5 { m.setValue(sound + Data(count: i < 3 ? 400_000 + i : 900), forKey: "messageFile") }
            }
            try context.save()
        }
        try coordinator.remove(store)
        // One of the three large recordings goes missing.
        let outside = place.appendingPathComponent(".FaceTimeMessageStore_SUPPORT/_EXTERNAL_DATA")
        if let first = try FileManager.default.contentsOfDirectory(at: outside, includingPropertiesForKeys: nil).first {
            try FileManager.default.removeItem(at: first)
        }
        return file
    }

    /// The phone's own store: 5 rows, 3 with sound, 1 with a transcript, 1 deleted, 1 spam (another is spam and deleted).
    public static func addPhoneStore(_ folder: URL, sounds: Bool = true) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try sql(folder.appendingPathComponent("voicemail.db"), """
            CREATE TABLE voicemail (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, remote_uid INTEGER, date INTEGER, token TEXT,
              sender TEXT, callback_num TEXT, duration INTEGER, expiration INTEGER, trashed_date INTEGER, flags INTEGER);
            CREATE TABLE "\(person)" ("\(caller)" TEXT);
            INSERT INTO voicemail (date, sender, callback_num, duration, flags) VALUES
              (1790000000, '\(caller)', '\(caller)', 12, 1), (1790000100, '\(caller)', '\(caller)', 7, 0), (1790000200, '\(caller)', '\(caller)', 31, 128),
              (1790000300, '\(caller)', '\(caller)', 3, 9), (1790000400, '\(caller)', '\(caller)', 5, 136);
            """)
        guard sounds else { return }
        for i in 1...3 { try (sound + Data(count: 500)).write(to: folder.appendingPathComponent("\(i).amr")) }
        try Data(words.utf8).write(to: folder.appendingPathComponent("1.transcript"))
    }

    public static func addCallHistory(_ home: URL) throws {
        let place = try folder(home, "Library/Application Support/CallHistoryDB")
        try sql(place.appendingPathComponent("CallHistory.storedata"), """
            CREATE TABLE ZCALLRECORD (Z_PK INTEGER PRIMARY KEY, ZDATE TIMESTAMP, ZADDRESS VARCHAR, ZNAME VARCHAR);
            INSERT INTO ZCALLRECORD VALUES (1, 1, '\(caller)', '\(person)');
            """)
    }

    /// Folders and files whose names would give something away.
    public static func addTraps(_ home: URL) throws {
        let place = try folder(home, "Library/Application Support/FaceTime/Canary Person/\(account)/\(caller)")
        try Data("x".utf8).write(to: place.appendingPathComponent("Voicemail from.canary"))
        _ = try folder(home, "Library/Application Support/FaceTime/someone@canary.example")
        let group = try folder(home, "Library/Group Containers/group.com.apple.madeup/Voicemail")
        try sound.write(to: group.appendingPathComponent("canary.amr"))
        let other = try folder(home, "Library/Group Containers/ABCDE12345.com.canary.voicemail")
        try sound.write(to: other.appendingPathComponent("1.amr"))
        // A link out of the folder must not be followed.
        let documents = try folder(home, "Documents")
        try sound.write(to: documents.appendingPathComponent("private.amr"))
        let container = try folder(home, "Library/Containers/com.apple.mobilephone/Data")
        try FileManager.default.createSymbolicLink(at: container.appendingPathComponent("Documents"), withDestinationURL: documents)
    }

    public static func addBackup(_ home: URL, name: String = device, encrypted: Bool = false) throws {
        let root = try folder(home, "Library/Application Support/MobileSync/Backup/\(name)")
        try PropertyListSerialization.data(fromPropertyList: ["IsEncrypted": encrypted, "Lockdown": ["DeviceName": person]], format: .binary, options: 0)
            .write(to: root.appendingPathComponent("Manifest.plist"))
        let manifest = root.appendingPathComponent("Manifest.db")
        if encrypted { try Data((0..<8192).map { _ in UInt8.random(in: 0...255) }).write(to: manifest); return }
        let phone = root.appendingPathComponent("unpacked")
        defer { try? FileManager.default.removeItem(at: phone) }
        try addPhoneStore(phone)
        var rows: [String] = []
        for folder in ["Library/Voicemail", "Library/Voicemail/A-\(account)"] {
            for file in try FileManager.default.contentsOfDirectory(atPath: phone.path) {
                let path = "\(folder)/\(file)"
                let id = Insecure.SHA1.hash(data: Data("HomeDomain-\(path)".utf8)).map { String(format: "%02x", $0) }.joined()
                rows.append("('\(id)', 'HomeDomain', '\(path)', 1, NULL)")
                // The account's own copy lacks its sound, as when it is kept in iCloud.
                if folder.contains("A-"), file.hasSuffix(".amr") { continue }
                let target = root.appendingPathComponent(String(id.prefix(2)))
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: phone.appendingPathComponent(file), to: target.appendingPathComponent(id))
            }
        }
        rows.append("('\(String(repeating: "a", count: 40))', 'AppDomain-com.canary.voicemail', 'Library/voicemail/1.amr', 1, NULL)")
        rows.append("('../../../etc/passwd', 'HomeDomain', 'Library/Voicemail/evil.amr', 1, NULL)")
        try sql(manifest, "CREATE TABLE Files (fileID TEXT PRIMARY KEY, domain TEXT, relativePath TEXT, flags INTEGER, file BLOB); INSERT INTO Files VALUES \(rows.joined(separator: ","));")
    }

    public static func sql(_ file: URL, _ text: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close_v2(db) }
        guard sqlite3_open(file.path, &db) == SQLITE_OK, sqlite3_exec(db, text, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "MadeUpHome", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    public static func everything(_ home: URL) throws {
        try addMacStore(home); try addCallHistory(home); try addTraps(home)
        try addBackup(home); try addBackup(home, name: "00008150-000A1B2C3D4E5F61", encrypted: true)
    }
}
