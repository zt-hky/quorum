import Foundation
import QuorumCore

/// One meeting from audio to minutes: find speech, tell speakers apart, transcribe with every engine, write minutes with every
/// model, then send to the automatic outputs. A failing engine is reported and the others go on.
@MainActor
struct Pipeline {
    let model: AppModel
    let id: String

    private struct Track: Sendable { var audio: [Int16], map: SpeechMap }
    private struct Audio: Sendable { var mic: Track, system: Track }

    /// With `keepingEdits`, a transcript or minutes the user edited stay in use beside the new ones.
    func run(engines: [String], writers: [String], keepingEdits: Bool) async {
        model.update(id) { $0.problems = [] }
        do {
            if !engines.isEmpty {
                try await transcribe(engines, keepingEdits)
                if model.meeting(id)?.transcriptID != nil { model.announce(id, .transcribed) }
            }
            if !writers.isEmpty { try await write(writers, keepingEdits) }
            model.update(id) { if $0.transcriptID != nil { $0.state = .processed } }
            let hasMinutes = !model.library.minutes(id).isEmpty
            for output in model.settings.outputs {
                guard let meeting = model.meeting(id), output.isDue(meeting, hasMinutes: hasMinutes, askedForMinutes: !writers.isEmpty),
                      !(model.settings.nothingLeaves && output.mayLeaveThisMac) else { continue }
                try Task.checkCancellation()
                model.report(id, tr("Sending to \(output.name)"))
                await attempt(output.name) { try await model.send(id, to: output.id) }
            }
        } catch is CancellationError {
        } catch {
            problem(error.localizedDescription)
        }
    }

    private func problem(_ text: String) { model.update(id) { $0.problems.append(text) } }

    /// Runs one engine or output; only cancelling stops the rest.
    private func attempt(_ name: String, _ work: () async throws -> Void) async {
        do { try await work() } catch {
            if !Task.isCancelled { problem("\(name): \(error.localizedDescription)") }
        }
    }

    /// Work with a model on this Mac, which waits while a call or a recording is on.
    private func onMac<T: Sendable>(_ stage: String, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        model.report(id, stage, isThinking: true)
        let model = model, id = id
        return try await ModelQueue.shared.run(waiting: { held in
            Task { @MainActor in model.report(id, held ? tr("Paused until your call ends") : stage, isThinking: !held) }
        }, work)
    }

    // MARK: Speech to text

    private func transcribe(_ engines: [String], _ keepingEdits: Bool) async throws {
        let library = model.library, id = id
        let audio = try await onMac(tr("Looking for speech")) {
            try await LocalSpeech.stoppable { token -> Audio in
                func load(_ track: String) throws -> Track {
                    let samples = try Wav.read(library.audio(id, track))
                    let map = try LocalSpeech.speech(in: samples, token: token)
                    return Track(audio: map.render(samples), map: map)
                }
                return Audio(mic: try load("mic"), system: try load("system"))
            }
        }
        guard audio.mic.map.count + audio.system.map.count > 0 else { throw ServiceError(tr("No speech was found in this recording.")) }

        let mode = model.meeting(id)?.listening(callTrackIsSilent: audio.system.map.count == 0) ?? .room
        // By track: who is on the Mac's, and who is at the microphone. Nobody at the microphone means the user alone.
        var theirs = mode == .room ? [] : await tellApart(audio.system)
        var mine = mode == .call ? [] : await tellApart(audio.mic)

        let earlier = model.meeting(id), all = library.transcripts(id)
        // After a join of parts of which not all were transcribed nothing is in use, and the newest one holds the speakers' numbers.
        let before = all.first { $0.id == earlier?.transcriptID } ?? all.last
        model.update(id) { m in
            // What an earlier run guessed is guessed anew; what the user wrote stays.
            for speaker in m.recognised { m.speakerNames[speaker] = nil }
            (m.recognised, m.suggested) = ([], [:])
        }
        var names: [String: String] = [:], me: String?
        if mode != .room, let log = library.voices(id) {
            model.notice { $0.meet(Array(log.people) + [log.me].compactMap(\.self), spoke: Set(log.spans.map(\.name)), in: id) }
            (theirs, names) = Voices.name(theirs, from: log)
            me = log.me
        }
        switch mode {
        case .room: if Set(mine.map(\.speaker)).count < 2 { mine = [] }
        case .both: mine = Voices.atMicrophone(mine, besides: spans(audio.system.map), after: theirs)
        case .call: break
        }
        if let before {
            var all = theirs + mine
            let numbers = Voices.numbers(all, like: before.turns, merged: earlier?.merged ?? [])
            for i in all.indices { all[i].speaker = numbers[all[i].speaker]! }
            (theirs, mine) = (Array(all[..<theirs.count]), Array(all[theirs.count...]))
            names = Dictionary(names.compactMap { key, name in numbers.first { Speaker.remote($0.key) == key }.map { (Speaker.remote($0.value), name) } }) { a, _ in a }
        }
        model.update(id) { m in
            for (speaker, name) in names { m.speakerNames[speaker] = m.speakerNames[speaker] ?? name }
            if let me { m.speakerNames[Speaker.me] = m.speakerNames[Speaker.me] ?? me }
        }

        await attempt(tr("Voices")) { (theirs, mine) = try await listen(audio, theirs, mine, mode: mode) }
        model.update(id) { $0.onMic = mine.isEmpty ? [Speaker.me] : Set(mine.map { Speaker.remote($0.speaker) }) }

        var first: String?
        let keywords = model.settings.keywords, listened = model.listenedFor
        let fixer = KeywordFixer(listened, refused: model.suggestions.refusals, isWord: Terms.dictionary(model.settings.languages))
        let current = model.meeting(id)?.transcriptID
        let keepingEdits = keepingEdits && library.transcripts(id).contains { $0.id == current && $0.isEdited }
        let micSpeakers = mine, systemSpeakers = theirs
        for engine in engines {
            try Task.checkCancellation()
            let name = model.engineName(engine)
            await attempt(name) {
                let clock = ContinuousClock(), start = clock.now
                let heard = try await words(engine, name, [audio.mic, audio.system])
                let (turns, said, found) = try await offMain {
                    var found: [KeywordFixer.Sounded] = []
                    let mic = fixer.fix(heard.words[0], found: &found), system = fixer.fix(heard.words[1], found: &found)
                    let turns = Turns.build(mic: mic, system: system, micSpeakers: micSpeakers, systemSpeakers: systemSpeakers)
                    let transcript = Transcript(engineID: engine, engineName: name, seconds: 0, turns: turns)
                    return (turns, keywords.mentions(in: transcript).map(\.text), found)
                }
                guard !turns.isEmpty else { throw ServiceError(tr("No words were recognised.")) }
                if let speech = heard.onMac { model.models.ran(engine, audio: Double(audio.mic.map.count + audio.system.map.count) / Double(sampleRate), in: speech) }
                let kept = try library.add(Transcript(engineID: engine, engineName: name, seconds: heard.onMac ?? start.duration(to: clock.now) / .seconds(1), turns: turns), in: id)
                model.update(id) { m in
                    if first == nil || m.uses(transcriptBy: engine) { m.use(transcript: engine, kept: kept, keepingEdits: keepingEdits) }
                }
                first = first ?? engine
                model.noticeKeywords(said: said, found: found, in: id)
            }
        }
        try Task.checkCancellation()
    }

    private func spans(_ map: SpeechMap) -> [SpeakerSpan] {
        map.pieces.map { SpeakerSpan(speaker: 1, t0: Double($0.source) / Double(sampleRate), t1: Double($0.source + $0.count) / Double(sampleRate)) }
    }

    /// Who speaks when on one track; nobody without the model, and after a failure that is reported.
    private func tellApart(_ track: Track) async -> [SpeakerSpan] {
        guard track.map.count > 0, let diarizer = await model.models.settled(.speakers) else { return [] }
        let file = model.models.path(diarizer)
        var spans: [SpeakerSpan] = []
        await attempt(tr("Telling speakers apart")) {
            spans = try await onMac(tr("Telling speakers apart")) {
                track.map.original(try await LocalSpeech.stoppable { try LocalSpeech.diarize(track.audio, model: file, token: $0) })
            }
        }
        return spans
    }

    /// Keeps what every voice sounds like, joins voices that are one person, and names the ones the user named in earlier meetings.
    private func listen(_ audio: Audio, _ theirs: [SpeakerSpan], _ mine: [SpeakerSpan], mode: Meeting.Listening) async throws -> ([SpeakerSpan], [SpeakerSpan]) {
        guard model.settings.recogniseVoices else { return (theirs, mine) }
        let library = model.library, id = id
        let macSpeech = spans(audio.system.map), micSpeech = spans(audio.mic.map)
        let heard = try await onMac(tr("Voices")) { try await offMain { () -> (mic: [VoiceSample], system: [VoiceSample]) in
            func named(_ list: [Int: [SpeakerSpan]]) -> [String: [SpeakerSpan]] { Dictionary(uniqueKeysWithValues: list.map { (Speaker.remote($0), $1) }) }
            let voices = try VoiceprintModel()
            func hear(_ spans: [String: [SpeakerSpan]], _ track: String) throws -> [VoiceSample] {
                try voices.samples(of: spans, in: Wav.read(library.audio(id, track)), meeting: id)
            }
            // Without headphones the microphone hears the Mac too, so voices are taken where it is quiet.
            let atMic = mine.isEmpty ? [Speaker.me: Voiceprint.alone(micSpeech, besides: macSpeech.map { SpeakerSpan(speaker: 0, t0: $0.t0, t1: $0.t1) })[1] ?? []]
                : named(Voiceprint.alone(mine, besides: macSpeech))
            let onMac = mode == .room ? [:] : named(Voiceprint.alone(theirs.isEmpty ? macSpeech : theirs))
            return (try hear(atMic, "mic"), try hear(onMac, "system"))
        } }
        var samples = heard.mic + heard.system
        // Two names from the call are two people, however alike they sound. The microphone and the Mac's track are never one voice.
        let names = model.meeting(id)?.speakerNames ?? [:]
        let same = [heard.mic.filter { $0.speaker != Speaker.me }, heard.system].reduce(into: [String: String]()) { all, track in
            all.merge(track.split().filter { names[$0.key] == nil || names[$0.value] == nil || names[$0.key] == names[$0.value] }) { a, _ in a }
        }
        for (speaker, other) in same { samples.merge(speaker, into: other) }
        try library.save(samples, in: id)
        model.meet(samples, in: id, isCall: mode == .call)
        func joined(_ spans: [SpeakerSpan]) -> [SpeakerSpan] {
            spans.map { span in
                guard let other = same[Speaker.remote(span.speaker)], let number = Int(other.dropFirst()) else { return span }
                return SpeakerSpan(speaker: number, t0: span.t0, t1: span.t1)
            }
        }
        return (joined(theirs), joined(mine))
    }

    /// The words of each track; `onMac` is how many seconds a model on this Mac took.
    private func words(_ engine: String, _ name: String, _ tracks: [Track]) async throws -> (words: [[SpokenWord]], onMac: Double?) {
        let settings = model.settings, id = id, model = model, vocabulary = model.listenedFor.map(\.text)
        let report: @Sendable (Double) -> Void = { done in Task { @MainActor in model.report(id, tr("\(name) is transcribing"), done, isThinking: true) } }
        report(0)
        if let local = LocalModel.all.first(where: { $0.id == engine }) {
            let file = model.models.path(local)
            return try await onMac(tr("\(name) is transcribing")) {
                // Without the time it waited for a call to end.
                let clock = ContinuousClock(), start = clock.now
                let words = try await LocalSpeech.stoppable { token in
                    try LocalSpeech.transcribe(tracks.map { ($0.audio, $0.map) }, model: file, byPhrase: local.byPhrase, languages: settings.languages,
                                               vocabulary: vocabulary, token: token, progress: report)
                }
                return (words, start.duration(to: clock.now) / .seconds(1))
            }
        }
        guard let cloud = settings.cloud.first(where: { $0.id == engine }) else { throw ServiceError(tr("This model is no longer in Settings.")) }
        let key = try Keychain.key(cloud.id, at: cloud.keyPlace, settings), client = CloudTranscriber(http: HTTP(meeting: id), uploads: model.uploads)
        let total = Double(max(tracks.reduce(0) { $0 + $1.audio.count }, 1))
        var done = 0, out: [[SpokenWord]] = []
        for track in tracks {
            var words: [SpokenWord] = []
            // Ten minutes of FLAC stay far below the 25 MB most services accept.
            for part in track.map.parts(of: track.audio, seconds: 600) {
                let flac = try await offMain { try Flac.encode(track.audio[part]) }
                let offset = Double(part.lowerBound) / Double(sampleRate)
                let heard = try await client.transcribe(cloud, key: key, flac: flac, duration: Double(part.count) / Double(sampleRate),
                                                        languages: settings.languages, vocabulary: vocabulary)
                words += track.map.original(heard.map { SpokenWord($0.text, $0.t0 + offset, $0.t1 + offset) })
                done += part.count
                report(Double(done) / total)
            }
            out.append(words)
        }
        return (out, nil)
    }

    // MARK: Minutes

    private func write(_ writers: [String], _ keepingEdits: Bool) async throws {
        let library = model.library, id = id, model = model
        guard let meeting = model.meeting(id), let transcript = library.transcripts(id).first(where: { $0.id == meeting.transcriptID }) else { return }
        let settings = model.settings, client = LLMClient(http: HTTP(meeting: id))
        let keepingEdits = keepingEdits && library.minutes(id).contains { $0.id == meeting.minutesID && $0.isEdited }
        let brief = MinutesWriter.Brief(language: settings.minutesLanguage, instructions: settings.minutesInstructions, keywords: model.listenedFor,
                                        kind: meeting.kind ?? settings.minutesKind, prompt: settings.minutesPrompt)
        var first: MinutesRun?
        for provider in settings.providers where writers.contains(provider.id) {
            try Task.checkCancellation()
            let stage = tr("\(provider.writerName) is writing the minutes")
            model.report(id, stage, isThinking: true)
            await attempt(provider.name) {
                let key = provider.kind == .ollama ? "" : try Keychain.key(provider.id, at: provider.keyPlace, model.settings)
                let work: @Sendable () async throws -> MinutesRun = {
                    let tunnel = provider.sshHost.isEmpty ? nil : try await Tunnel(to: provider.baseURL, via: provider.sshHost)
                    let server = provider.kind == .ollama ? try await OllamaServer.start(for: provider) : nil
                    defer { withExtendedLifetime((tunnel, server)) {} }
                    do { try await client.checkStays(provider) } catch let hosted as LLMClient.Hosted {
                        await model.isHosted(provider)
                        throw hosted
                    }
                    return try await client.writeMinutes(provider, key: key,
                                                         baseURL: tunnel?.baseURL, transcript: transcript, meeting: meeting, brief: brief)
                }
                let run = provider.isLocal ? try await onMac(stage, work) : try await work()
                // What is being typed into the minutes that this run replaces goes to disk first, to be kept as a version.
                NotificationCenter.default.post(name: .quorumSaves, object: nil)
                let kept = try library.add(run, in: id)
                model.notice { $0.read(run.terms ?? [], in: transcript, of: id, languages: settings.languages) }
                model.update(id) { m in
                    if first == nil || m.uses(minutesBy: run.id) { m.use(minutes: run.id, kept: kept, keepingEdits: keepingEdits) }
                }
                first = first ?? run
            }
        }
        guard let first else { return }
        model.update(id) { m in
            if !m.titleEdited, !first.minutes.title.isEmpty { m.title = first.minutes.title }
        }
    }
}
