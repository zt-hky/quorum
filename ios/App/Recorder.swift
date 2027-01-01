import AVFoundation
import QuorumCore

/// Records the microphone to a file that survives a crash. A phone call or Siri takes the microphone away; it is opened again as soon as
/// iOS allows, and what is missing in between is silence in the file and a gap in the meeting.
final class Recorder: @unchecked Sendable {
    /// Writes, and opens the microphone.
    private let queue = DispatchQueue(label: "quorum.recorder", qos: .userInitiated)
    private let start = Recorder.now
    private let writer: TrackWriter
    // On `queue`:
    private var engine: AVAudioEngine?
    private var level: Float = 0
    private var lostSince: Double?
    private var missing: [Gap] = []
    private var broken: Error?
    private var listener: ((_ track: String, _ samples: [Int16], _ time: Double) -> Void)?
    private var isStopped = false
    private var retry: DispatchSourceTimer?

    private var observers: [NSObjectProtocol] = []

    /// Creates the file and opens the microphone.
    init(library: Library, id: String) throws {
        writer = try TrackWriter(url: library.audio(id, "mic"), start: start)
        try queue.sync { try open() }
        let center = NotificationCenter.default
        func watch(_ name: Notification.Name, _ act: @escaping @Sendable (Recorder, Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in if let self { act(self, note) } })
        }
        watch(AVAudioSession.interruptionNotification) { recorder, note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            recorder.queue.async { if began { recorder.lose() } else { recorder.reopen() } }
        }
        // Another microphone has another format, which the running engine does not take.
        watch(.AVAudioEngineConfigurationChange) { recorder, note in
            let changed = (note.object as? AVAudioEngine).map(ObjectIdentifier.init)
            recorder.queue.async { if let engine = recorder.engine, ObjectIdentifier(engine) == changed { recorder.reopen() } }
        }
        watch(AVAudioSession.mediaServicesWereResetNotification) { recorder, _ in recorder.queue.async { recorder.reopen() } }
    }

    #if DEBUG
        init(pretending library: Library, id: String) throws { writer = try TrackWriter(url: library.audio(id, "mic"), start: start) }
    #endif

    /// Stands still only while the phone sleeps, which it does not while it records.
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    var elapsed: Double { Self.now - start }

    // MARK: The microphone, on `queue`

    private func open() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        // An incoming call rings as a banner, and takes the microphone only when it is answered.
        try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
        try session.setActive(true)
        let new = AVAudioEngine(), format = new.inputNode.outputFormat(forBus: 0)
        guard let downsampler = Downsampler(format) else { throw ServiceError(tr("The microphone is not available. Another app may be using it.")) }
        new.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, when in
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

    private func lose() {
        guard !isStopped else { return }
        close()
        lostSince = lostSince ?? elapsed
        // iOS does not always say when the microphone is free again.
        guard retry == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.reopen() }
        timer.resume()
        retry = timer
    }

    private func reopen() {
        guard !isStopped else { return }
        close()
        guard (try? open()) != nil else { return lose() }
        retry?.cancel()
        retry = nil
        if let since = lostSince { missing.append(Gap(.microphone, at: since, seconds: elapsed - since)) }
        lostSince = nil
    }

    private func take(_ samples: [Int16], _ time: Double) {
        guard !isStopped, !samples.isEmpty else { return }
        level = max(level, samples.reduce(Float(0)) { max($0, abs(Float($1))) } / 32768)
        do { try writer.append(samples, at: time) } catch { broken = broken ?? error }
        listener?("mic", samples, max(time - start, 0))
    }

    // MARK: For the app

    func listen(_ listener: ((_ track: String, _ samples: [Int16], _ time: Double) -> Void)?) { queue.async { self.listener = listener } }

    /// Loudest moment since the last call, from 0 to 1.
    func takeLevel() -> Float {
        queue.sync {
            defer { level = 0 }
            return level
        }
    }

    /// What the user should know now.
    var warning: String? {
        queue.sync {
            if let broken { return tr("The recording could not be written. It is kept up to \(clock(Double(writer.frames) / Double(sampleRate))).") + " " + broken.localizedDescription }
            return lostSince == nil ? nil : tr("Another app has the microphone. Quorum goes on when it is free.")
        }
    }

    /// The app is in front again, which iOS may have waited for.
    func wake() { queue.async { if self.lostSince != nil { self.reopen() } } }

    /// Ends the recording. Returns its length and what is missing in it.
    func stop(library: Library, id: String) -> (duration: Double, gaps: [Gap]) {
        observers.forEach(NotificationCenter.default.removeObserver)
        let result = queue.sync { () -> (Double, [Gap]) in
            isStopped = true
            retry?.cancel()
            close()
            if let since = lostSince { missing.append(Gap(.microphone, at: since, seconds: elapsed - since)) }
            writer.finish(frames: broken == nil ? max(Int(elapsed * Double(sampleRate)), writer.frames) : writer.frames)
            try? writer.peaks.write(to: library.peaks(id, "mic"))
            return (Double(writer.frames) / Double(sampleRate), missing)
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return result
    }
}
