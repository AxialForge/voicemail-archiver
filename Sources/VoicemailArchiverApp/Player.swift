import AVFoundation
import Observation
import VoicemailCore

/// Plays one recording at a time, straight from memory. Nothing decrypted is written to disk.
@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private(set) var current: Int64?
    private(set) var isPlaying = false
    private(set) var length = 0.0
    private(set) var problem: String?
    private(set) var isLoading = false
    /// Changes when playback jumps, so that views redraw while paused.
    private(set) var jumps = 0
    var speed: Float = 1 { didSet { audio?.rate = speed; if isPlaying, let video { video.rate = speed } } }
    private(set) var video: AVPlayer?
    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var source: MemorySource?
    @ObservationIgnored private var end: NSObjectProtocol?

    var time: Double { audio?.currentTime ?? video.map { $0.currentTime().seconds }.flatMap { $0.isFinite ? $0 : nil } ?? 0 }

    func load(_ v: Voicemail, _ reader: ArchiveReader?) async {
        guard current != v.id else { return }
        stop()
        current = v.id
        guard v.recording != nil else { return }
        isLoading = true
        defer { if current == v.id { isLoading = false } }
        do {
            guard let data = try await reader?.recording(v), current == v.id else { return }
            if v.isVideo {
                let source = MemorySource(data, type: v.recording?.type == "mp4" ? .mp4 : .mov), asset = AVURLAsset(url: source.url)
                asset.resourceLoader.setDelegate(source, queue: source.queue)
                self.source = source
                let duration = (try? await asset.load(.duration).seconds) ?? v.duration
                guard current == v.id else { return }
                let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.finished() }
                }
                (video, length) = (player, duration)
            } else {
                let player = try AVAudioPlayer(data: data)
                player.delegate = self
                player.enableRate = true
                player.rate = speed
                player.prepareToPlay()
                (audio, length) = (player, player.duration)
            }
        } catch { if current == v.id { problem = "This recording cannot be played here. You can still save a copy of it." } }
    }

    func toggle() {
        if isPlaying { audio?.pause(); video?.pause(); isPlaying = false } else if let audio { isPlaying = audio.play() } else if let video { video.playImmediately(atRate: speed); isPlaying = true }
    }

    func jump(to seconds: Double, play: Bool = false) {
        let t = min(max(0, seconds), max(0, length - 0.05))
        audio?.currentTime = t
        video?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        jumps += 1
        if play, !isPlaying { toggle() }
    }

    func stop() {
        audio?.stop(); video?.pause()
        if let end { NotificationCenter.default.removeObserver(end) }
        (audio, video, source, end, current, isPlaying, length, problem, isLoading) = (nil, nil, nil, nil, nil, false, 0, nil, false)
    }

    private func finished() { isPlaying = false; audio?.currentTime = 0; video?.seek(to: .zero); jumps += 1 }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { Task { @MainActor in self.finished() } }
}

/// Hands a video to AVFoundation from memory.
private final class MemorySource: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let url = URL(string: "voicemail-memory://\(UUID().uuidString)/video")!, queue = DispatchQueue(label: "voicemail-memory")
    private let data: Data, type: AVFileType
    init(_ data: Data, type: AVFileType) { (self.data, self.type) = (data, type) }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest { (info.contentType, info.contentLength, info.isByteRangeAccessSupported) = (type.rawValue, Int64(data.count), true) }
        if let want = request.dataRequest {
            let start = min(Int(want.requestedOffset), data.count), stop = want.requestsAllDataToEndOfResource ? data.count : min(start + want.requestedLength, data.count)
            want.respond(with: data.subdata(in: start..<stop))
        }
        request.finishLoading()
        return true
    }
}
