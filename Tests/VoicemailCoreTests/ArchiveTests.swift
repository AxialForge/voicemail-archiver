import AVFoundation
import Foundation
import MadeUpVoicemail
import XCTest
@testable import VoicemailCore

struct Crash: Error {}

class StoreTestCase: XCTestCase {
    var root: URL!, store: MadeUpStore!, archive: Archive!, key: MasterKey!
    var folder: URL { root.appendingPathComponent("archive") }
    let maya = "+12165550142"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try MadeUpStore(at: root.appendingPathComponent("home"))
        let file = root.appendingPathComponent("key")
        (archive, key) = try Archive.create(at: folder) { _ in FileKeyStore(file) }
    }
    override func tearDownWithError() throws { (archive, store) = (nil, nil); try FileManager.default.removeItem(at: root) }

    /// Every made-up sound is different. A random one repeats now and then, and the archive stores equal sounds once.
    private var seed: UInt8 = 10
    private func nextSeed() -> UInt8 { seed += 1; return seed }

    @discardableResult func check() throws -> RunSummary { try Importer(archive: archive, home: store.home.path).run() }
    func all() throws -> [Voicemail] { try archive.voicemails() }
    @discardableResult func add(_ text: String = "secret words", box: Int64 = 0, seconds: Double = 2, ago: Double = 0) throws -> UUID {
        let id = UUID()
        try store.add(id, from: maya, at: Date(timeIntervalSince1970: 1_790_000_000 - ago), seconds: seconds, words: MadeUpStore.words([(text, 0.5)]),
                      sound: MadeUpStore.sound(seconds: seconds, seed: nextSeed()), mailbox: box)
        return id
    }
    func bytes(_ v: Voicemail) throws -> Data {
        var d = Data()
        try archive.media.read(XCTUnwrap(v.recording).sha256) { d.append($0) }
        return d
    }
}

final class ArchiveTests: StoreTestCase {
    func testEverythingIsKept() throws {
        let id = UUID(), sound = MadeUpStore.sound(seconds: 3)
        try store.add(id, from: maya, at: Date(timeIntervalSince1970: 1_790_000_000.25), seconds: 3.4, words: MadeUpStore.words([("Hello.", 0), ("It's Maya.", 1.25)]), sound: sound, isRead: false)
        try store.add(UUID(), from: "maya@example.com", at: Date(timeIntervalSince1970: 1_780_000_000), seconds: 1, words: nil, sound: MadeUpStore.video(), video: true)
        XCTAssertEqual(try check(), RunSummary(newVoicemails: 2, newRecordings: 2))
        let v = try all()
        XCTAssertEqual(v.map(\.sourceID).first, id.uuidString)
        XCTAssertEqual([v[0].caller, v[0].recipient, v[0].transcript], [maya, "+12165550100", "Hello. It's Maya."])
        XCTAssertEqual(v[0].parts, [.init(text: "Hello.", start: 0), .init(text: "It's Maya.", start: 1.25)])
        XCTAssertEqual(v[0].receivedAt, 1_790_000_000_250)
        XCTAssertEqual(v[0].duration, 3.4)
        XCTAssertEqual([v[0].isRead, v[0].isVideo, v[1].isVideo], [false, false, true])
        XCTAssertEqual([v[0].recording?.type, v[1].recording?.type], ["amr", "mov"])
        XCTAssertEqual(try bytes(v[0]), sound)
        XCTAssertNil(v[0].problem)
        // The made-up AMR really plays, so the player can be tested with it.
        XCTAssertEqual(try AVAudioPlayer(data: sound).duration, 3, accuracy: 0.1)
        XCTAssertEqual(try check(), RunSummary())
        XCTAssertEqual(try all().count, 2)
        XCTAssertEqual(try archive.verify(), [])
    }

    func testMailboxesAndDeleting() throws {
        let a = try add("one", ago: 1), b = try add("two", box: 1, ago: 2), c = try add("three", box: 2, ago: 3)
        try check()
        XCTAssertEqual(try all().map(\.mailbox), [.inbox, .spam, .deleted])
        let firstSeen = try XCTUnwrap(all()[2].trashedAt)
        // Moved to the trash, then removed from the Mac for good.
        try store.set("ZMAILBOXTYPE", .int(2), for: a)
        try store.set("ZISREAD", .int(0), for: c)
        XCTAssertEqual(try check().changed, 2)
        XCTAssertNotNil(try all()[0].trashedAt)
        XCTAssertEqual(try all()[2].trashedAt, firstSeen, "the day it was deleted must not move")
        try store.remove(a)
        try check()
        var v = try all()
        XCTAssertNotNil(v[0].goneAt)
        XCTAssertEqual(v[0].transcript, "one")
        XCTAssertNoThrow(try bytes(v[0]))
        XCTAssertNil(v[1].goneAt)
        // Everything gone at once is more likely a sync problem.
        try store.remove(b); try store.remove(c)
        XCTAssertEqual(try check().notes.count, 1)
        XCTAssertNil(try all()[1].goneAt)
        // One that comes back is not gone.
        try add("new"); try check()
        XCTAssertNotNil(try all().first { $0.sourceID == b.uuidString }?.goneAt)
        try store.add(b, from: maya, at: Date(timeIntervalSince1970: 1_790_000_000 - 2), seconds: 2, words: nil, sound: MadeUpStore.sound(seconds: 2), mailbox: 0)
        try check()
        v = try all().filter { $0.sourceID == b.uuidString }
        XCTAssertEqual(v.count, 1)
        XCTAssertNil(v[0].goneAt)
        XCTAssertNil(v[0].trashedAt)
        XCTAssertEqual(v[0].transcript, "two", "a transcript Apple takes away stays")
    }

    func testApplesOwnDeletionDateWins() throws {
        let id = try add(box: 2)
        try store.set("ZDATEDELETED", .real(Date(timeIntervalSince1970: 1_790_000_500).timeIntervalSinceReferenceDate), for: id)
        try check()
        XCTAssertEqual(try all()[0].trashedAt, 1_790_000_500_000)
    }

    func testRecordingThatArrivesLater() throws {
        let sound = MadeUpStore.sound(seconds: 2), id = UUID()
        let name = try store.add(id, from: maya, at: Date(), seconds: 2, words: nil, sound: sound)
        // Only half of it is here.
        try sound.prefix(100).write(to: store.fileURL(name))
        XCTAssertEqual(try check().missingRecordings, 1)
        XCTAssertEqual(try all()[0].problem, "not complete yet")
        try FileManager.default.removeItem(at: store.fileURL(name))
        try check()
        XCTAssertEqual(try all()[0].problem, "not on this Mac")
        try sound.write(to: store.fileURL(name))
        XCTAssertEqual(try check(), RunSummary(newRecordings: 1))
        XCTAssertEqual(try bytes(all()[0]), sound)
        XCTAssertNil(try all()[0].problem)
    }

    func testCopyInAssetsIsUsed() throws {
        let sound = MadeUpStore.sound(seconds: 2)
        let name = try store.add(UUID(), from: maya, at: Date(), seconds: 2, words: nil, sound: sound, copyInAssets: true)
        try FileManager.default.removeItem(at: store.fileURL(name))
        try check()
        XCTAssertEqual(try bytes(all()[0]), sound)
    }

    func testTranscriptChangesKeepTheOldOne() throws {
        let id = try add("first try")
        try check()
        try store.set("ZTRANSCRIPTDATA", .blob(MadeUpStore.words([("better try", 0)])), for: id)
        try check()
        XCTAssertEqual(try all()[0].transcript, "better try")
        XCTAssertEqual(try archive.db.rows("SELECT transcript FROM voicemail_version") { $0.text(0) }, ["first try"])
        try store.set("ZTRANSCRIPTDATA", .null, for: id)
        try check()
        XCTAssertEqual(try all()[0].transcript, "better try")
        XCTAssertEqual(try all()[0].parts.count, 1)
        // An unknown format is kept as it is, and said so.
        let other = UUID()
        try store.add(other, from: maya, at: Date(), seconds: 1, words: Data([0xFF, 0xFE, 1, 2, 3]), sound: nil)
        try check()
        XCTAssertTrue(try XCTUnwrap(all().first { $0.sourceID == other.uuidString }).hasUnreadTranscript)
    }

    /// Killed at every point where it can be killed: nothing is lost and nothing is doubled.
    func testCrashAnywhere() throws {
        for i in 0..<4 { try add("v\(i)", ago: Double(i)) }
        var stops = 0
        while true {
            var left = stops
            let importer = Importer(archive: archive, home: store.home.path)
            importer.checkpoint = { _ in if left == 0 { throw Crash() }; left -= 1 }
            do { try importer.run(); break } catch is Crash { stops += 1 }
            XCTAssertEqual(try archive.verify(), [])
            for v in try all() where v.recording != nil { XCTAssertNoThrow(try bytes(v)) }
        }
        XCTAssertGreaterThanOrEqual(stops, 4)
        XCTAssertEqual(try all().count, 4)
        XCTAssertEqual(try archive.status().withRecording, 4)
        XCTAssertEqual(try archive.runs().first?.status, "ok")
    }

    func testAppleIsNeverChangedOrDisturbed() throws {
        try add(); try add()
        try store.db.execute("BEGIN IMMEDIATE") // Apple's service is in the middle of something
        let before = try snapshot()
        try check()
        XCTAssertEqual(try snapshot(), before)
        XCTAssertNoThrow(try store.db.execute("COMMIT"))
        XCTAssertEqual(try all().count, 2, "changes still in the -wal file count")
    }

    func testChangesLeftBehindWithoutTheService() throws {
        try add(); try add()
        // A copy with a "-wal" but no "-shm", as after a crash.
        let other = root.appendingPathComponent("other"), place = other.appendingPathComponent(VoicemailSource.folder + "/x")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for name in ["FaceTimeMessageStore-local.sqlitedb", "FaceTimeMessageStore-local.sqlitedb-wal", ".FaceTimeMessageStore-local_SUPPORT"] {
            try FileManager.default.copyItem(at: store.account.appendingPathComponent(name), to: place.appendingPathComponent(name))
        }
        XCTAssertEqual(try Importer(archive: archive, home: other.path).run(), RunSummary(newVoicemails: 2, newRecordings: 2))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.path).count, 3, "nothing was added")
    }

    private func snapshot() throws -> [String: String] {
        var out: [String: String] = [:]
        for case let path as String in FileManager.default.enumerator(atPath: store.home.path)! {
            var info = stat(); lstat(store.home.path + "/" + path, &info)
            out[path] = "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(FileManager.default.contents(atPath: store.home.path + "/" + path)?.hashValue ?? 0)"
        }
        return out
    }

    func testUnknownLayoutStopsBeforeTheArchiveChanges() throws {
        try add(); try check()
        try store.db.execute("ALTER TABLE ZSTOREDMESSAGE RENAME COLUMN ZMAILBOXTYPE TO ZNEWNAME")
        XCTAssertThrowsError(try check()) { XCTAssertEqual($0 as? ArchiveError, .unsupportedSource(missing: ["ZMAILBOXTYPE"])) }
        XCTAssertEqual(try all().count, 1)
        XCTAssertNil(try all()[0].goneAt)
        XCTAssertThrowsError(try Importer(archive: archive, home: root.path + "/nobody").run()) { guard case ArchiveError.sourceNotFound = $0 else { return XCTFail("\($0)") } }
        XCTAssertEqual(try archive.runs().first?.status, "failed")
    }

    func testNoFullDiskAccessIsNotAnEmptyMac() throws {
        try add(); try check()
        let place = root.appendingPathComponent("home/" + VoicemailSource.folder)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: place.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: place.path) }
        XCTAssertThrowsError(try check()) { guard case ArchiveError.noAccess = $0 else { return XCTFail("\($0)") } }
        XCTAssertNil(try all()[0].goneAt)
    }

    func testNothingArchivedCanBeDeleted() throws {
        try add(); try check()
        for table in ["voicemail", "recording"] { XCTAssertThrowsError(try archive.db.execute("PRAGMA foreign_keys = OFF; DELETE FROM \(table)")) }
        XCTAssertEqual(try all().count, 1)
    }

    func testTheArchiveIsUnreadableWithoutTheKey() throws {
        try add("secret words", box: 2); try check()
        try archive.db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! where !url.hasDirectoryPath {
            let d = try Data(contentsOf: url)
            for word in ["secret words", "2165550142", "#!AMR", "SQLite format"] { XCTAssertNil(d.range(of: Data(word.utf8)), "\(word) in \(url.lastPathComponent)") }
        }
        XCTAssertThrowsError(try Archive.open(at: folder, key: MasterKey())) { XCTAssertEqual($0 as? ArchiveError, .wrongKey) }
        XCTAssertEqual(try Archive.open(at: folder, key: MasterKey(recoveryKey: key.recoveryKey.lowercased())).voicemails().count, 1)
    }

    func testAnotherAppsArchiveIsLeftAlone() throws {
        let other = root.appendingPathComponent("Message Archive")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(#"{"format":1,"id":"X"}"#.utf8).write(to: other.appendingPathComponent("archive.json"))
        try Data("x".utf8).write(to: other.appendingPathComponent("archive.db"))
        XCTAssertFalse(Archive.exists(at: other))
        XCTAssertThrowsError(try Archive.create(at: other) { _ in FileKeyStore(self.root.appendingPathComponent("k2")) })
        XCTAssertEqual(try String(contentsOf: other.appendingPathComponent("archive.db"), encoding: .utf8), "x")
    }

    func testReferences() {
        let name = UUID(), good = MadeUpStore.reference(size: 40_700, name: name)
        XCTAssertEqual(good.count, 64)
        XCTAssertEqual(Reference(good), Reference(good + Data([0])))
        XCTAssertEqual(Reference(good)?.name, name.uuidString)
        XCTAssertEqual(Reference(good)?.size, 40_700)
        XCTAssertNil(Reference(good.prefix(63)))
        XCTAssertNil(Reference(good.prefix(28) + Data("../../../../../../etc/passwd/../../a".utf8)))
    }

    func testTranscriptFormats() throws {
        XCTAssertEqual(Transcript(MadeUpStore.words([("a", 0)], formatted: "A, b."))?.text, "A, b.")
        let inside = try JSONSerialization.data(withJSONObject: ["protobufData": MadeUpStore.words([("from json", 0)]).base64EncodedString()])
        XCTAssertEqual(Transcript(inside)?.text, "from json")
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.encode("the older kind", forKey: "transcriptionString")
        archiver.finishEncoding()
        XCTAssertEqual(Transcript(archiver.encodedData)?.text, "the older kind")
        for bad in [nil, Data(), Data([1]), Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]), Data("{".utf8), Data("bplist00x".utf8)] { XCTAssertNil(Transcript(bad)) }
        // Noise must never crash it.
        var r = SystemRandomNumberGenerator()
        for _ in 0..<5_000 { _ = Transcript(Data((0..<Int.random(in: 1...60)).map { _ in UInt8.random(in: 0...255, using: &r) })) }
    }
}

final class BackupTests: StoreTestCase {
    func testRestoreWithOnlyTheRecoveryKey() throws {
        for i in 0..<5 { try add("words \(i)", ago: Double(i)) }
        try check()
        let written = key.recoveryKey, before = try all()
        for style in [BackupSet.Style.files, .packs] {
            let drive = root.appendingPathComponent("drive-" + style.rawValue)
            try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
            XCTAssertEqual(try BackupRunner(archive: archive, into: drive, style: style).run().copiedFiles, 5)
            XCTAssertEqual(try BackupRunner(archive: archive, into: drive, style: style).run().copiedFiles, 0)
        }
        archive = nil
        try FileManager.default.removeItem(at: folder)
        for style in ["files", "packs"] {
            let set = try BackupSet(at: root.appendingPathComponent("drive-" + style)), new = root.appendingPathComponent("new-" + style)
            XCTAssertThrowsError(try Restorer(set, key: MasterKey())) { XCTAssertEqual($0 as? ArchiveError, .wrongKey) }
            let restorer = try Restorer(set, key: MasterKey(recoveryKey: written))
            XCTAssertEqual(try restorer.verify(), [])
            let r = try restorer.restore(XCTUnwrap(set.snapshots().first), to: new)
            XCTAssertEqual([r.voicemails, r.lostMedia], [5, 0])
            archive = try Archive.open(at: new, key: MasterKey(recoveryKey: written))
            XCTAssertEqual(try all(), before)
            XCTAssertEqual(try archive.verify(), [])
            XCTAssertEqual(try check(), RunSummary(), "it goes on where it left off")
        }
    }

    /// Two voicemails share one stored recording. A restore must bring back both.
    func testIdenticalRecordingsSurviveARestore() throws {
        let sound = MadeUpStore.sound(seconds: 2, seed: 5)
        for i in 0..<2 { try store.add(UUID(), from: maya, at: Date(timeIntervalSince1970: 1_790_000_000 + Double(i)), seconds: 2, words: nil, sound: sound) }
        for i in 0..<3 { try add("other \(i)", ago: Double(i + 5)) }
        try check()
        let before = try all()
        for style in [BackupSet.Style.files, .packs] {
            let drive = root.appendingPathComponent("twins-" + style.rawValue), new = root.appendingPathComponent("back-" + style.rawValue)
            try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
            XCTAssertEqual(try BackupRunner(archive: archive, into: drive, style: style).run().copiedFiles, 4)
            let set = try BackupSet(at: drive), restorer = try Restorer(set, key: key)
            XCTAssertEqual(try restorer.verify(), [])
            XCTAssertEqual(try restorer.restore(XCTUnwrap(set.snapshots().first), to: new).lostMedia, 0)
            let back = try Archive.open(at: new, key: key)
            XCTAssertEqual(try back.voicemails(), before)
            for v in try back.voicemails() { XCTAssertNoThrow(try back.media.read(XCTUnwrap(v.recording).sha256) { _ in }) }
        }
    }

    /// Four voicemails, and a drive with a backup of them.
    private func backedUp(_ style: BackupSet.Style, _ name: String, at date: Date = Date()) throws -> (drive: URL, set: BackupSet) {
        let drive = root.appendingPathComponent(name + "-" + style.rawValue)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        return (drive, try BackupSet(at: backUp(to: drive, style, at: date).set))
    }
    @discardableResult private func backUp(to drive: URL, _ style: BackupSet.Style = .files, at date: Date) throws -> BackupRunner.Result {
        let r = BackupRunner(archive: archive, into: drive, style: style)
        (r.now, r.packSize) = (date, 1) // one recording in each pack
        return try r.run()
    }

    /// Unplugging must stop a restore. It used to end as a success, with everything after that moment missing.
    func testADriveThatDisappearsStopsTheRestore() throws {
        for i in 0..<4 { try add("w\(i)", ago: Double(i)) }
        try check()
        for style in [BackupSet.Style.files, .packs] {
            let (place, set) = try backedUp(style, "gone"), target = root.appendingPathComponent("half-" + style.rawValue), r = try Restorer(set, key: key)
            r.progress = { done, _ in if done == 1 { try? FileManager.default.moveItem(at: place, to: place.appendingPathExtension("away")) } }
            XCTAssertThrowsError(try r.restore(XCTUnwrap(set.snapshots().first), to: target)) { XCTAssertEqual($0 as? ArchiveError, .unreachable(set.folder.path)) }
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            // Plugged in again, it works, also if something was left behind.
            try FileManager.default.moveItem(at: place.appendingPathExtension("away"), to: place)
            try FileManager.default.createDirectory(at: root.appendingPathComponent(target.lastPathComponent + " (unfinished)"), withIntermediateDirectories: true)
            let back = try Restorer(set, key: key).restore(XCTUnwrap(set.snapshots().first), to: target)
            XCTAssertEqual([back.voicemails, back.lostMedia], [4, 0])
        }
    }

    func testADamagedArchiveNeverReplacesAGoodBackup() throws {
        for i in 0..<4 { try add("w\(i)", ago: Double(i)) }
        try check()
        let (drive, set) = try backedUp(.files, "good", at: Date() - 60)
        let mine = archive.media.url(for: try XCTUnwrap(all()[0].recording).sha256), theirs = set.file(named: mine.lastPathComponent), good = try Data(contentsOf: mine)
        try good.prefix(500).write(to: mine)
        var r = try backUp(to: drive, at: Date())
        XCTAssertEqual([r.copiedFiles, r.snapshot.missingMedia], [0, 0])
        XCTAssertEqual(try Restorer(set, key: key).verify(), [], "the backup still has the good one")
        // Both are damaged: the backup says so.
        try good.prefix(400).write(to: theirs)
        r = try backUp(to: drive, at: Date() + 60)
        XCTAssertEqual([r.copiedFiles, r.snapshot.missingMedia], [0, 1])
        // The other way round, the archive's good copy still replaces the bad one.
        try good.write(to: mine)
        r = try backUp(to: drive, at: Date() + 120)
        XCTAssertEqual([r.copiedFiles, r.snapshot.missingMedia], [1, 0])
        XCTAssertEqual(try Restorer(set, key: key).verify(), [])
    }

    /// A damaged database cannot be told from a wrong key by opening it.
    func testADamagedNewestRestorePointDoesNotBlameTheKey() throws {
        for i in 0..<4 { try add("w\(i)", ago: Double(i)) }
        try check()
        let (drive, set) = try backedUp(.files, "damaged", at: Date() - 3 * 86_400)
        try backUp(to: drive, at: Date())
        let points = set.snapshots()
        XCTAssertEqual(points.count, 2)
        var bytes = try Data(contentsOf: set.database(of: points[0]))
        bytes[100] ^= 1
        try bytes.write(to: set.database(of: points[0]))
        let back = try Restorer(set, key: key).restore(points[1], to: root.appendingPathComponent("older"))
        XCTAssertEqual([back.voicemails, back.lostMedia], [4, 0])
        XCTAssertThrowsError(try Restorer(set, key: MasterKey())) { XCTAssertEqual($0 as? ArchiveError, .wrongKey) }
    }

    func testDamageIsFound() throws {
        for i in 0..<3 { try add("w\(i)", ago: Double(i)) }
        try check()
        let drive = root.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        let set = try BackupSet(at: BackupRunner(archive: archive, into: drive, style: .files).run().set)
        let file = set.file(named: archive.media.url(for: try XCTUnwrap(all()[0].recording).sha256).lastPathComponent)
        var d = try Data(contentsOf: file); d[d.count / 2] ^= 1; try d.write(to: file)
        XCTAssertEqual(try Restorer(set, key: key).verify().count, 1)
        XCTAssertEqual(try Restorer(set, key: key).restore(XCTUnwrap(set.snapshots().first), to: root.appendingPathComponent("r")).lostMedia, 1)
    }
}
