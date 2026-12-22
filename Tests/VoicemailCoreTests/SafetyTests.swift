import Foundation
import MadeUpVoicemail
import XCTest
@testable import VoicemailCore

final class SafetyTests: StoreTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var ms: Int64 { Int64(now.timeIntervalSince1970 * 1000) }
    private var good: SafetyReport.Facts { .init(recording: .whole, lastChangeAt: ms - 4_000_000) }
    private var checked: SafetyReport.Checks { .init(archivedThrough: ms - 60_000, lastWasGood: true) }
    private func place(through: TimeInterval? = -3600, verified: TimeInterval? = -1800, sameDisk: Bool = false, uploaded: Bool = true) -> SafetyReport.Backup {
        .init(name: "Drive", verifiedThrough: through.map { now + $0 }, verifiedAt: verified.map { now + $0 }, isOnSameDisk: sameDisk, isUploaded: uploaded)
    }
    private func failed(_ f: SafetyReport.Facts, _ c: SafetyReport.Checks, _ b: [SafetyReport.Backup]) -> [SafetyReport.Kind] {
        SafetyReport.evaluate(f, checks: c, backups: b, now: now).checks.filter { !$0.passed }.map(\.kind)
    }

    private func failed(_ f: SafetyReport.Facts, _ b: [SafetyReport.Backup]) -> [SafetyReport.Kind] { failed(f, checked, b) }

    func testEveryDoubtMeansNo() {
        XCTAssertTrue(SafetyReport.evaluate(good, checks: checked, backups: [place()], now: now).isSafe)
        for c in [SafetyReport.Checks(archivedThrough: nil, lastWasGood: true), .init(archivedThrough: ms - 60_000, lastWasGood: false),
                  .init(archivedThrough: ms - 90_000_000, lastWasGood: true), .init(archivedThrough: ms + 5000, lastWasGood: true)] { XCTAssertEqual(failed(good, c, [place()]), [.archived]) }
        XCTAssertEqual(failed(.init(recording: .damaged, lastChangeAt: 0), [place()]), [.recording])
        XCTAssertEqual(failed(.init(recording: .missing("not on this Mac"), lastChangeAt: 0), [place()]), [.recording])
        for b in [[], [place(sameDisk: true)], [place(through: nil)], [place(verified: nil)], [place(verified: -31 * 86_400)], [place(through: 60)], [place(verified: 60)], [place(uploaded: false)],
                  [place(through: -4000)], [place(through: -5000)]] { XCTAssertEqual(failed(good, b), [.backup]) }
        // One good place is enough.
        XCTAssertEqual(failed(good, [place(sameDisk: true), place(uploaded: false), place()]), [])
    }

    private func facts() throws -> [Int64: SafetyReport.Facts] { var known = Set<String>(); return try archive.safetyFacts(known: &known) }

    func testFactsFromARealArchive() throws {
        try add("a", ago: 1)
        let lost = UUID(), file = try store.add(lost, from: maya, at: Date(timeIntervalSince1970: 1_700_000_000), seconds: 2, words: nil, sound: MadeUpStore.sound(seconds: 2))
        try FileManager.default.removeItem(at: store.fileURL(file))
        let before = nowMilliseconds()
        try check()
        let v = try all()
        XCTAssertEqual(try facts()[v[0].id]?.recording, .whole)
        XCTAssertEqual(try facts()[v[1].id]?.recording, .missing("not on this Mac"))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(facts()[v[0].id]).lastChangeAt, before)
        // One changed byte is noticed, and so is a file that disappears after it was read once.
        let url = archive.media.url(for: try XCTUnwrap(v[0].recording).sha256), whole = try Data(contentsOf: url)
        var known = Set<String>()
        XCTAssertEqual(try archive.safetyFacts(known: &known)[v[0].id]?.recording, .whole)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(try archive.safetyFacts(known: &known)[v[0].id]?.recording, .damaged)
        var bad = whole; bad[bad.count / 2] ^= 1
        try bad.write(to: url)
        XCTAssertEqual(try facts()[v[0].id]?.recording, .damaged)
    }

    func testOnlyNewContentNeedsANewBackup() throws {
        let id = try add("words")
        try check()
        let first = try XCTUnwrap(facts().values.first).lastChangeAt
        let importer = Importer(archive: archive, home: store.home.path)
        importer.now = { first + 1_000_000 }
        try store.set("ZISREAD", .int(0), for: id); try store.set("ZMAILBOXTYPE", .int(2), for: id)
        XCTAssertEqual(try importer.run().changed, 1)
        XCTAssertEqual(try facts().values.first?.lastChangeAt, first, "moving it to the trash is not new content")
        try store.set("ZTRANSCRIPTDATA", .blob(MadeUpStore.words([("other", 0)])), for: id)
        try importer.run()
        XCTAssertEqual(try facts().values.first?.lastChangeAt, first + 1_000_000)
    }

    func testFavoritesAndIdenticalRecordings() throws {
        let sound = MadeUpStore.sound(seconds: 2)
        for i in 0..<3 { try store.add(UUID(), from: maya, at: Date(timeIntervalSince1970: 1_790_000_000 + Double(i)), seconds: 2, words: nil, sound: sound) }
        try add()
        try check()
        let s = try archive.status()
        XCTAssertEqual([s.voicemails, s.withRecording, s.missingRecordings, s.identical], [4, 4, 0, 2])
        let id = try all()[0].id
        try archive.setFavorite(true, id); try archive.setFavorite(true, id)
        XCTAssertEqual(try all().map(\.isFavorite), [true, false, false, false])
        try check()
        XCTAssertEqual(try all().count(where: \.isFavorite), 1, "a check leaves favorites alone")
        try archive.setFavorite(false, id)
        XCTAssertEqual(try all().count(where: \.isFavorite), 0)
    }

    func testNewVersions() {
        func read(_ tag: String, url: String = "https://github.com/AxialForge/voicemail-archiver/releases/tag/v1", more: String = "", current: String = "0.9.0") -> String? {
            NewVersion.read(Data(#"{"tag_name":"\#(tag)","html_url":"\#(url)"\#(more)}"#.utf8), current: current)?.version
        }
        XCTAssertEqual(read("v0.10.0"), "0.10.0", "ten is more than nine")
        XCTAssertEqual(read("v1.0"), "1.0")
        for tag in ["v0.9.0", "v0.9", "0.8.9", "v1.0-beta", "latest", "", "v1..2", "v99999999.0"] { XCTAssertNil(read(tag), tag) }
        for url in ["https://evil.example/voicemail-archiver", "https://github.com/AxialForge/voicemail-archiver.evil/releases/", "https://github.com/AxialForge/message-archiver/releases/tag/v2"] { XCTAssertNil(read("v2.0", url: url)) }
        XCTAssertNil(read("v2.0", more: #","prerelease":true"#))
        XCTAssertNil(NewVersion.read(Data("<html>".utf8), current: "0.9.0"))
    }

    func testAnArchiveFromVersion02() throws {
        try add("words"); try check()
        try archive.setFavorite(true, all()[0].id)
        let before = try all()
        try archive.db.execute("DROP TABLE own_transcript; PRAGMA user_version = 2")
        archive = nil
        archive = try Archive.open(at: folder, key: key)
        XCTAssertEqual(try all(), before)
        XCTAssertEqual(try check(), RunSummary())
    }

    /// Real archives were made by 0.1. Opening one with this version must keep everything.
    func testAnArchiveFromTheFirstVersion() throws {
        try add("old words", box: 2); try check()
        let before = try all(), sound = try bytes(before[0])
        // Back to how 0.1 left it.
        try archive.db.execute("DROP TABLE own_transcript; DROP TABLE favorite; ALTER TABLE voicemail DROP COLUMN changed_at; PRAGMA user_version = 1")
        archive = nil
        archive = try Archive.open(at: folder, key: key)
        XCTAssertEqual(try archive.db.integer("PRAGMA user_version"), 3)
        XCTAssertEqual(try all(), before)
        XCTAssertEqual(try bytes(all()[0]), sound)
        XCTAssertEqual(try archive.verify(), [])
        XCTAssertEqual(try check(), RunSummary())
        XCTAssertEqual(try facts().values.first?.recording, .whole)
    }
}
