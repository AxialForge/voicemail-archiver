import AVFoundation
import Foundation
import MadeUpVoicemail
import XCTest
@testable import VoicemailCore

final class ExportTests: StoreTestCase {
    func testExportPlaysAnywhereAndNothingBecomesCode() throws {
        try add("<script>alert(1)</script> & \"hi\"", seconds: 4)
        try add("second", seconds: 4) // the same minute and caller: the names must differ
        try store.add(UUID(), from: "../../evil", at: Date(timeIntervalSince1970: 1_780_000_000), seconds: 2, words: nil, sound: MadeUpStore.video(), video: true)
        try store.add(UUID(), from: nil, at: Date(timeIntervalSince1970: 1_770_000_000), seconds: 2, words: nil, sound: nil)
        try check()
        let out = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let e = Exporter(archive: archive) { $0 == self.maya ? "Maya <b>" : $0 }
        let r = try e.export(all(), title: "Voicemails", into: out)
        XCTAssertEqual([r.voicemails, r.recordings, r.problems], [4, 3, 0])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["Voicemails"])
        let sounds = try FileManager.default.contentsOfDirectory(atPath: r.folder.path).filter { $0.hasSuffix(".m4a") }
        XCTAssertEqual(sounds.count, 2)
        for s in sounds { XCTAssertEqual(try AVAudioPlayer(contentsOf: r.folder.appendingPathComponent(s)).duration, 4, accuracy: 0.3) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: r.folder.path + "/originals").count, 3)
        let page = try String(contentsOf: r.folder.appendingPathComponent("Voicemails.html"), encoding: .utf8)
        XCTAssertFalse(page.contains("<script")); XCTAssertFalse(page.contains("Maya <b>"))
        XCTAssertTrue(page.contains("&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;hi&quot;"))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: Data(contentsOf: r.folder.appendingPathComponent("voicemails.json"))) as? [Any])?.count, 4)
        // Again: nothing is overwritten.
        XCTAssertEqual(try e.export(all(), title: "Voicemails", into: out).folder.lastPathComponent, "Voicemails 2")
    }

    func testCancelLeavesNothing() throws {
        for i in 0..<3 { try add("v\(i)", ago: Double(i * 100)) }
        try check()
        let out = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let e = Exporter(archive: archive) { $0 }
        var asked = 0
        e.isCancelled = { asked += 1; return asked > 2 }
        XCTAssertThrowsError(try e.export(all(), title: "x", into: out)) { XCTAssertTrue($0 is Cancelled) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
    }

    func testSaveOne() throws {
        try add(seconds: 3); try check()
        let e = Exporter(archive: archive) { $0 }, v = try all()[0]
        let easy = root.appendingPathComponent("a.m4a"), original = root.appendingPathComponent("a.amr")
        try e.save(v, to: easy); try e.save(v, to: original)
        XCTAssertEqual(try AVAudioPlayer(contentsOf: easy).duration, 3, accuracy: 0.3)
        XCTAssertEqual(try Data(contentsOf: original), try bytes(v))
    }
}
