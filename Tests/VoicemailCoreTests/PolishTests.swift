import Foundation
import MadeUpVoicemail
import XCTest
@testable import VoicemailCore

final class PolishTests: StoreTestCase {
    /// A copy of the main file alone, as someone might make by hand.
    private func mainFileAlone() throws -> Archive {
        let copy = root.appendingPathComponent("copy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        for name in ["archive.db", "archive.json"] { try FileManager.default.copyItem(at: folder.appendingPathComponent(name), to: copy.appendingPathComponent(name)) }
        return try Archive.open(at: copy, key: key)
    }

    func testTheMainFileIsCompleteAfterEveryChange() async throws {
        // The window has its own connection open all the time.
        let window = try Archive.open(at: folder, key: key)
        try add("words"); _ = try window.voicemails()
        try check()
        XCTAssertEqual(try mainFileAlone().voicemails().count, 1)
        try add("more"); try check()
        XCTAssertEqual(try mainFileAlone().voicemails().count, 2)
        let id = try all()[0].id
        try window.setFavorite(true, id)
        XCTAssertEqual(try mainFileAlone().voicemails().count(where: \.isFavorite), 1)
        try store.add(UUID(), from: maya, at: Date(), seconds: 2, words: nil, sound: MadeUpStore.sound(seconds: 2)); try check()
        try await TranscriptWriter(archive: archive) { _ in OwnTranscript(parts: [.init(text: "mine", start: 0)], confidence: 1) }.run()
        XCTAssertEqual(try mainFileAlone().voicemails().count { $0.words == "mine" }, 1)
        XCTAssertEqual(try window.voicemails(), try all())
    }

    /// Someone reading at that moment must not be disturbed, and must not hold up the check for long.
    func testSettlingWhileSomeoneReads() throws {
        try add(); try check()
        let reader = try Archive.open(at: folder, key: key)
        try reader.db.execute("BEGIN"); _ = try reader.voicemails()
        try add("second")
        let start = Date()
        XCTAssertEqual(try check().newVoicemails, 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertEqual(try reader.voicemails().count, 1)
        try reader.db.execute("COMMIT")
        XCTAssertEqual(try reader.voicemails().count, 2)
        try check()
        XCTAssertEqual(try mainFileAlone().voicemails().count, 2)
    }

    func testTheReportGivesNothingAway() throws {
        try add("secret words"); try check()
        try store.db.execute("ALTER TABLE ZSTOREDMESSAGE RENAME COLUMN ZMAILBOXTYPE TO ZBOX; CREATE TABLE \"Maya Chen\" (\"+12165550142\" TEXT, ok TEXT); CREATE TABLE t2165550142 (a TEXT)")
        let errors: [Error] = [ArchiveError.unsupportedSource(missing: ["ZMAILBOXTYPE", "Maya Chen"]), ArchiveError.noAccess("/Users/someone/x"), ArchiveError.sourceNotFound("/Users/someone"),
                               ArchiveError.cannotWrite("/Users/someone"), DatabaseError(code: 11, message: "/Users/someone"), Crash()]
        for e in errors {
            for home in [store.home.path, "/Users/someone"] {
                let text = ProblemReport.text(for: e, home: home, mayRead: true, app: "1.0")
                for secret in ["secret", "2165550142", "Maya", "someone", "/Users", "made up", root.path, "1790000000"] { XCTAssertFalse(text.contains(secret), "\(secret) in \(text)") }
            }
        }
        let text = ProblemReport.text(for: errors[0], home: store.home.path, mayRead: true, app: "1.0")
        XCTAssertTrue(text.contains("missing ZMAILBOXTYPE, (hidden)")); XCTAssertTrue(text.contains("ZSTOREDMESSAGE: ")); XCTAssertTrue(text.contains("ZBOX")); XCTAssertTrue(text.contains("(hidden): (hidden), ok"))
        XCTAssertFalse(ProblemReport.text(for: errors[0], home: store.home.path, mayRead: false, app: "1.0").contains("ZBOX"))
        XCTAssertEqual(errors.map(ProblemReport.help(for:)), [.newVersion, .fullDiskAccess, .newVersion, .none, .newVersion, .none])
    }
}
