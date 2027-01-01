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

    func open(_ id: String, _ file: URL) {
        guard meeting != id else { return }
        close()
        player = try? AVAudioPlayer(contentsOf: file)
        player?.enableRate = true
        player?.prepareToPlay()
        meeting = id
    }

    func toggle() { isPlaying ? pause() : play() }

    func play(from start: Double? = nil) {
        guard let player else { return }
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
