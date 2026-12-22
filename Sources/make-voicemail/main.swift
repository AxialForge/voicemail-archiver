import AVFoundation
import Foundation
import MadeUpVoicemail

guard CommandLine.arguments.count == 2 else { print("usage: make-voicemail <new folder>"); exit(2) }
let home = URL(fileURLWithPath: CommandLine.arguments[1])
guard !FileManager.default.fileExists(atPath: home.path) else { print("That folder already exists."); exit(1) }

/// Four seconds of slowly changing color.
func movie() async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for i in 0..<40 {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { continue }
        CVPixelBufferLockBaseAddress(buffer, [])
        let p = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), n = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<240 { for x in 0..<320 { let o = y * n + x * 4; p[o] = UInt8(200 - i * 2); p[o + 1] = UInt8(y / 2 + i * 2); p[o + 2] = UInt8(x / 2); p[o + 3] = 255 } }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 10))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return try Data(contentsOf: url)
}

/// A computer voice at phone quality.
func voice(_ text: String) throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav"), say = Process()
    defer { try? FileManager.default.removeItem(at: url) }
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", url.path, "--data-format=LEI16@8000", text]
    try say.run()
    say.waitUntilExit()
    return try Data(contentsOf: url)
}

try MadeUpStore.demo(at: home, movie: try await movie(),
                     spoken: try voice("Hi, this is Karen from the library. The book you asked for is here. We can hold it until Saturday. Thank you."))
print("Made-up voicemails: \(home.path)")
