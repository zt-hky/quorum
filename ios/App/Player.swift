import AVFoundation
import QuorumCore

/// Plays the recording of one meeting.
@MainActor @Observable
final class Player {
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var meeting: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var timer: Timer?
    var rate: Float = 1 { didSet { player?.rate = rate } }
    /// Playing takes the sound system away from a recording.
    @ObservationIgnored var mayPlay: () -> Bool = { true }

    init() {
        // Headphones that are pulled out must not leave a meeting on the loudspeaker.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let isGone = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated { if isGone, let self, self.isPlaying { self.pause() } }
        }
    }

    func open(_ id: String, _ file: URL) {
        guard meeting != id else { return }
        close()
        // Not prepared to play: that takes the sound system already, also from a recording.
        player = try? AVAudioPlayer(contentsOf: file)
        player?.enableRate = true
        meeting = id
    }

    func toggle() { isPlaying ? pause() : play() }

    func play(from start: Double? = nil) {
        guard let player, mayPlay() else { return }
        if let start { player.currentTime = min(max(start, 0), player.duration) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.rate = rate
        isPlaying = player.play()
        time = player.currentTime
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    func seek(_ to: Double) {
        guard let player else { return }
        player.currentTime = min(max(to, 0), player.duration)
        time = player.currentTime
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
    }

    func close() {
        pause()
        player = nil
        meeting = nil
        time = 0
    }

    private func tick() {
        guard let player else { return }
        time = player.currentTime
        // It ended, or a call took the sound.
        if !player.isPlaying { pause() }
    }
}
