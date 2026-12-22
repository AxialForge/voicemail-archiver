import AudioToolbox
import AVFoundation
import Foundation
import Speech

/// Apple's speech model, on this Mac. Nothing is sent anywhere, and nothing is downloaded.
public enum OnDeviceSpeech {
    public enum State: Equatable, Sendable { case ready, needsNewerMacOS, noModel }

    public static func state() async -> State {
        guard #available(macOS 26, *) else { return .needsNewerMacOS }
        return await locale() == nil ? .noModel : .ready
    }

    /// The Mac's language, if its model is installed.
    @available(macOS 26, *)
    private static func locale() async -> Locale? {
        guard SpeechTranscriber.isAvailable, let wanted = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == wanted.identifier(.bcp47) } ? wanted : nil
    }

    struct Unavailable: Error {}
    struct TookTooLong: Error {}

    public static func listen(_ sound: Data) async throws -> OwnTranscript {
        guard #available(macOS 26, *), let locale = await locale() else { throw Unavailable() }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        // Reserving is only a note to macOS that the model is in use. It loads nothing.
        if await AssetInventory.status(forModules: [transcriber]) != .installed {
            guard try await AssetInventory.reserve(locale: locale), await AssetInventory.status(forModules: [transcriber]) == .installed else { throw Unavailable() }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Unavailable() }
        let buffers = try SoundDecoder.decode(sound, to: format)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let seconds = Double(buffers.reduce(0) { $0 + Int($1.frameLength) }) / format.sampleRate

        // It normally takes a fraction of the recording's length. A model that hangs must not hang the app.
        let watch = Task {
            try await Task.sleep(for: .seconds(60 + seconds))
            await analyzer.cancelAndFinishNow()
        }
        defer { watch.cancel() }
        async let heard: ([Transcript.Part], [Double]) = {
            var parts: [Transcript.Part] = [], sure: [Double] = []
            for try await r in transcriber.results {
                parts.append(.init(text: String(r.text.characters), start: r.range.start.seconds.isFinite ? r.range.start.seconds : nil))
                sure += r.text.runs.compactMap(\.transcriptionConfidence)
            }
            return (parts, sure)
        }()
        let (stream, feed) = AsyncStream<AnalyzerInput>.makeStream()
        for b in buffers { feed.yield(AnalyzerInput(buffer: b)) }
        feed.finish()
        if let end = try await analyzer.analyzeSequence(stream) { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
        let (parts, sure) = try await heard
        // Time ran out: half a transcript must not pass for a whole one.
        if watch.isCancelled == false, await finishedLate(watch) { throw TookTooLong() }
        return OwnTranscript(parts: parts, confidence: sure.isEmpty ? nil : sure.reduce(0, +) / Double(sure.count))
    }

    /// Whether the watchdog went off.
    private static func finishedLate(_ watch: Task<Void, Error>) async -> Bool {
        watch.cancel()
        do { try await watch.value; return true } catch { return false }
    }
}

/// Turns a recording into plain sound, in memory. Nothing decrypted is written to disk.
enum SoundDecoder {
    private final class Box { let data: Data; init(_ d: Data) { data = d } }

    static func decode(_ data: Data, to format: AVAudioFormat) throws -> [AVAudioPCMBuffer] {
        let box = Unmanaged.passRetained(Box(data))
        defer { box.release() }
        var file: AudioFileID?
        guard AudioFileOpenWithCallbacks(box.toOpaque(), { context, position, count, buffer, read in
            let data = Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().data
            let start = min(max(0, Int(position)), data.count), n = min(Int(count), data.count - start)
            if n > 0 { data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: (data.startIndex + start)..<(data.startIndex + start + n)) }
            read.pointee = UInt32(n)
            return noErr
        }, nil, { Int64(Unmanaged<Box>.fromOpaque($0).takeUnretainedValue().data.count) }, nil, 0, &file) == noErr, let file else { throw UnreadableSound() }
        defer { AudioFileClose(file) }
        var sound: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(file, false, &sound) == noErr, let sound else { throw UnreadableSound() }
        defer { ExtAudioFileDispose(sound) }
        var client = format.streamDescription.pointee
        guard ExtAudioFileSetProperty(sound, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: client)), &client) == noErr else { throw UnreadableSound() }
        var out: [AVAudioPCMBuffer] = []
        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else { throw UnreadableSound() }
            buffer.frameLength = buffer.frameCapacity
            var frames = buffer.frameCapacity
            guard ExtAudioFileRead(sound, &frames, buffer.mutableAudioBufferList) == noErr else { if out.isEmpty { throw UnreadableSound() }; break }
            if frames == 0 { break }
            buffer.frameLength = frames
            out.append(buffer)
        }
        if out.isEmpty { throw UnreadableSound() }
        return out
    }
}
