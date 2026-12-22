import MadeUpData
import SQLite3
import XCTest
@testable import FinderCore

final class FinderTests: XCTestCase {
    var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("finder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDown() {
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path + "/Library/CallServices")
        try? FileManager.default.removeItem(at: home)
    }

    /// Every file and folder with its size, date and contents, so any change shows.
    func snapshot() throws -> [String: String] {
        var out: [String: String] = [:]
        for case let path as String in FileManager.default.enumerator(atPath: home.path)! {
            var info = stat()
            lstat(home.path + "/" + path, &info)
            let bytes = (info.st_mode & S_IFMT) == S_IFREG ? FileManager.default.contents(atPath: home.path + "/" + path)!.hashValue : 0
            out[path] = "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(info.st_mode) \(bytes)"
        }
        return out
    }

    func testNothingPrivateReachesTheReportAndNothingIsChanged() throws {
        try MadeUpHome.everything(home)
        let before = try snapshot()
        let report = VoicemailFinder(home: home).run()
        let text = report.text(answers: ["An answer"])
        for secret in MadeUpHome.secrets + [home.path, "private", "evil", "passwd"] {
            XCTAssertFalse(text.contains(secret), "The report gives away: \(secret)")
        }
        XCTAssertTrue(text.contains("ZCALLRECORD, 1 rows: Z_PK INTEGER, ZDATE TIMESTAMP, ZADDRESS VARCHAR"))
        XCTAssertTrue(text.contains("<hidden>/<id>/<hidden>: 1 other"))
        XCTAssertTrue(text.contains("group.com.apple.madeup mentions voicemail"))
        XCTAssertFalse(text.contains("ABCDE12345"), "Other makers' folders are left alone")
        XCTAssertEqual(try snapshot(), before)
    }

    func testMacStoreMadeWithApplesOwnModel() throws {
        guard try MadeUpHome.addMacStore(home) != nil else { throw XCTSkip("This macOS has no FaceTimeMessageStore model") }
        let report = VoicemailFinder(home: home).run()
        XCTAssertEqual(report.found, [VoicemailCount(place: "~/Library/Application Support/com.apple.FaceTime",
                                                     rows: 6, withRecording: 4, withTranscript: 4, deleted: 1)])
        let text = report.text()
        for part in ["VOICEMAIL TABLE ZSTOREDMESSAGE: 6 rows", "inside the database: 2,", "as a separate file: 2,",
                     "named but not on this Mac: 1", "no recording: 1", "ZMAILBOXTYPE codes: 1 x 5; 2 x 1",
                     "com.apple.m4a-audio (sound) x 5", "unknown format x 1", "database FaceTimeMessageStore.sqlitedb:"] {
            XCTAssertTrue(text.contains(part), "missing: \(part)\n\(text)")
        }
    }

    func testFileAddressesInTheLocalStore() throws {
        let place = try MadeUpHome.folder(home, "Library/Application Support/com.apple.FaceTime")
        try Data(count: 10).write(to: place.appendingPathComponent("a b.m4a"))
        let here = place.standardizedFileURL.appendingPathComponent("a b.m4a").absoluteString
        try MadeUpHome.sql(place.appendingPathComponent("FaceTimeMessageStore-local.sqlitedb"), """
            CREATE TABLE ZLOCALMESSAGE (Z_PK INTEGER PRIMARY KEY, ZMAILBOXTYPE INTEGER, ZMESSAGEFILE VARCHAR);
            INSERT INTO ZLOCALMESSAGE VALUES (1, 1, '\(here)'), (2, 1, 'file:///etc/hosts'), (3, 1, '\(home.path)/../x'), (4, 1, NULL);
            """)
        let count = try XCTUnwrap(VoicemailFinder(home: home).run().found.first)
        XCTAssertEqual(count.rows, 4)
        XCTAssertEqual(count.withRecording, 1)
    }

    func testBackup() throws {
        try MadeUpHome.addBackup(home)
        let report = VoicemailFinder(home: home).run()
        let main = "iPhone or iPad backup 1, HomeDomain/Library/Voicemail"
        XCTAssertEqual(report.found, [
            VoicemailCount(place: main, rows: 5, withRecording: 3, withTranscript: 1, deleted: 2, spam: 1),
            VoicemailCount(place: main + "/A-<id>", rows: 5, withRecording: 0, withTranscript: 1, deleted: 2, spam: 1),
        ])
        XCTAssertTrue(report.text().contains("3 listed but not there"))
        XCTAssertFalse(report.text().contains("AppDomain"))
    }

    func testLockedBackupAndEmptyMac() throws {
        try MadeUpHome.addBackup(home, encrypted: true)
        let locked = VoicemailFinder(home: home).run()
        XCTAssertTrue(locked.text().contains("protected with a password: yes"))
        XCTAssertTrue(locked.found.isEmpty)
        try FileManager.default.removeItem(at: home.appendingPathComponent("Library"))
        let empty = VoicemailFinder(home: home).run()
        XCTAssertEqual(empty.summary, "No voicemail store with anything in it was found.")
        XCTAssertEqual(empty.refused, 0)
    }

    func testRefusedAndDamagedPlacesAreReported() throws {
        let closed = try MadeUpHome.folder(home, "Library/CallServices")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        let place = try MadeUpHome.folder(home, "Library/Voicemail")
        try (Data("SQLite format 3\0".utf8) + Data(repeating: 7, count: 5000)).write(to: place.appendingPathComponent("voicemail.db"))
        let report = VoicemailFinder(home: home).run()
        XCTAssertEqual(report.refused, 1)
        XCTAssertTrue(report.summary.hasSuffix("macOS did not allow one place."))
        XCTAssertTrue(report.text().contains("could not be read as a database"))
    }

    /// Apple's programs keep recent changes in a "-wal" file. They must be counted, without touching anything.
    func testReadsWhileAnotherProgramIsWriting() throws {
        let place = try MadeUpHome.folder(home, "Library/Application Support/com.apple.FaceTime")
        let file = place.appendingPathComponent("FaceTimeMessageStore.sqlitedb")
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &writer), SQLITE_OK)
        defer { sqlite3_close_v2(writer) }
        let setup = """
            PRAGMA journal_mode = WAL; PRAGMA wal_autocheckpoint = 0;
            CREATE TABLE ZSTOREDMESSAGE (Z_PK INTEGER PRIMARY KEY, ZMAILBOXTYPE INTEGER, ZMESSAGEFILE BLOB);
            PRAGMA wal_checkpoint(TRUNCATE);
            INSERT INTO ZSTOREDMESSAGE VALUES (1, 1, x'0102');
            """
        XCTAssertEqual(sqlite3_exec(writer, setup, nil, nil, nil), SQLITE_OK)
        // An unfinished write is open the whole time.
        XCTAssertEqual(sqlite3_exec(writer, "BEGIN IMMEDIATE; INSERT INTO ZSTOREDMESSAGE VALUES (2, 1, NULL)", nil, nil, nil), SQLITE_OK)
        let before = try snapshot()
        let report = VoicemailFinder(home: home).run()
        XCTAssertEqual(report.found.first?.rows, 1)
        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(sqlite3_exec(writer, "COMMIT", nil, nil, nil), SQLITE_OK, "The other program was disturbed")

        // The same files, left behind with no program running and no "-shm".
        let copy = home.appendingPathComponent("Library/Voicemail")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        for end in ["", "-wal"] { try FileManager.default.copyItem(atPath: file.path + end, toPath: copy.path + "/voicemail.db" + end) }
        let later = VoicemailFinder(home: home).run()
        let left = later.found.last
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: copy.path)), ["voicemail.db", "voicemail.db-wal"], "A file was created")
        XCTAssertTrue(left?.rows == 2 || later.text().contains("newest changes could not be read"))
    }

    func testStop() throws {
        try MadeUpHome.everything(home)
        XCTAssertTrue(VoicemailFinder(home: home).run(stop: { true }).summary.contains("not complete"))
    }

    /// macOS 27 dropped a file that the check relied on, and the app then always said "off".
    func testAMissingFileDoesNotMeanAccessIsOff() throws {
        let missing = home.path + "/missing", open = home.path + "/open", closed = home.path + "/closed"
        try Data("x".utf8).write(to: URL(fileURLWithPath: open))
        try Data("x".utf8).write(to: URL(fileURLWithPath: closed))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        XCTAssertEqual(VoicemailFinder.diskAccess(files: [missing]), .unknown)
        XCTAssertEqual(VoicemailFinder.diskAccess(files: [missing, closed]), .off)
        XCTAssertEqual(VoicemailFinder.diskAccess(files: [missing, open]), .on)
    }

    func testRedactor() {
        XCTAssertEqual(Redactor.folder("group.com.apple.FaceTime"), "group.com.apple.FaceTime")
        XCTAssertEqual(Redactor.folder("A-\(MadeUpHome.account)"), "A-<id>")
        for name in ["Mary Smith", "joe@example.com", "Zoë"] { XCTAssertEqual(Redactor.folder(name), "<hidden>") }
        for name in ["+15550100123", "555-010-0123", "call_5550100123"] { XCTAssertFalse(Redactor.folder(name).contains("555"), name) }
        XCTAssertNil(Redactor.fileType("Call from.Grandma"))
        XCTAssertEqual(Redactor.identifier("ZSTOREDMESSAGE"), "ZSTOREDMESSAGE")
        XCTAssertEqual(Redactor.identifier("Mary Smith"), "<hidden>")
    }
}
