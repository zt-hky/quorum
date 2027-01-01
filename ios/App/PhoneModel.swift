import AVFoundation
import QuorumCore
import SwiftUI

/// Everything the app knows and does.
@MainActor @Observable
final class PhoneModel {
    /// What is being done with a meeting.
    struct Job: Equatable {
        var stage: String, fraction: Double?
        /// For a recording to end; nothing is at work.
        var waits = false
    }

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

        fileprivate func show(_ level: Float, _ warning: String?, _ elapsed: Double) {
            self.elapsed = elapsed
            levels.removeFirst()
            levels.append(level)
            if self.warning != warning { self.warning = warning }
        }
    }

    let library: Library
    let models: ModelStore
    let keys = KeyRing()
    let live = LiveTranscript()
    let player = Player()
    @ObservationIgnored private let island = Island()
    @ObservationIgnored private let notices = Notices()
    private(set) var meetings: [Meeting] = []
    private(set) var jobs: [String: Job] = [:]
    private(set) var recording: Recording?
    let sync: SyncModel
    /// Counted up when a sync changed what is on disk, for the pages that read it.
    private(set) var synced = 0
    /// When a title or notes were last typed, by meeting: a sync leaves such a meeting alone for a moment.
    @ObservationIgnored private var typedAt: [String: Date] = [:]
    var deliveries = Deliveries()
    var sending: Set<String> = []
    @ObservationIgnored var retryTask: Task<Void, Never>?
    @ObservationIgnored var notionSessions: [String: OAuthSession] = [:]
    /// The page of the running recording is open.
    var showsRecording = false
    var alert: String?
    /// The meeting to show next, asked for from outside of the app.
    var opens: String?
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
    @ObservationIgnored private var hasStarted = false
    /// From the tap until the microphone is open.
    @ObservationIgnored private var isStarting = false
    @ObservationIgnored private let late = LateSave()

    init(root: URL = Library.standardRoot) {
        // Without its own folder the app can do nothing at all.
        library = try! Library(root: root)
        models = ModelStore(folder: library.models)
        sync = SyncModel(library: library)
        let saved = UserDefaults.quorum.data(forKey: "settings")
        settings = AppSettings.load(saved)
        if saved == nil {
            settings.providers = []
            settings.writers = []
            settings.liveTranscript = true
        }
        L10n.use(settings.appLanguage)
        meetings = library.stored()
        deliveries = library.deliveries()
        models.becameReady = { [weak self] in
            self?.followLive()
            Task { await self?.proveStrong() }
        }
        player.mayPlay = { [weak self] in
            guard let self, self.recording != nil || self.isStarting else { return true }
            self.alert = tr("The sound can be played when the recording ends.")
            return false
        }
        // iOS ends apps in the background as it likes, which says nothing about a model that was being tried.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.models.quit() }
        }
        background.register()
        // iOS shows the work by itself now, and once is enough.
        background.granted = { [weak self] in if self?.recording == nil { self?.island.end() } }
        background.runsOut = { [weak self] in await self?.island.wait() }
        notices.open = { [weak self] in self?.show($0) }
        Deeds.phone = self
        sync.busy = { [weak self] id in
            guard let self else { return true }
            return recording?.id == id || tasks[id] != nil || typedAt[id].map { $0.timeIntervalSinceNow > -10 } == true
        }
        sync.flush = { [weak self] in self?.flush() }
        sync.reload = { [weak self] in self?.reload($0) }
        sync.apply = { [weak self] in self?.apply($0) }
    }

    /// After the first picture is on the screen.
    func started() {
        // iOS may close the window of a running app and open it again, perhaps during a recording, which is no broken one.
        guard !hasStarted else { return }
        hasStarted = true
        island.clear()
        scheduleRetries()
        sync.soon()
        models.renew(ModelJob.all)
        Task { await proveStrong() }
        for meeting in meetings where meeting.state == .recording && meeting.id != recording?.id {
            Task {
                do {
                    let library = library
                    let whole = try await offMain { try library.recover(meeting) }
                    update(whole.id) { $0.take(recovered: whole) }
                } catch { if self.meeting(meeting.id) != nil { alert = error.localizedDescription } }
            }
        }
    }

    /// The app came to the front.
    func woke() {
        recording?.recorder.wake()
        background.resume()
        // A retry that came due while the app was away goes now.
        scheduleRetries()
        Task { await proveStrong() }
        Task { await sync.now() }
        // Not the one of a recording that is about to begin.
        if recording == nil, !isStarting { island.end() }
    }

    /// From the Live Activity or a notice.
    func show(_ id: String) { if recording?.id == id { showsRecording = true } else if meeting(id) != nil { opens = id } }

    // MARK: Meetings

    func meeting(_ id: String?) -> Meeting? { meetings.first { $0.id == id } }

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
        typedAt[id] = .now
        late.later(id) { [weak self] in self?.save(id) }
    }

    private func save(_ id: String) {
        guard let meeting = meeting(id) else { return }
        do { try library.save(meeting) } catch { alert = tr("The meeting could not be saved: \(error.localizedDescription)") }
        sync.soon()
    }

    func flush() { late.flush() }

    /// A sync wrote into this meeting, or removed it.
    private func reload(_ id: String) {
        guard let meeting = library.meeting(id) else {
            guard self.meeting(id) != nil else { return }
            late.drop(id)
            if player.meeting == id { player.close() }
            meetings.removeAll { $0.id == id }
            record { $0.forget(id) }
            return
        }
        if let i = meetings.firstIndex(where: { $0.id == id }) {
            if meetings[i] != meeting { meetings[i] = meeting }
        } else {
            meetings.insert(meeting, at: meetings.firstIndex { $0.startedAt < meeting.startedAt } ?? meetings.endIndex)
        }
    }

    private func apply(_ report: Syncer.Report) {
        // Other sound under the player: it opens it anew.
        if let id = player.meeting, report.resounded.contains(id), !player.isPlaying {
            player.close()
            player.open(id, ["mic", "system"].compactMap { library.sound(id, $0) })
        }
        synced += 1
    }

    func delete(_ id: String) {
        cancel(id)
        late.drop(id)
        if player.meeting == id { player.close() }
        do {
            try library.delete(id)
            sync.deleted(id)
            meetings.removeAll { $0.id == id }
            record { $0.forget(id) }
        } catch { alert = error.localizedDescription }
    }

    /// The sample meeting, just written, in the list and open.
    func showSample(_ id: String) {
        guard let meeting = library.meeting(id) else { return }
        cancel(id)
        if player.meeting == id { player.close() }
        meetings.removeAll { $0.id == id }
        meetings.insert(meeting, at: meetings.firstIndex { $0.startedAt < meeting.startedAt } ?? meetings.endIndex)
        opens = id
    }

    // MARK: Recording

    func record() {
        guard recording == nil else { return showsRecording = true }
        Task { await begin(outside: false) }
    }

    /// `outside`: the app may be in the background, where iOS stops a recording that no Live Activity shows.
    @discardableResult
    private func begin(outside: Bool) async -> Bool {
        // A second tap while the microphone opens.
        guard recording == nil, !isStarting else { return true }
        isStarting = true
        defer { isStarting = false }
        if outside {
            guard AVAudioApplication.shared.recordPermission == .granted else { return false }
        } else if await !AVAudioApplication.requestRecordPermission() {
            alert = tr("Quorum may not use the microphone. Allow it in Settings → Apps → Quorum.")
            return false
        }
        // No window did it when iOS has started the app for this.
        started()
        player.pause()
        var id: String?
        do {
            // Models for the work afterwards step aside.
            await ModelQueue.shared.pause(true)
            let meeting = try library.create(title: tr("Meeting"), app: nil)
            id = meeting.id
            do { try island.begin(meeting.id) } catch { if outside { throw error } }
            let library = library
            let recorder = try await offMain { try Recorder(library: library, id: meeting.id) }
            meetings.insert(meeting, at: 0)
            let new = Recording(id: meeting.id, recorder: recorder)
            recording = new
            showsRecording = true
            live.clear()
            followLive()
            let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow(new) } }
            RunLoop.main.add(ticker, forMode: .common)
            self.ticker = ticker
            return true
        } catch {
            if let id { try? library.delete(id) }
            island.end()
            await ModelQueue.shared.pause(false)
            // From outside it is tried once more in the open app, which then says what is wrong.
            if !outside { alert = tr("The recording did not start: \(error.localizedDescription)") }
            return false
        }
    }

    private func follow(_ recording: Recording) {
        let now = recording.recorder.look()
        island.hear(now.level, now.warning, recording.recorder.elapsed) { lastWords }
        // Nobody sees it while the phone is locked.
        if UIApplication.shared.applicationState != .background { recording.meter.show(now.level, now.warning, recording.recorder.elapsed) }
        // Kept at once: the app may not live to the end of the recording.
        if meeting(recording.id)?.gaps.count != now.gaps.count { update(recording.id) { $0.gaps = now.gaps } }
    }

    /// As much of the newest words as two lines hold.
    private var lastWords: String {
        guard let text = live.lines.last?.text, text.count > 90 else { return live.lines.last?.text ?? "" }
        let end = text.suffix(90)
        return "…" + (end.firstIndex(of: " ").map { end[end.index(after: $0)...] } ?? end)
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
        IslandTip.recordingEnded()
        update(recording.id) { m in
            (m.duration, m.gaps, m.state) = (duration, gaps, .recorded)
        }
        let used = live.last
        Task {
            // The live transcript gives its memory back first.
            await used?.ended()
            // The next recording may run already.
            if self.recording == nil, !isStarting { await ModelQueue.shared.pause(false) }
        }
        if models.serving(.live) != nil || models.status[ModelJob.live.neural] == .ready { process(recording.id) }
        // In front the app shows the work itself, and in the background there may be none to show.
        if UIApplication.shared.applicationState == .active || tasks[recording.id] == nil { island.end() }
    }

    #if DEBUG
        /// The Live Activity for the pictures: first small, then opened by an alert.
        func pretendIsland() {
            island.clear()
            isStarting = true
            let time = UIApplication.shared.beginBackgroundTask()
            Task {
                // iOS refuses it before the app is on the screen.
                try? await Task.sleep(for: .seconds(2))
                do { try island.begin("m3") } catch { print("ISLAND", error) }
                await island.pretend(Demo.recordingState)
                try? await Task.sleep(for: .seconds(14))
                await island.pretend(Demo.recordingState)
                try? await Task.sleep(for: .seconds(8))
                UIApplication.shared.endBackgroundTask(time)
            }
        }

        /// Work on a meeting for the pictures.
        func pretend(_ id: String, at stage: String, _ fraction: Double) { jobs[id] = Job(stage: stage, fraction: fraction) }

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

    /// A line of the notes of any meeting, with the moment of the sound it is about.
    func note(_ text: String, starred: Bool, at time: Double, in id: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard starred || !text.isEmpty else { return }
        let line = starred ? Moments.line(at: time, text) : "[\(clock(time))] \(text)"
        update(id) { $0.notes = Moments.adding(line, at: time, to: $0.notes) }
    }

    /// A line of the notes of the running recording.
    func note(_ text: String, starred: Bool = false) {
        guard let recording else { return }
        note(text, starred: starred, at: recording.recorder.elapsed, in: recording.id)
        if starred { island.mark(Moments.marks(in: meeting(recording.id)?.notes ?? "").count) }
    }

    // MARK: Words and minutes

    /// The AI that writes, when it is set up. A key that was saved for another host is not sent to this one.
    var writer: LLMProvider? {
        guard let ai = settings.writer else { return nil }
        if ai.kind == .apple { return AppleWriter.problem(language: settings.minutesLanguage) == nil ? ai : nil }
        guard !ai.model.isEmpty, ai.endpoint != nil else { return nil }
        guard ai.takesKey, keys.has(ai.id) else { return ai.needsKey ? nil : ai }
        return (try? settings.keyAccount(ai.id, at: ai.keyPlace, saved: { keys.has($0) })) == nil ? nil : ai
    }

    /// Turns the sound into words when there are none yet or `again` asks for it, then writes the minutes: by itself only when the user
    /// said so, because the words leave the phone for that.
    func process(_ id: String, again: Bool = false, write: Bool? = nil) {
        guard tasks[id] == nil, let meeting = meeting(id) else { return }
        let provider = write ?? (settings.autoProcess != .never) ? writer : nil
        // Read now: the phone may be locked when the minutes are due, and a locked Keychain gives nothing.
        let key = provider.map { provider in Result { provider.takesKey ? try Keychain.key(provider.id, at: provider.keyPlace, settings) : "" } }
        background.begin(id, meeting.title, tr("Writing down the meeting"))
        if UIApplication.shared.applicationState == .active { notices.ask() }
        notices.forget(id)
        update(id) { $0.problems = [] }
        tasks[id] = Task {
            var problem: String?
            do {
                if again || library.chosenTranscript(meeting) == nil { try await transcribe(id) }
                if let provider, let key { try await self.write(id, provider, key.get()) }
                update(id) { $0.state = .processed }
                try await sendDue(id, askedForMinutes: provider != nil)
            } catch { problem = error.localizedDescription }
            // `cancel` has tidied up, and the meeting may be deleted or in work again.
            guard !Task.isCancelled else { return }
            if let problem { update(id) { $0.problems.append(problem) } }
            if UIApplication.shared.applicationState != .active, let meeting = self.meeting(id) {
                notices.post(id, meeting.title, problem ?? (provider == nil ? tr("The words are written down.") : tr("Minutes written")))
            }
            finish(id)
        }
    }

    /// As at the end of the Mac's pipeline: every output that asks for it gets the meeting, and one that fails does not stop the others.
    private func sendDue(_ id: String, askedForMinutes: Bool) async throws {
        let hasMinutes = !library.minutes(id).isEmpty
        for output in settings.outputs {
            guard let meeting = meeting(id), output.isDue(meeting, hasMinutes: hasMinutes, askedForMinutes: askedForMinutes) else { continue }
            try Task.checkCancellation()
            report(id, tr("Sending to \(output.name)"), all: 0.95)
            do { try await send(id, to: output.id) } catch {
                try Task.checkCancellation()
                update(id) { $0.problems.append("\(output.name): \(error.localizedDescription)") }
            }
        }
    }

    /// At once for the user; a model stops at its next step.
    func cancel(_ id: String) {
        tasks[id]?.cancel()
        finish(id)
    }

    private func finish(_ id: String) {
        tasks[id] = nil
        jobs[id] = nil
        if island.meeting == id, recording?.id != id { island.end() }
        background.end(id)
        sync.soon()
    }

    private func report(_ id: String, _ stage: String, _ fraction: Double? = nil, waits: Bool = false, all: Double) {
        guard tasks[id] != nil else { return }
        jobs[id] = Job(stage: stage, fraction: fraction, waits: waits)
        background.report(id, all)
        if recording == nil { island.work(id, stage, all) }
    }

    /// Work with a model, which waits while a recording runs and then begins anew.
    private func inTurn<T: Sendable>(_ id: String, _ stage: String, _ fraction: Double? = nil, all: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        report(id, stage, fraction, all: all)
        return try await ModelQueue.shared.run(waiting: { held in
            Task { @MainActor in
                let waits = held && self.recording != nil
                self.report(id, waits ? tr("Paused until the recording ends") : stage, waits ? nil : fraction, waits: waits, all: all)
            }
        }, work)
    }

    private func transcribe(_ id: String) async throws {
        let library = library, settings = settings, fixer = fixer
        let looking = tr("Looking for speech")
        report(id, looking, all: 0)
        guard let engine = await models.settled(.live) else { throw ServiceError(tr("The speech model is not here yet. Download it in Settings.")) }
        let (audio, map) = try await inTurn(id, looking, all: 0) {
            try await LocalSpeech.stoppable { token in
                var samples = try library.spoken(id)
                let map = try LocalSpeech.speech(in: samples, token: token)
                map.cut(&samples)
                return (samples, map)
            }
        }
        guard map.count > 0 else { throw ServiceError(tr("No speech was found in this recording.")) }

        let apart = tr("Telling speakers apart")
        report(id, apart, all: 0.1)
        var spans: [SpeakerSpan] = []
        if let diarizer = await models.settled(.speakers) {
            let file = models.path(diarizer)
            do {
                spans = try await inTurn(id, apart, all: 0.1) { map.original(try await LocalSpeech.stoppable { try LocalSpeech.diarize(audio, model: file, token: $0) }) }
            } catch {
                // The words are worth having without the speakers.
                try Task.checkCancellation()
                update(id) { $0.problems.append("\(apart): \(error.localizedDescription)") }
            }
        }
        if Set(spans.map(\.speaker)).count < 2 { spans = [] }
        // The speakers keep the numbers they had, and with them their names.
        if let before = meeting(id).flatMap(library.chosenTranscript) {
            let numbers = Voices.numbers(spans, like: before.turns, merged: meeting(id)?.merged ?? [])
            for i in spans.indices { spans[i].speaker = numbers[spans[i].speaker] ?? spans[i].speaker }
        }

        var strong = strongSpeech
        if let one = strong, await !models.proves(one) { strong = nil }
        let stage = tr("Writing down the words"), small = models.path(engine), speakers = spans
        let strongFile = strong.map(models.path), chip = GraphicsChip(for: strong ?? engine)
        let start = ContinuousClock.now
        let (turns, heard) = try await inTurn(id, stage, 0, all: 0.2) {
            let (words, heard) = try await PhoneSpeech.transcribe(audio, map, strong: strongFile, small: small, chip: chip, languages: settings.languages) { done in
                // Late news must not hide what came after it.
                Task { @MainActor in if self.jobs[id]?.stage == stage { self.report(id, stage, done, all: 0.2 + done * 0.5) } }
            }
            return (Turns.build(mic: fixer.fix(words), system: [], micSpeakers: speakers), heard)
        }
        try Task.checkCancellation()
        guard !turns.isEmpty else { throw ServiceError(tr("No words were recognised.")) }
        let maker = strong.flatMap { heard.used.contains(.strong) ? $0 : nil } ?? engine
        let name = heard.name(strong: maker.name, small: engine.name)
        let kept = try library.add(Transcript(engineID: maker.id, engineName: name, seconds: (ContinuousClock.now - start) / .seconds(1), turns: turns), in: id)
        update(id) { $0.use(transcript: maker.id, kept: kept, keepingEdits: false) }
    }

    private func write(_ id: String, _ provider: LLMProvider, _ key: String) async throws {
        guard let meeting = meeting(id), let transcript = library.chosenTranscript(meeting) else { return }
        let stage = tr("\(provider.writerName) is writing the minutes")
        report(id, stage, all: 0.7)
        let brief = settings.brief(for: meeting, keywords: settings.keywords)
        let work: @Sendable () async throws -> MinutesRun = {
            try await LLMClient(http: HTTP(meeting: id)).writeMinutes(provider, key: key, transcript: transcript, meeting: meeting, brief: brief)
        }
        // A model on this iPhone waits for its turn like the ones for speech.
        let run = provider.isLocal ? try await inTurn(id, stage, all: 0.7, work) : try await work()
        try Task.checkCancellation()
        let kept = try library.add(run, in: id)
        update(id) { m in
            m.use(minutes: run.id, kept: kept, keepingEdits: false)
            m.took(brief.prompt)
            if !m.titleEdited, !run.minutes.title.isEmpty { m.title = run.minutes.title }
        }
    }
}

extension PhoneModel {
    /// The system's own model, which costs nothing and keeps every word here.
    func useApple(_ on: Bool) {
        if !settings.providers.contains(where: { $0.id == LLMProvider.apple.id }) { settings.providers.insert(.apple, at: 0) }
        settings.writers = on ? [LLMProvider.apple.id] : []
        if on { settings.autoProcess = .afterStop }
    }
}

extension PhoneModel: Sender {}

/// What the Dynamic Island, the Lock Screen, Control Center and Siri do.
extension PhoneModel: RecordingDeeds {
    func beginOutside() async -> Bool { await begin(outside: true) }

    func mark() { note("", starred: true) }

    func askToStop(_ asks: Bool) { island.ask(asks) }
}
