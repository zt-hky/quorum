import AVFoundation
import Foundation
import QuorumCore

/// A real recording of a few seconds before the first meeting. It brings up both questions of macOS while nobody is waiting, and shows
/// that both sides arrive in the file.
@MainActor @Observable
final class SoundCheck {
    enum State: Equatable { case idle, asking, running, done, refused, failed(String) }

    private(set) var state = State.idle
    private(set) var live = LiveLevels()
    private(set) var mine = Hearing()
    private(set) var others = Hearing()
    private(set) var isPlaying = false
    /// The test sound was played and did not arrive.
    private(set) var isDeaf = false
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var library: Library?
    @ObservationIgnored private var meeting: Meeting?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var sound: Process?
    let player = Player()

    /// Time enough to have said something.
    var isMute: Bool { state == .running && !mine.isHeard && live.elapsed > 8 }
    var isPassed: Bool { mine.isHeard && others.isHeard }

    func start() {
        guard recorder == nil, state != .asking else { return }
        state = .asking
        Task {
            guard await Permissions.askMicrophone() == .authorized else { return state = .refused }
            mine = Hearing()
            others = Hearing()
            isDeaf = false
            begin()
        }
    }

    private func begin() {
        close()
        live.reset()
        do {
            let library = try Library(root: FileManager.default.temporaryDirectory.appending(path: "quorum-sound-check-\(UUID().uuidString)"))
            self.library = library
            let meeting = try library.create(title: tr("Sound check"), app: nil)
            self.meeting = meeting
            let new = try Recorder(library: library, id: meeting.id)
            recorder = new
            state = .running
            Task {
                do { try await new.openDevices() } catch {
                    guard recorder === new else { return }
                    close()
                    state = .failed(error.localizedDescription)
                }
            }
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        } catch {
            close()
            state = .failed(error.localizedDescription)
        }
    }

    private func tick() {
        guard let recorder else { return }
        let levels = recorder.takeLevels()
        live.push(levels, elapsed: recorder.elapsed)
        mine.add(levels.mic)
        others.add(levels.system)
        // Nobody wants a check that listens on behind another window.
        if recorder.elapsed > 60 || recorder.error != nil { finish() }
    }

    /// Played by a program of its own, because a recording leaves out what Quorum itself plays.
    func playSound() {
        guard !isPlaying else { return }
        // A recording that began before macOS had its answer stays silent; a new one hears.
        if recorder == nil || isDeaf { begin() }
        guard recorder != nil else { return }
        isDeaf = false
        isPlaying = true
        Task {
            for name in ["Hero", "Glass", "Hero"] where recorder != nil && !others.isHeard {
                let sound = Process()
                sound.executableURL = URL(filePath: "/usr/bin/afplay")
                sound.arguments = ["/System/Library/Sounds/\(name).aiff"]
                self.sound = sound
                guard (try? sound.run()) != nil else { break }
                while sound.isRunning { try? await Task.sleep(for: .milliseconds(100)) }
            }
            try? await Task.sleep(for: .milliseconds(400))
            isPlaying = false
            isDeaf = recorder != nil && !others.isHeard
        }
    }

    /// Closes the file, which can then be played.
    func finish() {
        ticker?.invalidate()
        guard let recorder, let library, var meeting else { return }
        self.recorder = nil
        sound?.terminate()
        meeting.duration = recorder.stop(library: library, id: meeting.id)
        self.meeting = meeting
        player.open(meeting, library: library)
        state = .done
    }

    /// Leaves nothing behind.
    func close() {
        ticker?.invalidate()
        player.close()
        if let recorder, let library, let meeting { _ = recorder.stop(library: library, id: meeting.id) }
        recorder = nil
        if let library { try? FileManager.default.removeItem(at: library.root) }
        library = nil
        meeting = nil
    }

    #if DEBUG
        /// For the pictures.
        init(showing state: State = .idle, mine: Bool = false, others: Bool = false, isDeaf: Bool = false) {
            self.state = state
            self.isDeaf = isDeaf
            for i in 0..<LiveLevels.length {
                let level = 0.03 + 0.3 * abs(sin(Float(i) * 1.7) * sin(Float(i) * 0.23))
                live.push(.init(mic: mine ? level : 0.0005, system: others && i > 25 ? level : 0), elapsed: 6)
                if mine { self.mine.add(level) }
                if others { self.others.add(level) }
            }
            if !mine { live.push(.init(), elapsed: 9) }
        }
    #else
        init() {}
    #endif
}
