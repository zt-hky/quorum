import AVFoundation
import QuorumCore
import SwiftUI

/// Everything the app knows and does.
@MainActor @Observable
final class PhoneModel {
    /// What is being done with a meeting.
    struct Job: Equatable { var stage: String, fraction: Double? }

    @MainActor struct Recording {
        var id: String, recorder: Recorder, meter = Meter()
    }

    /// What changes ten times a second, apart from everything else so that only the views that show it are drawn again.
    @MainActor @Observable
    final class Meter {
        /// Loudness of the last seconds, newest last.
        fileprivate(set) var levels = [Float](repeating: 0, count: 90)
        fileprivate(set) var elapsed = 0.0
        fileprivate(set) var warning: String?

        fileprivate func read(_ recorder: Recorder) {
            elapsed = recorder.elapsed
            levels.removeFirst()
            levels.append(recorder.takeLevel())
            let now = recorder.warning
            if warning != now { warning = now }
        }
    }

    let library: Library
    let models: ModelStore
    let keys = KeyRing()
    let live = LiveTranscript()
    let player = Player()
    private(set) var meetings: [Meeting] = []
    private(set) var jobs: [String: Job] = [:]
    private(set) var recording: Recording?
    /// The page of the running recording is open.
    var showsRecording = false
    var alert: String?
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.quorum.set(try? JSONEncoder().encode(settings), forKey: "settings")
            if settings.appLanguage != oldValue.appLanguage { L10n.use(settings.appLanguage) }
            if recording != nil, settings.liveTranscript != oldValue.liveTranscript { followLive() }
        }
    }

    @ObservationIgnored let background = BackgroundWork()
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private let late = LateSave()

    init(root: URL = Library.standardRoot) {
        // Without its own folder the app can do nothing at all.
        library = try! Library(root: root)
        models = ModelStore(folder: library.models)
        let saved = UserDefaults.quorum.data(forKey: "settings")
        settings = AppSettings.load(saved)
        if saved == nil {
            settings.providers = []
            settings.writers = []
            settings.liveTranscript = true
        }
        L10n.use(settings.appLanguage)
        meetings = library.stored()
        models.becameReady = { [weak self] in self?.followLive() }
        background.register()
    }

    /// After the first picture is on the screen.
    func started() {
        models.renew(ModelJob.all)
        for meeting in meetings where meeting.state == .recording {
            Task {
                do {
                    let library = library
                    let whole = try await offMain { try library.recover(meeting) }
                    update(whole.id) { $0 = whole }
                } catch { alert = error.localizedDescription }
            }
        }
    }

    /// The app came to the front.
    func woke() { recording?.recorder.wake() }

    // MARK: Meetings

    func meeting(_ id: String) -> Meeting? { meetings.first { $0.id == id } }

    func update(_ id: String, _ change: (inout Meeting) -> Void) {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        var new = meetings[i]
        change(&new)
        guard new != meetings[i] else { return }
        meetings[i] = new
        late.drop(id)
        save(id)
    }

    /// For what changes with every key.
    func type(_ id: String, _ change: (inout Meeting) -> Void) {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        change(&meetings[i])
        late.later(id) { [weak self] in self?.save(id) }
    }

    private func save(_ id: String) {
        guard let meeting = meeting(id) else { return }
        do { try library.save(meeting) } catch { alert = tr("The meeting could not be saved: \(error.localizedDescription)") }
    }

    func flush() { late.flush() }

    func delete(_ id: String) {
        tasks[id]?.cancel()
        late.drop(id)
        if player.meeting == id { player.close() }
        do {
            try library.delete(id)
            meetings.removeAll { $0.id == id }
        } catch { alert = error.localizedDescription }
    }

    // MARK: Recording

    func record() {
        guard recording == nil else { return showsRecording = true }
        Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                return alert = tr("Quorum may not use the microphone. Allow it in Settings → Apps → Quorum.")
            }
            player.pause()
            var id: String?
            do {
                // Models for the work afterwards step aside.
                await ModelQueue.shared.pause(true)
                let meeting = try library.create(title: tr("Meeting"), app: nil)
                id = meeting.id
                let library = library
                let recorder = try await offMain { try Recorder(library: library, id: meeting.id) }
                meetings.insert(meeting, at: 0)
                let new = Recording(id: meeting.id, recorder: recorder)
                recording = new
                showsRecording = true
                live.clear()
                followLive()
                let ticker = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { new.meter.read(new.recorder) } }
                RunLoop.main.add(ticker, forMode: .common)
                self.ticker = ticker
            } catch {
                if let id { try? library.delete(id) }
                await ModelQueue.shared.pause(false)
                alert = tr("The recording did not start: \(error.localizedDescription)")
            }
        }
    }

    /// Starts or ends the live transcript of a running recording, as the settings and the models have it.
    private func followLive() {
        guard let recording else { return }
        guard settings.liveTranscript else { return live.stop(recording.recorder) }
        guard live.state == .off || live.state == .paused(Self.noModel), let model = models.serving(.live) else {
            if live.state == .off { live.wait(Self.noModel) }
            return
        }
        live.start(.init(model: models.path(model), languages: settings.languages, fixer: fixer, people: []), recording.recorder,
                   speaking: { _, _ in nil }, named: { _, _ in })
    }

    private static var noModel: String { tr("The words appear once the speech model is here. The recording is complete without them.") }

    private var fixer: KeywordFixer { KeywordFixer(settings.keywords, refused: [], isWord: Terms.dictionary(settings.languages)) }

    func stop() {
        guard let recording else { return }
        ticker?.invalidate()
        live.stop(recording.recorder)
        let (duration, gaps) = recording.recorder.stop(library: library, id: recording.id)
        self.recording = nil
        showsRecording = false
        update(recording.id) { m in
            (m.duration, m.gaps, m.state) = (duration, gaps, .recorded)
        }
        let used = live.last
        Task {
            // The live transcript gives its memory back first.
            await used?.ended()
            await ModelQueue.shared.pause(false)
        }
        if models.serving(.live) != nil || models.status[ModelJob.live.neural] == .ready { process(recording.id) }
    }

    #if DEBUG
        /// The page of a recording for the pictures, without a microphone.
        func pretend(_ id: String) {
            guard let recorder = try? Recorder(pretending: library, id: id) else { return }
            let recording = Recording(id: id, recorder: recorder)
            recording.meter.elapsed = 754
            recording.meter.levels = (0..<90).map { i -> Float in
                let fast = sin(Float(i) * 0.7), slow = sin(Float(i) * 0.13)
                return 0.04 + 0.5 * abs(fast * slow)
            }
            self.recording = recording
            live.state = .on
            live.lines = [
                .init(id: 1, speaker: Speaker.me, t0: 731, text: "Vách hồ bóng dùng tấm poly để từ ngoài nhìn xuyên được vào trong, không dùng mica nữa.", settled: 200),
                .init(id: 2, speaker: Speaker.me, t0: 744, text: "Sân khấu thì mình chỉ đóng bục, đồ trang trí dùng đồ rời, ví dụ như cái cây", settled: 46),
            ]
            showsRecording = true
        }
    #endif

    /// A line of the notes, with the moment it was written.
    func note(_ text: String, starred: Bool = false) {
        guard let recording else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard starred || !text.isEmpty else { return }
        let line = starred ? Moments.line(at: recording.recorder.elapsed, text) : "[\(clock(recording.recorder.elapsed))] \(text)"
        update(recording.id) { $0.notes = Moments.adding(line, to: $0.notes) }
    }

    // MARK: Words and minutes

    /// The AI that writes, when it is set up.
    var writer: LLMProvider? {
        settings.writer.flatMap { $0.model.isEmpty || $0.endpoint == nil || $0.needsKey && !keys.has($0.id) ? nil : $0 }
    }

    /// Turns the sound into words when there are none yet or `again` asks for it, then writes the minutes: by itself only when the user
    /// said so, because the words leave the phone for that.
    func process(_ id: String, again: Bool = false, write: Bool? = nil) {
        guard tasks[id] == nil, let meeting = meeting(id) else { return }
        let writes = (write ?? (settings.autoProcess != .never)) && writer != nil
        background.begin(meeting.title, tr("Writing down the meeting"))
        update(id) { $0.problems = [] }
        tasks[id] = Task {
            do {
                if again || library.chosenTranscript(meeting) == nil { try await transcribe(id) }
                if writes, let writer { try await self.write(id, writer) }
                update(id) { $0.state = .processed }
            } catch {
                if !Task.isCancelled { update(id) { $0.problems.append(error.localizedDescription) } }
            }
            tasks[id] = nil
            jobs[id] = nil
            if tasks.isEmpty { background.end() }
        }
    }

    func cancel(_ id: String) { tasks[id]?.cancel() }

    private func report(_ id: String, _ stage: String, _ fraction: Double? = nil, all: Double) {
        guard tasks[id] != nil else { return }
        jobs[id] = Job(stage: stage, fraction: fraction)
        background.report(all)
    }

    private func transcribe(_ id: String) async throws {
        let library = library, settings = settings, fixer = fixer
        report(id, tr("Looking for speech"), all: 0)
        guard let engine = await models.settled(.live) else { throw ServiceError(tr("The speech model is not here yet. Download it in Settings.")) }
        let (audio, map) = try await ModelQueue.shared.run {
            try await LocalSpeech.stoppable { token in
                let samples = try Wav.read(library.audio(id, "mic")), map = try LocalSpeech.speech(in: samples, token: token)
                return (map.render(samples), map)
            }
        }
        guard map.count > 0 else { throw ServiceError(tr("No speech was found in this recording.")) }

        report(id, tr("Telling speakers apart"), all: 0.1)
        var spans: [SpeakerSpan] = []
        if let diarizer = await models.settled(.speakers) {
            let file = models.path(diarizer)
            spans = try await ModelQueue.shared.run { map.original(try await LocalSpeech.stoppable { try LocalSpeech.diarize(audio, model: file, token: $0) }) }
        }
        if Set(spans.map(\.speaker)).count < 2 { spans = [] }
        // The speakers keep the numbers they had, and with them their names.
        if let before = meeting(id).flatMap(library.chosenTranscript) {
            let numbers = Voices.numbers(spans, like: before.turns, merged: meeting(id)?.merged ?? [])
            for i in spans.indices { spans[i].speaker = numbers[spans[i].speaker] ?? spans[i].speaker }
        }

        let stage = tr("Writing down the words"), file = models.path(engine), speakers = spans
        report(id, stage, 0, all: 0.2)
        let start = ContinuousClock.now
        let turns = try await ModelQueue.shared.run {
            try await LocalSpeech.stoppable { token in
                let words = try LocalSpeech.transcribe(audio, map, model: file, languages: settings.languages, token: token) { done in
                    Task { @MainActor in self.report(id, stage, done, all: 0.2 + done * 0.5) }
                }
                return Turns.build(mic: fixer.fix(words), system: [], micSpeakers: speakers)
            }
        }
        guard !turns.isEmpty else { throw ServiceError(tr("No words were recognised.")) }
        let kept = try library.add(Transcript(engineID: engine.id, engineName: engine.name, seconds: (ContinuousClock.now - start) / .seconds(1), turns: turns), in: id)
        update(id) { $0.use(transcript: engine.id, kept: kept, keepingEdits: false) }
    }

    private func write(_ id: String, _ provider: LLMProvider) async throws {
        guard let meeting = meeting(id), let transcript = library.chosenTranscript(meeting) else { return }
        report(id, tr("\(provider.writerName) is writing the minutes"), all: 0.7)
        let key = provider.kind == .ollama ? "" : try Keychain.key(provider.id, at: provider.keyPlace, settings)
        let brief = MinutesWriter.Brief(language: settings.minutesLanguage, instructions: settings.minutesInstructions, keywords: settings.keywords,
                                        kind: meeting.kind ?? settings.minutesKind, prompt: settings.minutesPrompt)
        let run = try await LLMClient(http: HTTP(meeting: id)).writeMinutes(provider, key: key, transcript: transcript, meeting: meeting, brief: brief)
        let kept = try library.add(run, in: id)
        update(id) { m in
            m.use(minutes: run.id, kept: kept, keepingEdits: false)
            if !m.titleEdited, !run.minutes.title.isEmpty { m.title = run.minutes.title }
        }
    }
}
