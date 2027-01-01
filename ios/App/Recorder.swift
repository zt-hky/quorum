import AVFoundation
import QuorumCore

/// Records the microphone to a file that survives a crash. A phone call or Siri takes the microphone away; it is opened again as soon as
/// iOS allows, and what is missing in between is silence in the file and a gap in the meeting.
final class Recorder: @unchecked Sendable {
    /// Opens and closes the microphone, which may take seconds. One for all recordings, so that the next one opens it only after the last
    /// has let go of it.
    private static let control = DispatchQueue(label: "quorum.recorder.microphone", qos: .userInitiated)
    /// Writes; never waits for the microphone, because the main thread waits for this one.
    private let queue = DispatchQueue(label: "quorum.recorder", qos: .userInitiated)
    private let start = Recorder.now
    private let folder: URL
    private let writer: TrackWriter
    // On `control`:
    private var engine: AVAudioEngine?
    private var timer: DispatchSourceTimer?
    private var measured = -Double.infinity
    // On `queue`:
    private var watch: SourceWatch
    private var level: Float = 0
    private var missing: [Gap] = []
    /// Since when nothing can be written.
    private var cut: Gap?
    private var minutesLeft: Int?
    private var slept = Recorder.sleep
    private var listener: ((_ track: String, _ samples: [Int16], _ time: Double) -> Void)?
    private var isStopped = false

    private var observers: [NSObjectProtocol] = []

    /// Creates the file and opens the microphone; not on the main thread.
    init(library: Library, id: String) throws {
        folder = library.folder(id)
        writer = try TrackWriter(url: library.audio(id, "mic"), start: start)
        watch = SourceWatch(now: start, alwaysSends: true)
        try Self.control.sync {
            do { try open() } catch {
                letGo()
                throw error
            }
            // Finds out by itself when no sound comes: iOS does not always say that the microphone is gone, or free again.
            let timer = DispatchSource.makeTimerSource(queue: Self.control)
            timer.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
            self.timer = timer
        }
        let center = NotificationCenter.default
        func on(_ name: Notification.Name, _ act: @escaping @Sendable (Recorder, Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in if let self { act(self, note) } })
        }
        // At once: in the background iOS gives the app only a moment to begin again.
        on(AVAudioSession.interruptionNotification) { recorder, note in
            let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
            if ended { Self.control.async { recorder.reopen() } }
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { recorder, _ in Self.control.async { recorder.reopen() } }
        // Another microphone has another format, which the running engine does not take.
        on(.AVAudioEngineConfigurationChange) { recorder, note in
            let changed = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
            Self.control.async {
                guard let engine = recorder.engine, ObjectIdentifier(engine) == changed else { return }
                recorder.queue.async { recorder.watch.changed(Self.now) }
            }
        }
    }

    #if DEBUG
        init(pretending library: Library, id: String) throws {
            folder = library.folder(id)
            writer = try TrackWriter(url: library.audio(id, "mic"), start: start)
            watch = SourceWatch(now: start, alwaysSends: true)
        }
    #endif

    /// Stands still only while the phone sleeps, which it does not while it records.
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    /// How long the phone has slept since it was started, which it may do while another app has the microphone.
    private static var sleep: Double {
        let awake = mach_absolute_time()
        return AVAudioTime.seconds(forHostTime: mach_continuous_time() - awake)
    }

    var elapsed: Double { Self.now - start }

    // MARK: The microphone, on `control`

    private func open() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        // An incoming call rings as a banner, and takes the microphone only when it is answered.
        try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
        do { try session.setActive(true) } catch {
            // In the background an app may not silence the others, only join them.
            try session.setCategory(.playAndRecord, mode: .default, options: .mixWithOthers)
            try session.setActive(true)
        }
        let new = AVAudioEngine(), format = new.inputNode.outputFormat(forBus: 0)
        guard let first = Downsampler(format) else { throw ServiceError(tr("The microphone is not available. Another app may be using it.")) }
        // Of the tap alone, which is called on a thread of the audio system.
        nonisolated(unsafe) var downsampler = first
        nonisolated(unsafe) var rate = format.sampleRate
        // No format is asked for: headphones that come or go since it was read have another one, and a wrong one ends the app.
        new.inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { @Sendable [weak self] buffer, when in
            if buffer.format.sampleRate != rate, let fresh = Downsampler(buffer.format) { (downsampler, rate) = (fresh, buffer.format.sampleRate) }
            let samples = downsampler.convert(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: Int(buffer.frameLength))
            let time = AVAudioTime.seconds(forHostTime: when.hostTime)
            self?.queue.async { self?.take(samples, time) }
        }
        new.prepare()
        try new.start()
        engine = new
    }

    private func close() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func letGo() {
        close()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func check() {
        if Self.now - measured > 30 {
            measured = Self.now
            let free = try? URL(filePath: folder.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            let minutes = free.map { Int($0) / (sampleRate * 2 * 60) }
            queue.async { self.minutesLeft = minutes }
        }
        if queue.sync(execute: { !isStopped && watch.isDue(Self.now, expected: true) }) { reopen() }
    }

    private func reopen() {
        close()
        let goesOn = queue.sync {
            if !isStopped { watch.restarted(Self.now) }
            return !isStopped
        }
        guard goesOn else { return }
        let isOpen = (try? open()) != nil
        queue.sync { if isOpen { _ = watch.opened(Self.now) } else { watch.failed(Self.now) } }
    }

    // MARK: The sound, on `queue`

    private func take(_ samples: [Int16], _ time: Double) {
        guard !isStopped, !samples.isEmpty else { return }
        let at = max(time - start, 0)
        level = max(level, samples.reduce(Float(0)) { max($0, abs(Float($1))) } / 32768)
        if let gap = watch.heard(time) { missing.append(self.gap(gap)) }
        slept = Self.sleep
        do {
            try writer.append(samples, at: time)
            // Somebody made room on the phone.
            if let cut, at - cut.at > 1.5 { missing.append(Gap(.microphone, at: cut.at, seconds: at - cut.at)) }
            cut = nil
        } catch {
            cut = cut ?? Gap((error as? CocoaError)?.code == .fileWriteOutOfSpace ? .disk : .write, at: at)
        }
        listener?("mic", samples, at)
    }

    private func gap(_ away: Range<Double>) -> Gap {
        Gap(.microphone, at: max(away.lowerBound - start, 0), seconds: away.upperBound - away.lowerBound + Self.sleep - slept)
    }

    // MARK: For the app

    func listen(_ listener: ((_ track: String, _ samples: [Int16], _ time: Double) -> Void)?) { queue.async { self.listener = listener } }

    /// The loudest moment since the last call, from 0 to 1, what the user should know now, and what is missing so far.
    func look() -> (level: Float, warning: String?, gaps: [Gap]) {
        queue.sync {
            defer { level = 0 }
            let warning: String? = if let cut { cut.text } else if watch.isLost(Self.now) {
                tr("Another app has the microphone. Quorum goes on when it is free.")
            } else if let minutesLeft, minutesLeft < 60 { tr("The disk is almost full: about \(minutesLeft) minutes are left.") } else { nil }
            return (level, warning, missing)
        }
    }

    /// The app is in front again, which iOS may have waited for.
    func wake() { Self.control.async { if self.queue.sync(execute: { self.watch.isLost(Self.now) }) { self.reopen() } } }

    /// Ends the recording. Returns its length and what is missing in it.
    func stop(library: Library, id: String) -> (duration: Double, gaps: [Gap]) {
        observers.forEach(NotificationCenter.default.removeObserver)
        let result = queue.sync { () -> (Double, [Gap]) in
            isStopped = true
            let now = Self.now
            if let since = watch.lostSince(now) { missing.append(gap(since..<now)) }
            if let cut { missing.append(cut) }
            writer.finish(frames: cut == nil ? max(Int(elapsed * Double(sampleRate)), writer.frames) : writer.frames)
            try? writer.peaks.write(to: library.peaks(id, "mic"))
            return (Double(writer.frames) / Double(sampleRate), missing)
        }
        Self.control.async { [self] in
            timer?.cancel()
            letGo()
        }
        return result
    }
}
