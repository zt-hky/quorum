import AVFoundation
import QuorumCore

/// Plays the recording of one meeting: one track, or both sides of a call from the Mac.
@MainActor @Observable
final class Player {
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var meeting: String?
    @ObservationIgnored private var players: [AVAudioPlayer] = []
    /// The one that tells the time.
    private var player: AVAudioPlayer? { players.first }
    @ObservationIgnored private var timer: Timer?
    var rate: Float = 1 { didSet { players.forEach { $0.rate = rate } } }
    /// Playing takes the sound system away from a recording.
    @ObservationIgnored var mayPlay: () -> Bool = { true }

    init() {
        // Headphones that are pulled out must not leave a meeting on the loudspeaker.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let isGone = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated { if isGone, let self, self.isPlaying { self.pause() } }
        }
    }

    func open(_ id: String, _ tracks: [URL]) {
        guard meeting != id else { return }
        close()
        // Not prepared to play: that takes the sound system already, also from a recording.
        players = tracks.compactMap { try? AVAudioPlayer(contentsOf: $0) }.sorted { $0.duration > $1.duration }
        players.forEach { $0.enableRate = true }
        meeting = id
    }

    func toggle() { isPlaying ? pause() : play() }

    func play(from start: Double? = nil) {
        guard let player, mayPlay() else { return }
        if let start { seek(start) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        // All at the same moment of the sound system's clock, or the two sides would drift into an echo.
        let moment = player.deviceCurrentTime + 0.05, place = player.currentTime
        isPlaying = player.play(atTime: moment)
        for other in players where other !== player && place < other.duration {
            other.currentTime = place
            other.play(atTime: moment)
        }
        players.forEach { $0.rate = rate }
        time = player.currentTime
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    func seek(_ to: Double) {
        guard let player else { return }
        player.currentTime = min(max(to, 0), player.duration)
        for other in players where other !== player { other.currentTime = min(player.currentTime, other.duration) }
        time = player.currentTime
    }

    func pause() {
        players.forEach { $0.pause() }
        isPlaying = false
        timer?.invalidate()
    }

    func close() {
        pause()
        players = []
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
