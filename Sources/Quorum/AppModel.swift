import AVFoundation
import AppKit
import QuorumCore

/// Levels of the running recording; apart from `AppModel` so ten updates a second redraw the waveform only.
@MainActor @Observable
final class LiveLevels {
    static let length = 60
    private(set) var mic = [Float](repeating: 0, count: length)
    private(set) var system = [Float](repeating: 0, count: length)
    private(set) var elapsed = 0.0
    /// Whole seconds, for what shows the time only.
    private(set) var seconds = 0

    func push(_ levels: Recorder.Levels, elapsed: Double) {
        mic.removeFirst()
        mic.append(levels.mic.squareRoot())
        system.removeFirst()
        system.append(levels.system.squareRoot())
        self.elapsed = elapsed
        if seconds != Int(elapsed) { seconds = Int(elapsed) }
    }

    func reset() {
        mic = Array(repeating: 0, count: Self.length)
        system = mic
        elapsed = 0
        seconds = 0
    }
}

@MainActor @Observable
final class AppModel {
    /// `isThinking`: an AI is at it now, not the network or a wait.
    struct Job: Equatable { var stage: String, fraction: Double?, isThinking = false }
    struct Joining: Equatable { var ids: [String], fraction: Double }

    let library: Library
    let models: ModelStore
    let live = LiveLevels()
    let sync: SyncModel
    /// Counted up when a sync changed what is on disk, for the pages that read it.
    private(set) var synced = 0
    /// When notes were last typed, by meeting: a sync leaves such a meeting alone for a moment.
    @ObservationIgnored private var typedAt: [String: Date] = [:]
    let liveTranscript = LiveTranscript()
    let panel = PanelModel()
    let player = Player()
    let meet: MeetLink
    let keys = KeyRing()
    let uploads: Uploads
    let localAI = LocalAI()
    let setup = ModelSetup()
    /// The set-up sheet over the main window.
    var showsSetup = false
    let spoken = SpokenIndex()
    var settingsPage = SettingsView.Page.general
    /// The output whose settings are open.
    var settingsOutput: String?

    private(set) var meetings: [Meeting] = []
    /// The meeting on the right.
    var selection: String? { didSet { alsoPicked = [] } }
    private var alsoPicked: Set<String> = []
    /// The meetings marked in the list, `selection` among them.
    var picked: Set<String> { selection.map { alsoPicked.union([$0]) } ?? alsoPicked }
    /// The question or list of a join that is on screen.
    var joinSheet: JoinSheet?
    /// The join that runs now.
    private(set) var joining: Joining?
    /// The last join asked for, and the copying of the one that runs.
    @ObservationIgnored private var joinTask: Task<Bool, Never>?
    @ObservationIgnored private var joinWork: Task<JoinDraft, Error>?
    private(set) var recordingID: String? { didSet { holdModels() } }
    private(set) var recordingWarning: RecordingWarning? { didSet { panel.recorderWarning = recordingWarning } }
    private(set) var jobs: [String: Job] = [:]
    /// Written through `record`, in Sending.swift.
    var deliveries = Deliveries()
    /// "meeting output" of what is on its way.
    var sending: Set<String> = []
    /// Shown once in the main window.
    var alert: String?
    /// Files being read into new meetings.
    var importing: Set<URL> = []
    /// What left this Mac, for the list in Settings.
    private(set) var ledger = Ledger()
    /// A link wants to send a meeting to services that are not switched on for that.
    struct LinkRequest: Equatable { var id: String, engines: [String], writers: [String], services: [String] }
    var linkRequest: LinkRequest?

    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            late.later("settings") { [weak self] in self?.saveSettings() }
            if settings.nothingLeaves != oldValue.nothingLeaves {
                Gate.shared.nothingLeaves = settings.nothingLeaves
                // The program that answers AI apps reads it from disk.
                late.flush("settings")
                sync.soon()
            }
            if settings.autoProcess != oldValue.autoProcess { processWaiting() }
            if settings.addsWords, !oldValue.addsWords { addWordsIfAsked() }
            if settings.shortcut != oldValue.shortcut { panel.shortcut = settings.shortcut.label }
            if settings.liveTranscript != oldValue.liveTranscript { followLive(asked: true) }
            if settings.appLanguage != oldValue.appLanguage {
                L10n.use(settings.appLanguage)
                // The menus macOS draws itself follow at the next start.
                if settings.appLanguage.isEmpty { UserDefaults.quorum.removeObject(forKey: "AppleLanguages") } else {
                    UserDefaults.quorum.set([settings.appLanguage], forKey: "AppleLanguages")
                }
            }
        }
    }
    /// Words found in the meetings; changed through `notice`, in Words.swift.
    var suggestions = Suggestions()
    /// People whose voice the user asked to remember.
    private(set) var people: [Person] = []

    /// The user turned the live transcript off for this recording.
    private var isLiveOff = false
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var detector: CallDetector?
    @ObservationIgnored private var awake: NSObjectProtocol?
    /// Finished recordings whose minutes will be written by themselves; kept for the next start of the app.
    var waiting = Set(UserDefaults.quorum.stringArray(forKey: "waiting") ?? []) {
        didSet { if waiting != oldValue { UserDefaults.quorum.set(waiting.sorted(), forKey: "waiting") } }
    }
    /// Jobs nobody asked for: closing the app only puts them off.
    @ObservationIgnored var automatic: Set<String> = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastTask: Task<Void, Never>?
    /// Meetings whose job writes to disk now, as opposed to waiting for its turn.
    @ObservationIgnored private var working: Set<String> = []
    /// The app whose call the user processes beside: they asked for it. The next call holds the work back again.
    @ObservationIgnored private var allowedCall: String?
    @ObservationIgnored private let late = LateSave()
    @ObservationIgnored var retryTask: Task<Void, Never>?
    @ObservationIgnored var notionSessions: [String: OAuthSession] = [:]
    @ObservationIgnored private var peakCache: [String: (mic: [UInt8], system: [UInt8])] = [:]

    init(library: Library) {
        self.library = library
        models = ModelStore(folder: library.models)
        meet = MeetLink(library: library.root)
        sync = SyncModel(library: library)
        uploads = Uploads(library: library)
        let saved = UserDefaults.quorum.data(forKey: "settings")
        var (settings, isWhole) = AppSettings.read(saved)
        // The next change writes over what this version could not read.
        if !isWhole { UserDefaults.quorum.set(saved, forKey: "settings.unreadable") }
        // Somebody of 0.2 who has just the models this Mac would get anyway need not be told that they chose them.
        if settings.quality == .own, settings.uses(ModelChoice(.automatic, on: .here(onPower: true), having: models.downloaded)) { settings.quality = .automatic }
        settings.adoptKeys(saved: Keychain.exists)
        self.settings = settings
        L10n.use(settings.appLanguage)
        Gate.shared.nothingLeaves = settings.nothingLeaves
        ledger = library.ledger()
        people = library.people()
        suggestions = library.suggestions()
        deliveries = library.deliveries()
        library.finishJoins()
        meetings = library.stored()
        selection = meetings.first?.id
        models.becameReady = { [weak self] in
            self?.processWaiting()
            self?.clearOutdated()
        }
        panel.shortcut = settings.shortcut.label
        panel.act = { [weak self] in
            switch $0 {
            case .record: self?.startRecording()
            case .stop: self?.stopRecording()
            }
        }
        keepLedger()
        // Not one that another copy of the app records now.
        for m in meetings where m.state == .recording && !library.isBeingRecorded(m.id) { recover(m) }
        showsSetup = !settings.welcomed
        OllamaEngine.folder = library.root.appending(path: "ollama")
        setup.model = self
        sync.busy = { [weak self] id in
            guard let self else { return true }
            return isBusy(id) || typedAt[id].map { $0.timeIntervalSinceNow > -10 } == true
        }
        sync.flush = { [weak self] in
            NotificationCenter.default.post(name: .quorumSaves, object: nil)
            self?.late.flush()
        }
        sync.reload = { [weak self] in self?.reload($0) }
        sync.apply = { [weak self] in self?.apply($0) }
    }

    /// From now on what leaves is written down here.
    func keepLedger() {
        Gate.shared.keep(ledger) { [library, weak self] ledger in
            try? library.save(ledger)
            Task { @MainActor in self?.ledger = Gate.shared.ledger }
        }
    }

    private func saveSettings() {
        #if DEBUG
            // Pictures are drawn with made-up settings. Saved, they would have the next debug run send its meetings to Apple Notes.
            if ProcessInfo.processInfo.environment["QUORUM_SNAPSHOT"] != nil { return }
        #endif
        UserDefaults.quorum.set(try? JSONEncoder().encode(settings), forKey: "settings")
    }

    /// Before the app ends: what was typed a moment ago, and the work that was not finished.
    func saveNow() {
        waiting.formUnion(automatic)
        NotificationCenter.default.post(name: .quorumSaves, object: nil)
        late.flush()
    }

    /// Before the app ends, after `stopRecording`. Holds up the end for as long as a model takes to stop, though never long.
    func releaseModels() {
        let live = liveTranscript.last, gone = DispatchSemaphore(value: 0)
        Task.detached {
            await live?.ended()
            await ModelQueue.shared.close()
            gone.signal()
        }
        _ = gone.wait(timeout: .now() + 5)
        models.quit()
    }

    func startWatching() {
        sync.watch()
        if settings.meetNames { installExtension() }
        detector = CallDetector(
            meet: meet,
            lookUp: { [weak self] in (self?.settings.useCalendar ?? false, self?.settings.readTabs ?? false) },
            onChange: { [weak self] in
                self?.callChanged($0)
                if $0 == nil { self?.allowedCall = nil }
                self?.holdModels()
                self?.processWaiting()
            })
        if settings.meetNames, let problem = meet.problem { alert = tr("The browser extension cannot reach Quorum: \(problem)") }
        Task { [uploads, settings] in
            await CloudTranscriber(uploads: uploads).deleteLeftovers { engine, base in
                (try? Keychain.key(engine, at: URL(string: base)?.host()?.lowercased() ?? "", settings)) ?? ""
            }
        }
        // A model with a name the disk does not tell, or one of an Ollama that keeps its models elsewhere.
        if !settings.localWriter.isEmpty, !localAI.has(settings.localWriter) { localAI.refresh() }
        Power.observe { [weak self] in self?.processWaiting() }
        processWaiting()
        renewModels()
        scheduleRetries()
        offerContinuation()
    }

    // MARK: Meetings

    func meeting(_ id: String?) -> Meeting? { id.flatMap { id in meetings.first { $0.id == id } } }

    func update(_ id: String, _ change: (inout Meeting) -> Void) {
        guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        var m = meetings[i]
        change(&m)
        guard m != meetings[i] else { return }
        var typed = meetings[i]
        typed.notes = m.notes
        meetings[i] = m
        // Notes change with every keystroke.
        late.later(id) { [weak self] in self?.save(id) }
        if typed != m { late.flush(id) } else { typedAt[id] = .now }
    }

    private func save(_ id: String) {
        guard let m = meeting(id) else { return }
        do { try library.save(m) } catch { alert = tr("The meeting could not be saved: \(error.localizedDescription)") }
        sync.soon()
    }

    /// Makes a recording usable that a crash cut off, while the rest of the library is there already.
    private func recover(_ meeting: Meeting) {
        let id = meeting.id, library = library
        jobs[id] = Job(stage: tr("Recovering the recording"), fraction: nil)
        working.insert(id)
        tasks[id] = Task {
            do {
                let whole = try await offMain { try library.recover(meeting) }
                update(id) { $0.take(recovered: whole) }
                peakCache[id] = nil
                player.reload(whole, library: library)
            } catch { alert = tr("The meeting could not be saved: \(error.localizedDescription)") }
            end(id)
            announce(id, .recorded)
            processWaiting()
            offerContinuation()
        }
    }

    /// A meeting that did not come from the recorder, in its place by date.
    func add(_ meeting: Meeting) {
        meetings.insert(meeting, at: meetings.firstIndex { $0.startedAt < meeting.startedAt } ?? meetings.count)
        sync.soon()
    }

    /// What is marked in the list. The meeting on the right stays while it is among them.
    func pick(_ ids: Set<String>) {
        selection = selection.flatMap { ids.contains($0) ? $0 : nil } ?? meetings.first { ids.contains($0.id) }?.id
        alsoPicked = ids
    }

    func delete(_ id: String) {
        guard id != recordingID, let i = meetings.firstIndex(where: { $0.id == id }) else { return }
        stopTask(id)
        if player.meetingID == id { player.close() }
        late.flush(id)
        let meeting = meetings.remove(at: i), job = working.contains(id) ? tasks[id] : nil
        alsoPicked.remove(id)
        record { $0.queue.removeAll { $0.meeting == id } }
        notice { $0.forget(id) }
        if selection == id { selection = meetings.isEmpty ? nil : meetings[min(i, meetings.count - 1)].id }
        Task {
            // A job in the middle of its work still writes; what it writes goes to the Trash as well.
            await job?.value
            do {
                try library.delete(id)
                sync.deleted(id)
                record { $0.forget(id) }
            } catch {
                add(meeting)
                alert = tr("The meeting could not be deleted: \(error.localizedDescription)")
            }
        }
    }

    func peaks(_ id: String) -> (mic: [UInt8], system: [UInt8]) {
        if let hit = peakCache[id] { return hit }
        guard id != recordingID else { return ([], []) }
        func read(_ track: String) -> [UInt8] { (try? Data(contentsOf: library.peaks(id, track))).map(Array.init) ?? [] }
        let value = (read("mic"), read("system"))
        peakCache[id] = value
        return value
    }

    /// How often the user preferred each engine when there was something to compare.
    func wins(_ id: String) -> Int {
        meetings.count { ($0.transcriptPicked && $0.uses(transcriptBy: id)) || ($0.minutesPicked && $0.uses(minutesBy: id)) }
    }

    // MARK: Voices

    /// Names the voices that sound like somebody remembered, unless they have a name already.
    private func nameVoices(_ id: String, _ samples: [VoiceSample]) {
        let found = people.match(samples)
        update(id) { m in
            for speaker in m.recognised { m.speakerNames[speaker] = nil }
            (m.recognised, m.suggested) = ([], [:])
            // The user on their own microphone stays "Me"; somebody else who sits at this Mac gets their name.
            for (speaker, match) in found where m.speakerNames[speaker] == nil && !(speaker == Speaker.me && match.person.isMe) {
                if match.isSure {
                    m.speakerNames[speaker] = match.person.name
                    m.recognised.insert(speaker)
                } else if speaker != Speaker.me, !m.refused.contains(match.person.id) {
                    m.suggested[speaker] = match.person.withoutVoice
                }
            }
        }
    }

    /// The voices of a meeting that was just transcribed: they get their names, and the people behind them are known better.
    func meet(_ samples: [VoiceSample], in id: String, isCall: Bool) {
        nameVoices(id, samples)
        let named = meeting(id)
        change { people in
            people.learnByItself(samples.filter { $0.speaker != Speaker.me }, names: named?.speakerNames ?? [:], refused: named?.refused ?? [])
            if isCall, settings.learnOwnVoice, let mine = samples.first(where: { $0.speaker == Speaker.me }) {
                people.learnOwn(mine, name: library.voices(id)?.me ?? meeting(id)?.speakerNames[Speaker.me] ?? NSFullUserName())
            }
        }
    }

    /// After a change of the people, everything the app named by itself is named anew in all meetings; what the user wrote stays.
    private func nameVoicesAgain(except current: String? = nil) {
        let library = library, ids = meetings.filter { $0.state == .processed && $0.id != current }.map(\.id)
        Task {
            let all = try? await offMain { ids.map { ($0, library.samples($0)) } }
            for (id, samples) in all ?? [] where !samples.isEmpty { nameVoices(id, samples) }
        }
    }

    /// The answer to "Is this Lan?".
    func answer(_ speaker: String, in id: String, isRight: Bool) {
        guard let person = meeting(id)?.suggested[speaker] else { return }
        if isRight { name(speaker, person.name, in: id, remember: true) } else {
            update(id) {
                $0.suggested[speaker] = nil
                $0.refused.insert(person.id)
            }
        }
    }

    /// Two speakers of a meeting that are one person: `speaker` becomes part of `other` in every transcript and stays so in later runs.
    func merge(_ speaker: String, into other: String, in id: String) {
        guard speaker != other, speaker != Speaker.me, let old = meeting(id) else { return }
        do {
            for var transcript in library.transcripts(id) {
                transcript.merge(speaker, into: other)
                try library.save(transcript, in: id)
            }
            var samples = library.samples(id)
            samples.merge(speaker, into: other)
            try library.save(samples, in: id)
            update(id) { $0.merge(speaker, into: other) }
            let isKnown = people.knows(meeting: id, speaker: speaker) || people.knows(meeting: id, speaker: other)
            change { people in
                people.forget(meeting: id, speaker: speaker)
                if isKnown, let name = [other, speaker].compactMap({ old.speakerNames[$0] }).first(where: { !$0.isEmpty }), let sample = samples.first(where: { $0.speaker == other }) {
                    people.learn(sample, name: name)
                }
            }
        } catch { alert = tr("The meeting could not be saved: \(error.localizedDescription)") }
    }

    /// Whether this voice says enough in the meeting to be remembered. A meeting from before voices were kept, or before they were searched
    /// for a second person, is listened to now.
    func canRemember(_ speaker: String, in id: String) async -> Bool {
        if library.samples(id).first(where: { $0.speaker == speaker })?.halves == nil, let meeting = meeting(id), let transcript = library.transcripts(id).first(where: { $0.id == meeting.transcriptID }) {
            let library = library
            let samples = try? await offMain { () -> [VoiceSample] in
                let turns = Dictionary(grouping: transcript.turns, by: \.speaker)
                let numbers = Dictionary(uniqueKeysWithValues: turns.keys.sorted().enumerated().map { ($1, $0) })
                let spans = transcript.turns.map { SpeakerSpan(speaker: numbers[$0.speaker]!, t0: $0.t0, t1: $0.t1) }
                let clean = Voiceprint.alone(spans)
                // The others are on the call audio, unless everybody shared the microphone.
                let peaks = (try? Data(contentsOf: library.peaks(id, "system"))) ?? Data()
                let inRoom = !peaks.contains { $0 > 0 }
                func hear(_ speakers: [String], _ track: String) throws -> [VoiceSample] {
                    guard !speakers.isEmpty else { return [] }
                    let named = Dictionary(uniqueKeysWithValues: speakers.map { ($0, clean[numbers[$0]!] ?? []) })
                    return try VoiceprintModel().samples(of: named, in: Wav.read(library.audio(id, track)), meeting: id)
                }
                // Meetings of older versions did not note who was on the microphone.
                let mine = turns.keys.filter { meeting.onMic.isEmpty ? inRoom || $0 == Speaker.me : meeting.onMic.contains($0) }
                let theirs = turns.keys.filter { !mine.contains($0) }
                return try hear(mine, "mic") + hear(theirs, "system")
            }
            if let heard = samples?.filter({ $0.speaker == speaker }), !heard.isEmpty { try? library.save(library.samples(id).filter { $0.speaker != speaker } + heard, in: id) }
        }
        // A mix of several people would later give this name to any of them.
        return library.samples(id).contains { $0.speaker == speaker && $0.isWorthKeeping }
    }

    func name(_ speaker: String, _ name: String, in id: String, remember: Bool) {
        update(id) {
            $0.speakerNames[speaker] = name
            $0.recognised.remove(speaker)
            $0.suggested[speaker] = nil
        }
        change { people in
            // Also after "Is this Lan?", which is asked about mixes too.
            if remember, !name.isEmpty, let sample = library.samples(id).first(where: { $0.speaker == speaker }), sample.isWorthKeeping {
                people.learn(sample, name: name)
                if speaker == Speaker.me, let i = people.firstIndex(where: { $0.knows(sample) }) {
                    for k in people.indices { people[k].isMe = k == i }
                    settings.learnOwnVoice = true
                }
            } else {
                people.forget(meeting: id, speaker: speaker)
            }
        }
        notice { $0.meet([name], in: id) }
        // The meetings already recorded follow, also when a wrong name is taken back.
        nameVoicesAgain(except: id)
    }

    func rename(_ person: Person, to name: String) {
        guard !name.isEmpty else { return }
        change { people in
            guard let i = people.firstIndex(where: { $0.id == person.id }) else { return }
            people[i].name = name
            // Two entries of one name are one person, unless they sound nothing alike.
            if let twin = people.first(where: { $0.id != person.id && $0.name.compare(name, options: .caseInsensitive) == .orderedSame && $0.couldBe(people[i]) }) {
                people.merge(twin.id, into: person.id)
            }
        }
        // Where the user named this voice by hand, the new name goes too.
        for sample in person.samples where sample.learned != true {
            update(sample.meeting) { if $0.speakerNames[sample.speaker] == person.name { $0.speakerNames[sample.speaker] = name } }
        }
        nameVoicesAgain()
    }

    /// Two entries that are one person: the voice of `gone` becomes part of `kept`, and meetings call them by that name.
    func merge(_ gone: Person, into kept: Person) {
        guard gone.id != kept.id else { return }
        change { $0.merge(gone.id, into: kept.id) }
        // Somebody else of that name keeps it, so then only the meetings with this voice change.
        let isShared = people.contains { $0.name == gone.name && $0.id != kept.id }
        let own = Set(gone.samples.map(\.meeting))
        for meeting in meetings where !isShared || own.contains(meeting.id) { update(meeting.id) { $0.rename(speakersNamed: gone.name, to: kept) } }
        nameVoicesAgain()
    }

    /// How many meetings have this person in them.
    func meetings(with person: Person) -> Int {
        Set(person.samples.map(\.meeting)).union(meetings.filter { $0.speakerNames.values.contains(person.name) }.map(\.id)).count
    }

    func forget(_ person: Person) {
        if person.isMe { settings.learnOwnVoice = false }
        // Names already in the meetings stay, as the dialog promises.
        for meeting in meetings { update(meeting.id) { $0.keepName(person.name) } }
        change { $0.removeAll { $0.id == person.id } }
        nameVoicesAgain()
    }

    private func change(_ work: (inout [Person]) -> Void) {
        var new = people
        work(&new)
        guard new != people else { return }
        people = new
        do { try library.save(new) } catch { alert = tr("The voices could not be saved: \(error.localizedDescription)") }
    }

    // MARK: Recording

    var isRecording: Bool { recordingID != nil }
    /// The user is in a call or records something.
    var inCall: Bool { isRecording || detector?.call != nil }

    func toggleRecording() { isRecording ? stopRecording() : startRecording() }

    /// The global shortcut. One press must not end a recording: the first asks in the panel, the second stops.
    func pressedShortcut() {
        if isRecording { panel.send(panel.state.isConfirming ? .stop : .askStop) } else { startRecording() }
    }

    /// Asks before quitting ends a recording.
    func mayQuit() -> Bool {
        guard recorder != nil else { return true }
        let alert = NSAlert()
        alert.messageText = tr("Quorum is recording")
        alert.informativeText = tr("Quitting stops the recording. What is recorded so far is saved.")
        // The first button answers the Return key, which must not cost any sound.
        alert.addButton(withTitle: tr("Keep recording"))
        alert.addButton(withTitle: tr("Stop and save"))
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// `continuing` is a meeting the new recording is added to when it stops.
    func startRecording(continuing: String? = nil) {
        guard !isRecording else { return }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                recordingFailed(tr("Quorum has no access to the microphone. Open System Settings → Privacy & Security → Microphone and turn Quorum on."))
                NSApp.activate()
                return
            }
            guard !isRecording else { return }
            let call = detector?.call, before = meeting(continuing)
            let title = call?.title ?? before?.title ?? call.map { tr("\($0.service) call") } ?? tr("Meeting \(Date.now.time)")
            do {
                let meeting = try library.create(title: title, app: call?.service)
                let new: Recorder
                do { new = try Recorder(library: library, id: meeting.id) } catch {
                    try? library.delete(meeting.id)
                    throw error
                }
                recorder = new
                meetings.insert(meeting, at: 0)
                update(meeting.id) {
                    $0.hadCall = call != nil
                    $0.continues = before?.id
                }
                if settings.useCalendar { notice { $0.meet(Agenda.guests(), in: meeting.id) } }
                meet.startLog { [recorder] in recorder?.elapsed ?? 0 }
                recordingID = meeting.id
                isLiveOff = false
                liveTranscript.clear()
                followLive(asked: true)
                selection = meeting.id
                recordingWarning = nil
                live.reset()
                panel.send(.started)
                awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: tr("Recording a meeting"))
                let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
                // Also while the question before quitting is open.
                RunLoop.main.add(ticker, forMode: .common)
                self.ticker = ticker
                Task { await openDevices(new, meeting.id) }
            } catch {
                recordingFailed(tr("Recording failed: \(error.localizedDescription)"))
                NSApp.activate()
            }
        }
    }

    /// Core Audio may hang for half a minute, so the devices open away from the main thread while the recording is already on.
    private func openDevices(_ new: Recorder, _ id: String) async {
        do {
            try await new.openDevices()
            if recorder === new { recordingWarning = new.warning }
        } catch {
            // Stopped meanwhile: what there is, is saved.
            guard recorder === new else { return }
            endRecording()
            _ = new.stop(library: library, id: id)
            _ = meet.finishLog()
            delete(id)
            recordingFailed(tr("Recording failed: \(error.localizedDescription)"))
            NSApp.activate()
        }
    }

    /// Said on a card that stays, because the window that shows the alert is usually closed during a call.
    private func recordingFailed(_ text: String) {
        alert = text
        panel.send(.failed(text))
    }

    /// The switch beside the words. Off is meant for this recording only; on is remembered for the next ones too.
    var showsLive: Bool {
        get { settings.liveTranscript && !isLiveOff }
        set {
            isLiveOff = !newValue
            if newValue, !settings.liveTranscript { settings.liveTranscript = true } else { followLive(asked: true) }
        }
    }

    /// Starts or stops the live transcript of the running recording, as the setting says. Turning it on for the first time downloads
    /// the light model, and it begins when that is here.
    private func followLive(asked: Bool = false) {
        guard showsLive else { return liveTranscript.stop(recorder) }
        // A download that failed is tried again when the user asks, not by itself.
        if asked { models.bring(.live) }
        guard let recorder, let id = recordingID else { return }
        guard let engine = models.serving(.live, now: true) else {
            let wanted = models.wanted(.live)
            models.check(.live, atOnce: true)
            switch models.status[wanted.id] {
            case .failed(let reason): liveTranscript.wait(reason)
            case .ready: liveTranscript.wait(tr("Preparing the live transcript for this Mac, which takes half a minute the first time"))
            default: liveTranscript.wait(tr("Downloading \(wanted.name) for the live transcript"))
            }
            return withObservationTracking { _ = models.serving(.live, now: true) } onChange: { [weak self] in Task { @MainActor in self?.followLive() } }
        }
        let setup = LiveEngine.Setup(model: models.path(engine), languages: settings.languages,
                                     fixer: KeywordFixer(listenedFor, refused: suggestions.refusals, isWord: Terms.dictionary(settings.languages)),
                                     people: settings.recogniseVoices ? people : [])
        liveTranscript.start(setup, recorder, speaking: { [meet] in meet.speaker(from: $0, to: $1) }) { [weak self] speaker, name in
            // A guess like those by voice: the transcript made later tells speakers apart anew.
            self?.update(id) {
                $0.speakerNames[speaker] = name
                $0.recognised.insert(speaker)
            }
        }
    }

    /// At the start of the app: the model for live words is loaded before a meeting needs it, and users of older models get the new ones.
    func renewModels() {
        guard !models.isBorrowed else { return }
        models.renew(settings.liveTranscript ? [.live, .speakers] : [.speakers])
        clearOutdated()
    }

    /// Deletes models for Metal that the Neural Engine replaced, once no work can still open them.
    private func clearOutdated() {
        guard !models.outdated.isEmpty else { return }
        Task {
            while let task = lastTask {
                await task.value
                if task == lastTask { break }
            }
            // Returns after a recording that may still listen with one.
            try? await ModelQueue.shared.run {}
            for old in models.outdated {
                // The small one may also be the user's choice for whole meetings.
                if readyEngines.contains(old.id) { models.keep(old) } else { models.delete(old) }
            }
        }
    }

    private func tick() {
        guard let recorder else { return }
        let before = Int(live.elapsed / 5)
        let levels = recorder.takeLevels()
        live.push(levels, elapsed: recorder.elapsed)
        panel.hear(levels, at: live.elapsed)
        guard Int(live.elapsed / 5) != before, live.elapsed > 9 else { return }
        let isFull = recorder.room == .full
        if recorder.error != nil || isFull { return stopRecording(diskIsFull: isFull) }
        recordingWarning = recorder.warning
            ?? (recorder.systemIsSilent && AudioProcess.othersArePlaying ? RecordingWarning(place: .theirs, text: tr("Nothing heard from the others yet")) : nil)
        // The names from the call are only in memory; a crash must not cost them.
        if let id = recordingID, let voices = meet.logSoFar() { try? library.save(voices, in: id) }
    }

    func stopRecording() { stopRecording(diskIsFull: false) }

    /// Nothing is being recorded from here on; the recorder still has to be stopped.
    private func endRecording() {
        ticker?.invalidate()
        liveTranscript.stop(recorder)
        recorder = nil
        recordingID = nil
        recordingWarning = nil
        awake.map(ProcessInfo.processInfo.endActivity)
        awake = nil
    }

    private func stopRecording(diskIsFull: Bool) {
        guard let id = recordingID, let recorder else { return }
        endRecording()
        let duration = recorder.stop(library: library, id: id), voices = meet.finishLog()
        let failure = recorder.failure
        let cut = diskIsFull ? Gap(.disk, at: duration) : failure.map { Gap(.write, at: $0.at) }
        update(id) {
            $0.duration = duration
            $0.state = .recorded
            $0.gaps = recorder.gaps + [cut].compactMap(\.self)
        }
        // A meeting that was deleted meanwhile is not continued: the new part is a meeting of its own.
        let before = meeting(meeting(id)?.continues)?.id
        if before == nil { update(id) { $0.continues = nil } }
        if diskIsFull {
            recordingFailed(tr("The disk is full, so the recording stopped. Everything up to here is kept."))
        } else if let failure {
            recordingFailed(tr("The recording stopped early: \(failure.error.localizedDescription)"))
        } else {
            panel.send(.stopped(before ?? id))
        }
        if let voices {
            do { try library.save(voices, in: id) } catch { alert = tr("The meeting could not be saved: \(error.localizedDescription)") }
        }
        if let before { add([id], to: before) } else { arrived(id) }
    }

    // MARK: Joining

    /// Adds new recordings to the end of an old meeting, once nothing works on that one. What cannot be joined stays a meeting.
    func add(_ parts: [String], to id: String) {
        let busy = tasks[id]
        Task {
            await busy?.value
            if meeting(id) != nil, await join(parts + [id], into: id).value { return }
            for part in parts where meeting(part) != nil {
                if meeting(id) == nil { update(part) { $0.continues = nil } }
                arrived(part)
            }
        }
    }

    /// Puts meetings one after the other into one, after any join that runs. The result is whether it worked.
    @discardableResult
    func join(_ ids: [String], into target: String? = nil) -> Task<Bool, Never> {
        if let busy = ids.compactMap(meeting).first(where: { isBusy($0.id) }) {
            alert = tr("“\(busy.title)” is being recorded or processed. Join it when that is done.")
            return Task { false }
        }
        let previous = joinTask
        let task = Task {
            _ = await previous?.value
            guard let joined = await runJoin(ids, into: target) else {
                joining = nil
                ids.forEach(end)
                return false
            }
            // Its job has ended, so the minutes of the whole can start.
            arrived(joined)
            return true
        }
        joinTask = task
        for id in ids {
            tasks[id] = Task { await withTaskCancellationHandler { _ = await task.value } onCancel: { task.cancel() } }
            working.insert(id)
            jobs[id] = Job(stage: tr("Joining recordings"), fraction: nil)
        }
        return task
    }

    func isBusy(_ id: String) -> Bool { id == recordingID || jobs[id] != nil }

    func cancelJoin() { joinWork?.cancel() }

    /// The ID of the joined meeting, or nil when nothing changed.
    private func runJoin(_ ids: [String], into target: String?) async -> String? {
        // What was typed is on disk before it is copied.
        func flush() {
            NotificationCenter.default.post(name: .quorumSaves, object: nil)
            late.flush()
        }
        do {
            try Task.checkCancellation()
            flush()
            joining = Joining(ids: ids, fraction: 0)
            let library = library
            let progress: @Sendable (Double) -> Void = { [self] done in
                Task { @MainActor in
                    guard joining?.ids == ids, done > joining!.fraction else { return }
                    joining!.fraction = done
                    for id in ids { report(id, tr("Joining recordings"), done) }
                }
            }
            let work = Task.detached(priority: .userInitiated) {
                try library.prepareJoin(ids, into: target) { done in
                    try Task.checkCancellation()
                    progress(done)
                }
            }
            joinWork = work
            let draft = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, !work.isCancelled else {
                library.discard(draft)
                return nil
            }
            flush()
            // On the main thread, so that nothing can be written to a part between the last check and the swap.
            let left = try library.commit(draft)
            finish(draft, left: left)
            return draft.meeting.id
        } catch is CancellationError {
        } catch { alert = tr("The recordings could not be joined: \(error.localizedDescription)") }
        return nil
    }

    private func finish(_ draft: JoinDraft, left: [String]) {
        let kept = draft.meeting.id, gone = Set(draft.parts.map(\.id)).subtracting(left + [kept])
        joining = nil
        draft.parts.forEach { end($0.id) }
        if let id = player.meetingID, gone.contains(id) { player.close() }
        meetings.removeAll { gone.contains($0.id) || $0.id == kept }
        add(draft.meeting)
        for meeting in meetings { if let before = meeting.continues, gone.contains(before) { update(meeting.id) { $0.continues = kept } } }
        waiting.subtract(gone.union([kept]))
        for id in gone.union([kept]) { peakCache[id] = nil }
        // The parts are part of the joined meeting now, here and on the other devices.
        for part in gone { sync.deleted(part, joinedInto: kept) }
        record {
            $0.queue.removeAll { gone.contains($0.meeting) }
            for id in gone { $0.forget(id) }
        }
        notice { s in gone.forEach { s.forget($0) } }
        change { $0.follow(draft.speakers.filter { !left.contains($0.key) }, into: kept) }
        player.reload(draft.meeting, library: library)
        selection = kept
        let stayed = draft.parts.filter { left.contains($0.id) }.map(\.title)
        if !stayed.isEmpty { alert = tr("“\(stayed.joined(separator: "”, “"))” could not be moved to the Trash. It is still in the list.") }
    }

    /// A continuation that was not joined, because the app ended first: asked about once.
    func offerContinuation() {
        guard joinSheet == nil else { return }
        for part in meetings where part.state != .recording && !isBusy(part.id) {
            guard let before = meeting(part.continues) else { continue }
            joinSheet = .confirm(JoinRequest(ids: [before.id, part.id], into: before.id, isOffer: true))
            return
        }
    }

    /// The user wants the two apart.
    func keepSeparate(_ request: JoinRequest) {
        for id in request.ids where id != request.into {
            update(id) { $0.continues = nil }
            if let part = meeting(id), part.state == .recorded, library.transcripts(id).isEmpty { arrived(id) }
        }
        offerContinuation()
    }

    func addNote(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = recordingID, !text.isEmpty else { return }
        update(id) { $0.notes += ($0.notes.isEmpty ? "" : "\n") + "[\(clock(live.elapsed))] \(text)" }
    }

    // MARK: Browser extension

    /// Where the user finds the extension to add it to the browser.
    var extensionFolder: URL { library.root.appending(path: "Quorum for Google Meet") }

    /// Run at every start too: the app may have moved, and an update brings a newer extension.
    func installExtension() {
        do { try MeetHost.install(extensionTo: extensionFolder) } catch { alert = tr("The extension could not be prepared: \(error.localizedDescription)") }
    }

    // MARK: Calls

    private func callChanged(_ call: Call?) {
        // Joined after the recording began: the call still names the meeting.
        if let call, let id = recordingID {
            update(id) {
                $0.hadCall = true
                $0.app = $0.app ?? call.service
                if !$0.titleEdited, let title = call.title { $0.title = title }
            }
        }
        panel.send(.call(call, call.flatMap { settings.detectCalls ? settings.callRules[$0.service] : .never }))
    }

    // MARK: Processing

    /// Engines that can run now: on-device ones that are downloaded, services that have what they need.
    func isReady(engine id: String) -> Bool {
        guard let service = settings.cloud.first(where: { $0.id == id }) else { return models.isReady(id) }
        guard !service.model.isEmpty, service.endpoint != nil else { return false }
        return service.isLocal || !settings.nothingLeaves && (!service.needsKey || keys.has(id))
    }

    /// Whether the audio of a meeting goes to another machine with it.
    func leaves(engine id: String) -> Bool { settings.cloud.first { $0.id == id }?.isLocal == false }

    func isReady(writer: LLMProvider) -> Bool {
        guard !writer.model.isEmpty else { return false }
        if writer.isLocal { return writer.id != LLMProvider.local.id || localAI.has(writer.model) }
        return !settings.nothingLeaves && writer.endpoint != nil && (!writer.needsKey || keys.has(writer.id))
    }

    /// Ollama said that this model does not run on this Mac; Settings and the chooser say so from now on.
    func isHosted(_ provider: LLMProvider) {
        guard let i = settings.providers.firstIndex(where: { $0.id == provider.id }) else { return }
        settings.providers[i].hostedModel = provider.model
    }

    func engineName(_ id: String) -> String {
        LocalModel.all.first { $0.id == id }?.name ?? settings.cloud.first { $0.id == id }?.name ?? id
    }

    /// The speech models of the settings that can run now. Whoever downloaded one model means that one, also when another is the default.
    var readyEngines: [String] {
        let chosen = settings.engines.filter(isReady(engine:))
        return chosen.isEmpty ? LocalModel.all.filter { $0.role == .transcribe && models.isReady($0.id) }.prefix(1).map(\.id) : chosen
    }

    /// With the AIs of the settings; `engines` replaces theirs. What the user edited stays in use: nobody asked to replace it.
    func processWithDefaults(_ id: String, engines chosen: [String]? = nil, byItself: Bool = false) {
        let engines = chosen ?? readyEngines
        guard chosen != nil || !engines.isEmpty else {
            update(id) { $0.problems = [tr("No speech model is ready. Download one in Settings.")] }
            return
        }
        // Without a writer there is still a transcript to have.
        process(id, engines: engines, writers: readyWriters.map(\.id), keepingEdits: true, byItself: byItself)
    }

    /// The models rest while a recording or a call is on, which need the Mac more.
    private func holdModels() {
        Task { await ModelQueue.shared.pause(isRecording || detector?.call.map { $0.bundleID != allowedCall } ?? false) }
    }

    /// One meeting at a time: two speech models at once do not fit in 16 GB next to a call.
    func process(_ id: String, engines: [String], writers: [String], keepingEdits: Bool = false, byItself: Bool = false) {
        guard tasks[id] == nil, id != recordingID else { return }
        if !byItself {
            allowedCall = detector?.call?.bundleID
            holdModels()
        }
        waiting.remove(id)
        update(id) { $0.stopped = false }
        jobs[id] = Job(stage: tr("Waiting"), fraction: nil)
        let previous = lastTask
        let task = Task {
            await previous?.value
            // Whoever cancelled it while it waited has ended it, and another run of this meeting may be registered by now.
            guard !Task.isCancelled else { return }
            working.insert(id)
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: tr("Processing a meeting"))
            await Pipeline(model: self, id: id).run(engines: engines, writers: writers, keepingEdits: keepingEdits)
            ProcessInfo.processInfo.endActivity(activity)
            end(id)
        }
        tasks[id] = task
        lastTask = task
    }

    private func end(_ id: String) {
        jobs[id] = nil
        tasks[id] = nil
        working.remove(id)
        automatic.remove(id)
        sync.soon()
    }

    func cancelProcessing(_ id: String) {
        guard tasks[id] != nil else { return }
        if joining?.ids.contains(id) == true { return cancelJoin() }
        automatic.remove(id)
        update(id) { $0.stopped = true }
        if working.contains(id) { jobs[id] = Job(stage: tr("Stopping"), fraction: nil) }
        stopTask(id)
    }

    /// A job that still waits for its turn ends at once; a running one ends itself when its work has stopped.
    private func stopTask(_ id: String) {
        tasks[id]?.cancel()
        if !working.contains(id) { end(id) }
    }

    func report(_ id: String, _ stage: String, _ fraction: Double? = nil, isThinking: Bool = false) {
        if jobs[id] != nil, !(tasks[id]?.isCancelled ?? false) { jobs[id] = Job(stage: stage, fraction: fraction, isThinking: isThinking) }
    }

    // MARK: Sync

    /// A sync wrote into this meeting, or removed it.
    private func reload(_ id: String) {
        let before = meeting(id)
        guard let meeting = library.meeting(id) else {
            guard let i = meetings.firstIndex(where: { $0.id == id }) else { return }
            if player.meetingID == id { player.close() }
            late.drop(id)
            meetings.remove(at: i)
            alsoPicked.remove(id)
            waiting.remove(id)
            peakCache[id] = nil
            record {
                $0.queue.removeAll { $0.meeting == id }
                $0.forget(id)
            }
            notice { $0.forget(id) }
            if selection == id { selection = meetings.isEmpty ? nil : meetings[min(i, meetings.count - 1)].id }
            return
        }
        guard meeting != before else { return }
        if let i = meetings.firstIndex(where: { $0.id == id }) { meetings[i] = meeting } else { add(meeting) }
        arrived(synced: meeting, before: before)
    }

    /// The sound of a meeting was replaced, or some page shows what is no longer on disk.
    private func apply(_ report: Syncer.Report) {
        for id in report.resounded {
            peakCache[id] = nil
            if let meeting = meeting(id), !player.isPlaying { player.reload(meeting, library: library) }
        }
        synced += 1
    }

    /// What follows for a meeting that came, or changed, from another device. Apple Notes is fed from here, since an iPhone lets no app
    /// write into it, and only with minutes that just appeared; the other outputs are that device's business. What it transcribed is not
    /// worked on again by itself.
    private func arrived(synced meeting: Meeting, before: Meeting?) {
        let id = meeting.id
        if meeting.transcriptID != nil, before?.transcriptID == nil {
            waiting.remove(id)
            if meeting.state == .recorded { update(id) { $0.stopped = true } }
        } else if before == nil, meeting.state == .recorded {
            processByItself(id)
        }
        guard meeting.minutesID != nil, before?.minutesID == nil else { return }
        for output in settings.outputs where output.kind == "notes" && output.isDue(meeting, hasMinutes: true, askedForMinutes: false) {
            Task { try? await send(id, to: output.id) }
        }
    }

    /// The user types in this meeting: a sync leaves it alone for a moment.
    func typed(_ id: String) { typedAt[id] = .now }

    // MARK: quorum:// links

    /// `quorum://record`, `quorum://stop`, `quorum://process?id=last`, `quorum://open?id=…`, for Shortcuts and scripts.
    /// `process` also takes `engines` and `writers`, IDs separated by commas, instead of the ones switched on in Settings.
    func open(_ url: URL) {
        func found(_ id: String) -> String? { id == "last" ? meetings.first?.id : meeting(id)?.id }
        switch AppLink(url) {
        // Any app and any web page can open a link, so the card asks before the microphone starts or a recording ends.
        case .record: panel.send(.askRecord)
        case .stop: panel.send(.askStop)
        case .process(let query, nil, nil):
            if let id = found(query) { processWithDefaults(id, byItself: true) }
        case .process(let query, let engines, let writers):
            // While a question is open, another link must not change what the answer means.
            guard let id = found(query), linkRequest == nil else { return }
            let request = LinkRequest(id: id, engines: engines ?? [], writers: writers ?? [],
                                      services: settings.unasked(engines: engines ?? [], writers: writers ?? []))
            // With nothing leaving there is nothing to ask: the services are refused, the rest runs.
            guard settings.nothingLeaves || request.services.isEmpty else {
                linkRequest = request
                return showMainWindow()
            }
            follow(request)
        case .open(let query):
            selection = found(query)
            showMainWindow()
        case nil: break
        }
    }

    func follow(_ request: LinkRequest) {
        process(request.id, engines: request.engines, writers: request.writers, keepingEdits: true, byItself: true)
    }

    @ObservationIgnored var showMainWindow: () -> Void = {}

    #if DEBUG
        /// For the pictures of states that otherwise need a microphone or a model: a recording, a step of the work.
        func pretend(people new: [Person]) { people = new }

        func pretend(recording id: String?, job: Job? = nil) {
            recordingID = id
            if let id = id ?? selection { jobs[id] = job }
        }
    #endif

    func openSetup() {
        showMainWindow()
        showsSetup = true
    }
}

extension AppModel: Sender {}
