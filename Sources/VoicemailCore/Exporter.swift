import AVFoundation
import Foundation

/// Writes readable copies: a web page, the sound in a format that plays anywhere, and Apple's original files. Not encrypted.
public final class Exporter {
    public struct Result: Equatable, Sendable { public let folder: URL, voicemails: Int, recordings: Int, problems: Int }

    private let archive: Archive, name: (String) -> String
    public var isCancelled: () -> Bool = { false }
    public var progress: (Int, Int) -> Void = { _, _ in }
    var timeZone = TimeZone.current

    /// `name` turns a phone number into what to show.
    public init(archive: Archive, name: @escaping (String) -> String) { (self.archive, self.name) = (archive, name) }

    public func caller(_ v: Voicemail) -> String { v.caller.map(name) ?? "Unknown caller" }

    /// "2026-12-20 1432 Maya Chen"
    public func fileName(_ v: Voicemail) -> String {
        let f = DateFormatter()
        (f.locale, f.timeZone, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), timeZone, "yyyy-MM-dd HHmm")
        return Archive.safeName(f.string(from: Date(timeIntervalSince1970: Double(v.receivedAt) / 1000)) + " " + caller(v))
    }

    /// Makes a new folder in `parent`. It has "(unfinished)" in its name until everything is there.
    public func export(_ items: [Voicemail], title: String, into parent: URL) throws -> Result {
        let manager = FileManager.default, base = Archive.safeName(title)
        guard let folder = (1...999).lazy.map({ parent.appendingPathComponent($0 == 1 ? base : "\(base) \($0)") }).first(where: {
            !manager.fileExists(atPath: $0.path) && !manager.fileExists(atPath: $0.path + " (unfinished)") }) else { throw ArchiveError.cannotWrite(parent.path) }
        let work = URL(fileURLWithPath: folder.path + " (unfinished)")
        do { try manager.createDirectory(at: work.appendingPathComponent("originals"), withIntermediateDirectories: true) } catch { throw ArchiveError.cannotWrite(parent.path) }
        do {
            var used = Set<String>(), rows: [String] = [], list: [[String: Any]] = [], saved = 0, problems = 0
            for (n, v) in items.enumerated() {
                if isCancelled() { throw Cancelled() }
                progress(n, items.count)
                var stem = fileName(v), i = 1
                while !used.insert(stem.lowercased()).inserted { i += 1; stem = fileName(v) + " \(i)" }
                var played: String?, original: String?
                if v.recording != nil {
                    do { (played, original) = try write(v, stem: stem, to: work); saved += 1 } catch let e as ArchiveError {
                        // One damaged recording must not cost the rest. A full disk must stop it.
                        if case .cannotWrite = e { throw e }
                        problems += 1
                    }
                }
                rows.append(row(v, played))
                list.append(facts(v, played, original))
            }
            try put(Data(page(title, rows).utf8), work.appendingPathComponent("Voicemails.html"))
            try put(try JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), work.appendingPathComponent("voicemails.json"))
            if isCancelled() { throw Cancelled() }
            do { try manager.moveItem(at: work, to: folder) } catch { throw ArchiveError.cannotWrite(folder.path) }
            progress(items.count, items.count)
            return Result(folder: folder, voicemails: items.count, recordings: saved, problems: problems)
        } catch {
            try? manager.removeItem(at: work) // made above, by us
            throw error
        }
    }

    private func write(_ v: Voicemail, stem: String, to work: URL) throws -> (String, String) {
        guard let r = v.recording else { throw ArchiveError.damagedMedia(stem) }
        let original = "originals/\(stem).\(r.type)", source = work.appendingPathComponent(original)
        try archive.media.export(r.sha256, to: source)
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: source.path)
        guard !v.isVideo, r.type != "m4a", r.type != "mp3" else { return (original, original) }
        let easy = stem + ".m4a"
        do { try Self.convert(source, to: work.appendingPathComponent(easy)); return (easy, original) } catch { return (original, original) }
    }

    /// One recording, as a file to send or keep. The extension of `target` decides the format.
    public func save(_ v: Voicemail, to target: URL) throws {
        guard let r = v.recording else { throw ArchiveError.damagedMedia("\(v.id)") }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("VoicemailArchiver-save-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        var file = work.appendingPathComponent("a." + r.type)
        try archive.media.export(r.sha256, to: file)
        if target.pathExtension.lowercased() == "m4a", r.type != "m4a" {
            let new = work.appendingPathComponent("b.m4a")
            try Self.convert(file, to: new)
            file = new
        }
        // The save panel has already asked about replacing.
        do { try Data(contentsOf: file).write(to: target, options: .atomic) } catch { throw ArchiveError.cannotWrite(target.path) }
    }

    /// AMR plays on few devices. AAC plays on all.
    static func convert(_ source: URL, to target: URL) throws {
        let input = try AVAudioFile(forReading: source), format = input.processingFormat
        let output = try AVAudioFile(forWriting: target, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                                                   AVNumberOfChannelsKey: format.channelCount, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue],
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw ArchiveError.cannotRead(source.path) }
        // `length` is only an estimate for AMR, so read until nothing comes.
        while true {
            do { try input.read(into: buffer) } catch { if input.framePosition > 0 { break }; throw error }
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }

    private func put(_ d: Data, _ url: URL) throws { do { try d.write(to: url) } catch { throw ArchiveError.cannotWrite(url.path) } }

    // MARK: The page

    private func date(_ ms: Int64) -> String {
        var style = Date.FormatStyle(date: .long, time: .shortened)
        style.timeZone = timeZone
        return Date(timeIntervalSince1970: Double(ms) / 1000).formatted(style)
    }

    private func facts(_ v: Voicemail, _ played: String?, _ original: String?) -> [String: Any] {
        var d: [String: Any] = ["received": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(v.receivedAt) / 1000)), "caller": caller(v), "seconds": v.duration,
                                "video": v.isVideo, "mailbox": Self.name(v.mailbox)]
        d["number"] = v.caller; d["transcript"] = v.words; if v.words != nil { d["transcriptBy"] = v.isWrittenHere ? "Mac" : "Apple" }; d["file"] = played; d["original"] = original
        return d
    }

    static func name(_ m: Mailbox?) -> String {
        switch m {
        case .inbox: "Inbox"
        case .spam: "Spam"
        case .deleted: "Deleted"
        case nil: "Other"
        }
    }

    private func row(_ v: Voicemail, _ file: String?) -> String {
        let who = caller(v), number = v.caller.map { $0 == who ? "" : " · " + Self.escape($0) } ?? ""
        var out = "<article><h2>\(Self.escape(who))</h2><p class=\"f\">\(Self.escape(date(v.receivedAt)))\(number) · \(Int(v.duration.rounded())) seconds"
        if v.mailbox != .inbox { out += " · \(Self.name(v.mailbox))" }
        out += "</p>"
        if let file, let address = file.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "/-._"))) {
            out += v.isVideo ? "<video controls preload=\"none\" src=\"\(address)\"></video>" : "<audio controls preload=\"none\" src=\"\(address)\"></audio>"
        } else { out += "<p class=\"f\">No recording</p>" }
        return out + (v.words.map { "<p>\(Self.escape($0))</p>" + (v.isWrittenHere ? "<p class=\"f\">Written by this Mac. It may contain mistakes.</p>" : "") } ?? "<p class=\"f\">No transcript</p>") + "</article>"
    }

    private func page(_ title: String, _ rows: [String]) -> String {
        """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src 'self' file:; style-src 'unsafe-inline'"><title>\(Self.escape(title))</title>
        <style>:root{color-scheme:light dark}body{font:16px/1.5 -apple-system,sans-serif;max-width:720px;margin:40px auto;padding:0 20px}article{border-top:1px solid #8884;padding:18px 0}h2{font-size:1.1em;margin:0}.f{opacity:.65;margin:.2em 0}audio,video{width:100%;margin:8px 0}</style>
        </head><body><h1>\(Self.escape(title))</h1><p class="f">\(rows.count) voicemails</p>\(rows.joined(separator: "\n"))</body></html>
        """
    }

    /// Words from strangers must never become code.
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
    }
}

extension Archive {
    /// A file name that cannot lead out of its folder, hide itself or fake its extension.
    public static func safeName(_ name: String) -> String {
        let cleaned = String(String.UnicodeScalarView(name.unicodeScalars.map { s in
            "/\\:".unicodeScalars.contains(s) || s.value < 32 || s.value == 127 || (0x2028...0x202E).contains(s.value) || (0x2066...0x2069).contains(s.value) ? "_" : s
        }))
        let short = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? "Voicemail" : short.hasPrefix(".") ? "_" + short.dropFirst() : short
    }
}
