import AVFoundation
import Foundation
import MadeUpVoicemail
import XCTest
@testable import VoicemailCore

final class OwnTranscriptTests: StoreTestCase {
    private var heard: [Data] = []
    private func write(only id: Int64? = nil, _ text: String = "made here") async throws -> Int {
        try await TranscriptWriter(archive: archive) { self.heard.append($0); return OwnTranscript(parts: [.init(text: " \(text) ", start: 0.5)], confidence: 0.8) }.run(only: id)
    }
    @discardableResult private func addSilent(_ sound: Data? = MadeUpStore.sound(seconds: 2)) throws -> UUID {
        let id = UUID()
        try store.add(id, from: maya, at: Date(timeIntervalSince1970: 1_700_000_000), seconds: 2, words: nil, sound: sound)
        return id
    }

    func testOnlyMissingOnesAndOnlyOnce() async throws {
        try add("from Apple"); let id = try addSilent(); try addSilent(nil)
        try check()
        let n = try await write(), again = try await write()
        XCTAssertEqual([n, again, heard.count], [1, 0, 1])
        XCTAssertEqual(heard[0], MadeUpStore.sound(seconds: 2))
        let v = try XCTUnwrap(all().first { $0.sourceID == id.uuidString })
        XCTAssertEqual([v.words, v.transcript], ["made here", nil])
        XCTAssertEqual(v.wordParts, [.init(text: "made here", start: 0.5)])
        XCTAssertTrue(v.isWrittenHere)
        XCTAssertFalse(try all()[0].isWrittenHere)
        XCTAssertEqual(try archive.status().withTranscript, 2)
        XCTAssertEqual(try check(), RunSummary(missingRecordings: 1), "a check leaves it alone")
        // Asked for by hand, it is done again.
        let redo = try await write(only: v.id, "better")
        XCTAssertEqual(redo, 1)
        XCTAssertEqual(try all().first { $0.id == v.id }?.words, "better")
        // It can be made again at any time, so it does not call for a new backup.
        var known = Set<String>()
        XCTAssertLessThan(try XCTUnwrap(archive.safetyFacts(known: &known)[v.id]).lastChangeAt, try archive.db.integer("SELECT MAX(made_at) + 1 FROM own_transcript"))
    }

    func testApplesOwnWinsWhenItArrives() async throws {
        let id = try addSilent(); try check()
        _ = try await write()
        try store.set("ZTRANSCRIPTDATA", .blob(MadeUpStore.words([("Apple's words", 0)])), for: id)
        try check()
        let v = try all()[0]
        XCTAssertEqual(v.words, "Apple's words")
        XCTAssertFalse(v.isWrittenHere)
    }

    func testNoWordsUnreadableSoundAndFailures() async throws {
        let a = try addSilent(); try check()
        _ = try await TranscriptWriter(archive: archive) { _ in OwnTranscript(parts: [.init(text: "  ", start: 0)], confidence: nil) }.run()
        XCTAssertNil(try all()[0].words)
        XCTAssertEqual(try all()[0].own?.text, "")
        try addSilent(MadeUpStore.sound(seconds: 3)); try check()
        _ = try await TranscriptWriter(archive: archive) { _ in throw UnreadableSound() }.run()
        XCTAssertNotNil(try all().first { $0.sourceID != a.uuidString }?.own?.problem)
        // Any other failure is tried again at the next check.
        try addSilent(MadeUpStore.sound(seconds: 4)); try check()
        do { _ = try await TranscriptWriter(archive: archive) { _ in throw Crash() }.run(); XCTFail("must throw") } catch is Crash {}
        let later = try await write()
        XCTAssertEqual(later, 1)
    }

    func testDecodingInMemory() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        let frames = try SoundDecoder.decode(MadeUpStore.sound(seconds: 3), to: format).reduce(0) { $0 + Int($1.frameLength) }
        XCTAssertEqual(Double(frames) / 16_000, 3, accuracy: 0.1)
        for bad in [Data(), Data("#!AMR\n".utf8), Data(count: 5000), MadeUpStore.video()] { XCTAssertThrowsError(try SoundDecoder.decode(bad, to: format)) { XCTAssertTrue($0 is UnreadableSound) } }
    }

    /// The real speech model, with a computer voice at phone quality. Skipped where the model is not installed.
    func testRealSpeech() async throws {
        guard await OnDeviceSpeech.state() == .ready else { throw XCTSkip("No speech model on this Mac") }
        let file = root.appendingPathComponent("say.wav"), say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "--data-format=LEI16@8000", "The bikes are ready to pick up. We close at six today."]
        try say.run(); say.waitUntilExit()
        let t = try await OnDeviceSpeech.listen(Data(contentsOf: file))
        XCTAssertTrue(t.text.lowercased().contains("bikes are ready"), t.text)
        XCTAssertGreaterThan(t.confidence ?? 0, 0.5)
        XCTAssertNotNil(t.parts.first?.start)
        // A hum has no words, and must not get any.
        let hum = try await OnDeviceSpeech.listen(MadeUpStore.sound(seconds: 4))
        XCTAssertEqual(hum.text, "")
    }
}
