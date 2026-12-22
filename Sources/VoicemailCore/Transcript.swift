import Foundation

/// The words of a voicemail, from the formats Apple uses. The original bytes are always archived too,
/// so a format this does not know can be read by a later version.
public struct Transcript: Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable { public let text: String, start: Double? }
    public var text: String
    public var parts: [Part] = []

    /// Nil if there are no words, or the format is unknown.
    public init?(_ data: Data?) {
        guard let data, !data.isEmpty else { return nil }
        if data.starts(with: Data("bplist00".utf8)) {
            guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil), let found = Self.search(plist) else { return nil }
            self = found
        } else if data.first == UInt8(ascii: "{") || data.first == UInt8(ascii: "[") {
            guard let json = try? JSONSerialization.jsonObject(with: data), let found = Self.search(json) else { return nil }
            self = found
        } else {
            guard let found = Self.message(data) else { return nil }
            self = found
        }
    }

    private init?(text: String, parts: [Part]) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        (self.text, self.parts) = (clean, parts)
    }

    // MARK: Apple's Protocol Buffer
    // Transcript: 1 = utterances, 2 = formatted text. Utterance: 2 = text, 3 = captions, 4 = number, 5 = start, 6 = length.
    // Found by giving Apple's own decoder made-up messages, on macOS 27.0.1.

    private static func message(_ data: Data) -> Transcript? {
        guard let fields = Wire.fields(data), !fields.isEmpty else { return nil }
        var parts: [Part] = [], formatted: String?
        for field in fields {
            switch (field.number, field.value) {
            case (1, .bytes(let d)):
                guard let inner = Wire.fields(d) else { return nil }
                var text = "", start: Double?
                for f in inner {
                    if f.number == 2, case .bytes(let t) = f.value { guard let s = String(data: t, encoding: .utf8) else { return nil }; text = s }
                    if f.number == 5, case .fixed64(let v) = f.value { start = Double(bitPattern: v) }
                }
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { parts.append(Part(text: clean, start: start.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil })) }
            case (2, .bytes(let d)):
                guard let s = String(data: d, encoding: .utf8) else { return nil }
                formatted = s
            default: break
            }
        }
        let joined = parts.map(\.text).joined(separator: " ")
        return Transcript(text: formatted.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? joined, parts: parts)
    }

    // MARK: Property lists and JSON

    /// `protobufData` is how Apple's type saves itself. `transcriptionString` is the iPhone's older ".transcript" file.
    private static func search(_ root: Any) -> Transcript? {
        var best: Transcript?
        func look(_ value: Any, _ depth: Int) {
            guard best == nil, depth < 12 else { return }
            if let d = value as? [String: Any] {
                if let data = d["protobufData"] as? Data ?? (d["protobufData"] as? String).flatMap({ Data(base64Encoded: $0) }), let t = message(data) { best = t; return }
                // In a keyed archive a value is only a reference into "$objects".
                for key in ["transcriptionString", "formattedText"] {
                    if let s = d[key].flatMap({ resolve($0) as? String }), s != "$null", let t = Transcript(text: s, parts: []) { best = t; return }
                }
                for v in d.values { look(v, depth + 1) }
            } else if let a = value as? [Any] { for v in a { look(v, depth + 1) } }
        }
        let objects = (root as? [String: Any])?["$objects"] as? [Any]
        func resolve(_ v: Any) -> Any {
            guard let objects, let i = keyedArchiveIndex(v), objects.indices.contains(i) else { return v }
            let o = objects[i]
            return (o as? [String: Any])?["NS.string"] ?? o
        }
        look(root, 0)
        return best
    }

    /// `CFKeyedArchiverUID` has no public type. Its description ends in "{value = 5}".
    private static func keyedArchiveIndex(_ v: Any) -> Int? {
        let text = String(describing: v)
        guard text.contains("CFKeyedArchiverUID"), let r = text.range(of: "value = [0-9]+", options: .regularExpression) else { return nil }
        return Int(text[r].dropFirst(8))
    }
}

/// Just enough Protocol Buffers to read a small message. Refuses anything malformed.
enum Wire {
    enum Value: Equatable { case varint(UInt64), fixed64(UInt64), fixed32(UInt32), bytes(Data) }
    struct Field: Equatable { let number: Int, value: Value }

    static func fields(_ data: Data) -> [Field]? {
        let b = [UInt8](data)
        var i = 0, out: [Field] = []
        func varint() -> UInt64? {
            var v: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard i < b.count else { return nil }
                let byte = b[i]; i += 1
                v |= UInt64(byte & 127) << shift
                if byte < 128 { return v }
            }
            return nil
        }
        func fixed(_ n: Int) -> UInt64? {
            guard b.count - i >= n else { return nil }
            defer { i += n }
            return (0..<n).reduce(0) { $0 | UInt64(b[i + $1]) << UInt64(8 * $1) }
        }
        while i < b.count {
            guard let tag = varint(), tag >> 3 > 0, tag >> 3 < 1 << 29 else { return nil }
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0: guard let v = varint() else { return nil }; out.append(Field(number: number, value: .varint(v)))
            case 1: guard let v = fixed(8) else { return nil }; out.append(Field(number: number, value: .fixed64(v)))
            case 5: guard let v = fixed(4) else { return nil }; out.append(Field(number: number, value: .fixed32(UInt32(v))))
            case 2:
                guard let n = varint(), n <= UInt64(b.count - i) else { return nil }
                out.append(Field(number: number, value: .bytes(Data(b[i..<(i + Int(n))]))))
                i += Int(n)
            default: return nil
            }
        }
        return out
    }
}
