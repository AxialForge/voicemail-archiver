import Foundation
import VoicemailCore

/// A home folder with an invented voicemail store, laid out as macOS 27 does it. No real data belongs in this repo.
public final class MadeUpStore {
    public let home: URL, account: URL
    public private(set) var db: Database
    /// The columns Apple's `StoredMessage` has on macOS 27.0.1.
    static let columns = """
        Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZISRTT INTEGER, ZISREAD INTEGER, ZISSENSITIVE INTEGER, ZMAILBOXTYPE INTEGER, ZMESSAGETYPE INTEGER,
        ZTRANSCRIPTIONSTATUS INTEGER, ZDATECREATED TIMESTAMP, ZDATEDELETED TIMESTAMP, ZDATEMODIFIED TIMESTAMP, ZDURATION FLOAT, ZFILETYPE VARCHAR, ZFROM VARCHAR,
        ZPROVIDER VARCHAR, ZQUALITY VARCHAR, ZRECIPIENT VARCHAR, ZSIMID VARCHAR, ZTHUMBNAILTYPE VARCHAR, ZTRANSCRIPTTYPE VARCHAR, ZCALLUUID BLOB, ZCONVERSATIONID BLOB,
        ZRECORDUUID BLOB, ZREMINDERUUID BLOB, ZMESSAGEFILE BLOB, ZMESSAGETHUMBNAIL BLOB, ZSUMMARYDATA BLOB, ZTRANSCRIPT BLOB, ZTRANSCRIPTDATA BLOB, ZSENSITIVITYANALYSISDATA BLOB
        """

    public init(at home: URL) throws {
        self.home = home
        account = home.appendingPathComponent(VoicemailSource.folder + "/made up account")
        try FileManager.default.createDirectory(at: account.appendingPathComponent(".FaceTimeMessageStore-local_SUPPORT/_FBF"), withIntermediateDirectories: true)
        db = try Database(path: account.appendingPathComponent("FaceTimeMessageStore-local.sqlitedb").path)
        // As Apple's service leaves it: recent changes stay in the "-wal" file.
        _ = try db.rows("PRAGMA journal_mode = WAL") { $0.text(0) }
        try db.execute("PRAGMA wal_autocheckpoint = 0; CREATE TABLE ZSTOREDMESSAGE (\(Self.columns)); PRAGMA wal_checkpoint(TRUNCATE);")
        // The helper database has the same table, and it is empty.
        let helper = try Database(path: account.appendingPathComponent("FaceTimeMessageStore-local-properties.sqlitedb").path)
        try helper.execute("CREATE TABLE ZSTOREDMESSAGE (\(Self.columns))")
    }

    public func fileURL(_ name: UUID) -> URL { account.appendingPathComponent(".FaceTimeMessageStore-local_SUPPORT/_FBF/\(name.uuidString)") }

    /// Returns the name of its recording file.
    @discardableResult
    public func add(_ id: UUID, from: String?, at date: Date, seconds: Double, words: Data?, sound: Data?, video: Bool = false, mailbox: Int64 = 0, isRead: Bool = true,
                    sizeInDatabase: Int? = nil, copyInAssets: Bool = false) throws -> UUID {
        let name = UUID()
        var reference: SQLValue = .null
        if let sound {
            try sound.write(to: fileURL(name))
            reference = .blob(Self.reference(size: sizeInDatabase ?? sound.count, name: name))
        }
        try db.run("""
            INSERT INTO ZSTOREDMESSAGE (Z_ENT, Z_OPT, ZISREAD, ZMAILBOXTYPE, ZMESSAGETYPE, ZTRANSCRIPTIONSTATUS, ZDATECREATED, ZDURATION, ZFILETYPE, ZFROM, ZPROVIDER, ZRECIPIENT, ZRECORDUUID, ZMESSAGEFILE, ZTRANSCRIPTDATA)
            VALUES (2, 1, ?, ?, ?, ?, ?, ?, ?, ?, 'com.apple.telephony', '+12165550100', ?, ?, ?)
            """, .int(isRead ? 1 : 0), .int(mailbox), .int(video ? 0 : 1), .int(words == nil ? 4 : 3), .real(date.timeIntervalSinceReferenceDate), .real(seconds),
            .text(video ? "com.apple.quicktime-movie" : "org.3gpp.adaptive-multi-rate-audio"), from.map { .text($0) } ?? .null, .blob(Self.bytes(id)), reference, words.map { .blob($0) } ?? .null)
        if copyInAssets, let sound {
            let folder = account.appendingPathComponent("Assets/" + id.uuidString.prefix(2))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try sound.write(to: folder.appendingPathComponent(id.uuidString + ".amr"))
        }
        return name
    }

    public func set(_ column: String, _ value: SQLValue, for id: UUID) throws { try db.run("UPDATE ZSTOREDMESSAGE SET \(column) = ? WHERE ZRECORDUUID = ?", value, .blob(Self.bytes(id))) }
    public func remove(_ id: UUID) throws { try db.run("DELETE FROM ZSTOREDMESSAGE WHERE ZRECORDUUID = ?", .blob(Self.bytes(id))) }

    // MARK: Apple's formats

    static func bytes(_ id: UUID) -> Data { withUnsafeBytes(of: id.uuid) { Data($0) } }

    public static func reference(size: Int, name: UUID) -> Data {
        Data([3, 0x23, 0x23, 0x23]) + withUnsafeBytes(of: UInt64(size).littleEndian) { Data($0) } + bytes(name) + Data(name.uuidString.utf8)
    }

    /// Sentences with their start, in Apple's Protocol Buffer.
    public static func words(_ parts: [(String, Double)], formatted: String? = nil) -> Data {
        func varint(_ n: Int) -> Data { var n = n, d = Data(); repeat { d.append(UInt8(n & 127) | (n > 127 ? 128 : 0)); n >>= 7 } while n > 0; return d }
        func field(_ n: Int, _ d: Data) -> Data { varint(n << 3 | 2) + varint(d.count) + d }
        func double(_ n: Int, _ v: Double) -> Data { varint(n << 3 | 1) + withUnsafeBytes(of: v.bitPattern.littleEndian) { Data($0) } }
        var out = Data()
        for (i, p) in parts.enumerated() { out += field(1, field(2, Data(p.0.utf8)) + varint(4 << 3) + varint(i) + double(5, p.1) + double(6, 1.5)) }
        return out + (formatted.map { field(2, Data($0.utf8)) } ?? Data())
    }

    /// A sound file that really plays: AMR, as phone companies send it. The content is only a hum.
    public static func sound(seconds: Double, seed: UInt8 = 1) -> Data {
        var d = Data("#!AMR\n".utf8)
        for i in 0..<max(1, Int(seconds * 50)) { d.append(0x3C); d += Data((0..<31).map { UInt8(truncatingIfNeeded: Int(seed) &* 31 &+ $0 &* 7 &+ (i / 25) &* 13) }) }
        return d
    }

    public static func video() -> Data { Data([0, 0, 0, 20]) + Data("ftypqt  ".utf8) + Data(count: 500) }

    /// Enough to see every kind of row in the app.
    public static func demo(at home: URL, movie: Data?, spoken: Data? = nil) throws {
        let store = try MadeUpStore(at: home), now = Date(), day = 86_400.0
        typealias Row = (from: String?, ago: Double, box: Int64, read: Bool, words: [(String, Double)])
        let rows: [Row] = [
            ("+12165550142", 0.1, 0, false, [("Hi, it's Maya.", 0), ("I found your blue umbrella, it was in my car the whole time.", 1.4), ("Call me when you have a minute.", 5.2)]),
            ("+13125550177", 0.9, 0, false, [("Hello, this is Lakeside Dental.", 0), ("We are calling to confirm your appointment on Thursday at ten thirty.", 2.1), ("Please call us back if you need to change it.", 6.8)]),
            ("+12165550123", 2.2, 0, true, [("Hey, the bikes are ready to pick up.", 0), ("We close at six today.", 2.6)]),
            ("+14405550188", 5, 0, true, [("Happy birthday to you! Happy birthday to you!", 0), ("All right, I will stop singing. Love you, talk soon.", 5.5)]),
            ("+18005550199", 6.4, 1, false, [("This is an important message about your vehicle's warranty.", 0), ("Press one to speak to an agent.", 3.9)]),
            ("+18885550111", 9, 1, false, [("Your account has been selected for a special offer.", 0)]),
            ("+13125550177", 12, 2, true, [("Hi, Lakeside Dental again.", 0), ("Your new night guard has arrived.", 1.8)]),
            ("+12165550142", 21, 2, true, [("It's Maya.", 0), ("Never mind, I found the keys!", 0.9)]),
            (nil, 26, 2, true, []),
            ("+14405550188", 41, 0, true, [("Just calling to say the tomatoes finally came in.", 0), ("Come by on Sunday and take some home.", 3.2)]),
        ]
        for (i, r) in rows.enumerated() {
            let length = (r.words.last.map { $0.1 + 3 } ?? 4) + Double(i % 3)
            try store.add(UUID(), from: r.from, at: now.addingTimeInterval(-r.ago * day), seconds: length, words: r.words.isEmpty ? nil : words(r.words),
                          sound: sound(seconds: length, seed: UInt8(i + 1)), mailbox: r.box, isRead: r.read, copyInAssets: i % 2 == 0)
        }
        if let movie { try store.add(UUID(), from: "maya@example.com", at: now.addingTimeInterval(-3 * day), seconds: 4, words: words([("Look at this view!", 0.5)]), sound: movie, video: true) }
        // The same recording twice, as Apple sometimes keeps it.
        for (ago, box) in [(4.0, Int64(0)), (4.001, 2)] {
            try store.add(UUID(), from: "+12165550134", at: now.addingTimeInterval(-ago * day), seconds: 5, words: words([("This is the garden center at Willow Creek, your order has arrived.", 0)]), sound: sound(seconds: 5, seed: 77), mailbox: box)
        }
        // Real words, but no transcript.
        if let spoken { try store.add(UUID(), from: "+12165550166", at: now.addingTimeInterval(-0.5 * day), seconds: 9, words: nil, sound: spoken) }
        // One that has not come down from iCloud.
        let late = try store.add(UUID(), from: "+12165550123", at: now.addingTimeInterval(-1.5 * day), seconds: 9, words: words([("Hey, call the shop when you can.", 0)]), sound: sound(seconds: 9))
        try FileManager.default.removeItem(at: store.fileURL(late))
        let people = ["+12165550142": "Maya Chen", "maya@example.com": "Maya Chen", "+13125550177": "Lakeside Dental Inc.", "+14405550188": "Grandpa Joe", "+12165550134": "Willow Creek Garden Center and Nursery"]
        try JSONEncoder().encode(people).write(to: home.appendingPathComponent("contacts.json"))
    }
}
