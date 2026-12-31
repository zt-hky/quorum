import Foundation

// Several recordings into one, one after the other: a merge, or more added to an old meeting. The result is built beside the meetings and
// swapped in with one step, and the originals go to the Trash only when it is complete and read back. A crash or a full disk on the way
// costs nothing: `finishJoins` cleans up at the next start.

/// A joined recording that is written, but not yet in place of its parts.
public struct JoinDraft: Sendable {
    public let meeting: Meeting
    /// As they were, in the order they are joined.
    public let parts: [Meeting]
    /// What each speaker of each part is called in the joined meeting, by meeting ID.
    public let speakers: [String: [String: String]]
    let folder: URL
    /// The files of the parts as they were read: a part that changed meanwhile is not thrown away.
    let seen: [String: [String: FileStamp]]
    /// Tells another copy of the app that this join is alive.
    let lock: FileHandle
}

struct FileStamp: Equatable, Sendable {
    var size: Int
    var changed: Date
}

struct Journal: Codable {
    var kept: String
    var parts: [String]
}

private struct Part {
    var meeting: Meeting
    /// Samples of each track, and of the longer one.
    var mic: Int, system: Int
    var frames: Int { max(mic, system) }
    /// Seconds into the joined recording where it begins.
    var offset = 0.0
    var transcripts: [Transcript]
    var chosen: Transcript?
    var minutes: [MinutesRun]
    var chosenMinutes: MinutesRun?
    var samples: [VoiceSample]
    var voices: VoiceLog?
}

private let tracks = ["mic", "system"]
private let marker = ".joined"

extension Library {
    private var joining: URL { root.appending(path: "joining") }

    /// The order in which meetings are joined: by when they were recorded, after `target` when they are added to it.
    public static func joinOrder(_ meetings: [Meeting], into target: String? = nil) -> [Meeting] {
        meetings.sorted { a, b in
            if (a.id == target) != (b.id == target) { return a.id == target }
            return (a.startedAt, a.id) < (b.startedAt, b.id)
        }
    }

    /// Writes the joined recording beside the meetings, without touching them. `target` is the meeting the others are added to; without
    /// one the oldest keeps its name and ID. Copies hours of sound, so not on the main thread. `progress` goes from 0 to 1 and may throw
    /// to stop.
    public func prepareJoin(_ ids: [String], into target: String? = nil, free: Int64? = nil,
                            progress: (Double) throws -> Void = { _ in }) throws -> JoinDraft {
        guard Set(ids).count == ids.count, ids.count > 1, target.map(ids.contains) ?? true else { throw ServiceError(tr("Choose at least two recordings to join.")) }
        var parts = try Self.joinOrder(ids.map(joinable), into: target).map(part)
        var total = 0
        for i in parts.indices {
            parts[i].offset = Double(total) / Double(sampleRate)
            total += parts[i].frames
        }

        // Both tracks of the result, plus the documents, plus what a recording keeps free.
        let needed = Int64(total) * 2 * Int64(tracks.count) + 20_000_000 + DiskRoom.reserve
        if let free = try free ?? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free < needed {
            func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(L10n.locale)) }
            throw ServiceError(tr("There is not enough free space to join these recordings: \(size(needed)) is needed and \(size(free)) is free."))
        }
        let seen = Dictionary(uniqueKeysWithValues: parts.map { ($0.meeting.id, stamps($0.meeting.id)) })

        let name = UUID().uuidString, folder = joining.appending(path: name)
        let staging = try Library(root: folder)
        do {
            // Not handed down to a program started meanwhile, which would keep it locked after this app has ended.
            let file = open(folder.appending(path: "lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
            guard file >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let lock = FileHandle(fileDescriptor: file, closeOnDealloc: true)
            flock(file, LOCK_EX | LOCK_NB)

            let base = parts[0].meeting.id
            try FileManager.default.createDirectory(at: staging.folder(base), withIntermediateDirectories: true)
            // First of all, so that a half-made result is never taken for a recording.
            try Data(name.utf8).write(to: staging.folder(base).appending(path: marker))

            try join(parts, into: staging, total: total, progress: progress)
            let speakers = Self.speakers(of: parts)
            var meeting = Self.meeting(of: parts, speakers: speakers)
            meeting.duration = Double(total) / Double(sampleRate)
            try documents(of: parts, speakers: speakers, into: staging, meeting: &meeting)
            try staging.save(meeting)
            try staging.check(base, frames: total)
            return JoinDraft(meeting: meeting, parts: parts.map(\.meeting), speakers: Dictionary(uniqueKeysWithValues: zip(parts.map(\.meeting.id), speakers)),
                             folder: folder, seen: seen, lock: lock)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    public func discard(_ draft: JoinDraft) { try? FileManager.default.removeItem(at: draft.folder) }

    /// Puts a joined recording in place and moves the originals to the Trash. Quick. Returns the parts that could not be moved there;
    /// they stay meetings.
    @discardableResult
    public func commit(_ draft: JoinDraft, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> [String] {
        let kept = draft.meeting.id, staged = Library(reading: draft.folder).folder(kept)
        do {
            for part in draft.parts {
                guard !isBeingRecorded(part.id), stamps(part.id) == draft.seen[part.id] else {
                    throw ServiceError(tr("“\(part.title)” changed while it was being joined. Nothing was lost; try again."))
                }
            }
            var journal = try swap(draft)
            let journalFile = draft.folder.appending(path: "join.json")
            var left: [String] = []
            for id in journal.parts {
                do {
                    try trash(folder(id))
                    for copy in [outboxFile(id), Self.mailFolder(id)] { try? FileManager.default.removeItem(at: copy) }
                } catch { left.append(id) }
            }
            // A part that stays is the user's from now on; no later start may take it.
            journal.parts.removeAll(where: left.contains)
            try? Self.write(journal, journalFile)
            if (try? trash(staged)) != nil {
                try? FileManager.default.removeItem(at: draft.folder)
                try? FileManager.default.removeItem(at: folder(kept).appending(path: marker))
            }
            return left
        } catch {
            discard(draft)
            throw error
        }
    }

    /// Notes what is to be done and puts the result where the kept meeting is, in one step: there is no moment without a meeting of that
    /// ID. The original is then where the result was built.
    @discardableResult
    func swap(_ draft: JoinDraft) throws -> Journal {
        let kept = draft.meeting.id
        let journal = Journal(kept: kept, parts: draft.parts.map(\.id).filter { $0 != kept })
        try Self.write(journal, draft.folder.appending(path: "join.json"))
        guard renamex_np(Library(reading: draft.folder).folder(kept).path, folder(kept).path, UInt32(RENAME_SWAP)) == 0 else {
            throw ServiceError(tr("The joined recording could not be put in place: \(String(cString: strerror(errno)))"))
        }
        return journal
    }

    /// Ends what a crash interrupted. A result that never got in place is removed; originals of one that did go to the Trash.
    public func finishJoins(trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        let manager = FileManager.default
        for folder in (try? manager.contentsOfDirectory(at: joining, includingPropertiesForKeys: nil)) ?? [] {
            if let lock = try? FileHandle(forReadingFrom: folder.appending(path: "lock")), flock(lock.fileDescriptor, LOCK_EX | LOCK_NB) != 0 { continue }
            let name = folder.lastPathComponent
            func isResult(_ meeting: URL) -> Bool { (try? Data(contentsOf: meeting.appending(path: marker))) == Data(name.utf8) }
            var done = true
            func move(_ url: URL) { if manager.fileExists(atPath: url.path), (try? trash(url)) == nil { done = false } }
            let journal = try? Self.read(Journal.self, folder.appending(path: "join.json"))
            if let journal, isResult(self.folder(journal.kept)) { journal.parts.forEach { move(self.folder($0)) } }
            // What stands where the result was built is the result, still marked, or the original it was swapped for.
            for staged in (try? manager.contentsOfDirectory(at: folder.appending(path: "meetings"), includingPropertiesForKeys: nil)) ?? [] where !isResult(staged) {
                move(staged)
            }
            guard done else { continue }
            try? manager.removeItem(at: folder)
            if let journal, isResult(self.folder(journal.kept)) { try? manager.removeItem(at: self.folder(journal.kept).appending(path: marker)) }
        }
    }

    // MARK: Reading

    private func joinable(_ id: String) throws -> Meeting {
        guard var meeting = try? Self.read(Meeting.self, folder(id).appending(path: "meeting.json")) else {
            throw ServiceError(tr("“\(self.meeting(id)?.title ?? id)” cannot be read, so it was not joined."))
        }
        meeting.id = id
        guard meeting.state != .recording, !isBeingRecorded(id) else { throw ServiceError(tr("“\(meeting.title)” is still being recorded.")) }
        return meeting
    }

    private func part(_ meeting: Meeting) throws -> Part {
        let id = meeting.id
        // From the size, not the header, which a crash leaves behind.
        func frames(_ track: String) throws -> Int {
            let url = audio(id, track)
            guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
            return max(0, (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize! - Wav.headerSize) / 2)
        }
        let transcripts = transcripts(id), minutes = minutes(id)
        let part = try Part(meeting: meeting, mic: frames("mic"), system: frames("system"),
                            transcripts: transcripts, chosen: transcripts.first { $0.id == meeting.transcriptID } ?? transcripts.first,
                            minutes: minutes, chosenMinutes: minutes.first { $0.id == meeting.minutesID } ?? minutes.first,
                            samples: samples(id), voices: voices(id))
        guard part.frames > 0 else { throw ServiceError(tr("“\(meeting.title)” has no sound to join.")) }
        return part
    }

    private func stamps(_ id: String) -> [String: FileStamp] {
        let base = folder(id).path
        var out: [String: FileStamp] = [:]
        for file in (try? FileManager.default.subpathsOfDirectory(atPath: base)) ?? [] where !(file as NSString).lastPathComponent.hasPrefix(".") {
            guard let a = try? FileManager.default.attributesOfItem(atPath: "\(base)/\(file)"), a[.type] as? FileAttributeType == .typeRegular else { continue }
            out[file] = FileStamp(size: a[.size] as? Int ?? 0, changed: a[.modificationDate] as? Date ?? .distantPast)
        }
        return out
    }

    // MARK: Sound

    /// Each track a minute at a time. A missing or shorter one is filled with silence, so that both stay aligned.
    private func join(_ parts: [Part], into staging: Library, total: Int, progress: (Double) throws -> Void) throws {
        let id = parts[0].meeting.id, step = sampleRate * 60
        var copied = 0
        for track in tracks {
            let writer = try TrackWriter(url: staging.audio(id, track), start: 0)
            var end = 0
            for part in parts {
                let frames = track == "mic" ? part.mic : part.system
                if frames > 0 {
                    let file = try FileHandle(forReadingFrom: audio(part.meeting.id, track))
                    defer { try? file.close() }
                    try file.seek(toOffset: UInt64(Wav.headerSize))
                    var left = frames
                    while left > 0 {
                        guard let data = try file.read(upToCount: min(left, step) * 2), data.count >= 2 else {
                            throw ServiceError(tr("“\(part.meeting.title)” changed while it was being joined. Nothing was lost; try again."))
                        }
                        let samples = data.withUnsafeBytes { raw in (0..<data.count / 2).map { raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self) } }
                        try writer.append(samples, at: Double(writer.frames) / Double(sampleRate))
                        left -= samples.count
                        copied += samples.count
                        try progress(Double(copied) / Double(total * tracks.count))
                    }
                }
                end += part.frames
                try writer.pad(to: end)
            }
            writer.finish(frames: total)
            try writer.peaks.write(to: staging.peaks(id, track))
        }
    }

    /// Reads the result back before anything is given up for it.
    private func check(_ id: String, frames: Int) throws {
        let wrong = ServiceError(tr("The joined recording could not be checked. The recordings are as they were."))
        for track in tracks {
            let file = try FileHandle(forUpdating: audio(id, track))
            defer { try? file.close() }
            guard try file.read(upToCount: Wav.headerSize) == Wav.header(frames: frames), try file.seekToEnd() == UInt64(Wav.headerSize + frames * 2) else { throw wrong }
            try file.synchronize()
        }
        guard (try? Self.read(Meeting.self, folder(id).appending(path: "meeting.json"))) != nil else { throw wrong }
    }

    // MARK: Speakers

    /// The user of this Mac stays "me". The others of later parts get free numbers, except those who are somebody heard before: the same
    /// name, or voices alike by the rule that joins two voices of one recording.
    private static func speakers(of parts: [Part]) -> [[String: String]] {
        var names: [String: String] = [:], voices: [String: VoiceSample] = [:], used: Set<String> = []
        var out: [[String: String]] = []
        func number(_ speaker: String) -> Int? { speaker.hasPrefix("s") ? Int(speaker.dropFirst()) : nil }
        for (i, part) in parts.enumerated() {
            let m = part.meeting
            var mine = Set(part.transcripts.flatMap { $0.turns.map(\.speaker) })
            mine.formUnion(m.speakerNames.keys)
            mine.formUnion(m.suggested.keys)
            mine.formUnion(m.recognised.union(m.merged).union(m.onMic))
            mine.formUnion(part.samples.map(\.speaker))
            var map: [String: String] = [:], taken: Set<String> = []
            for speaker in mine.sorted(by: { (number($0) ?? 0, $0) < (number($1) ?? 0, $1) }) {
                let name = m.speakerNames[speaker].flatMap { $0.isEmpty ? nil : $0 }
                let sample = part.samples.first { $0.speaker == speaker }
                var new = speaker
                if i > 0, number(speaker) != nil {
                    let free = used.subtracting(taken).filter { number($0) != nil }.sorted { number($0)! < number($1)! }
                    func isNamed(_ other: String) -> Bool { name != nil && names[other]?.compare(name!, options: .caseInsensitive) == .orderedSame }
                    func likeness(_ other: String) -> Float {
                        guard let sample, sample.isOneVoice, let known = voices[other], known.isOneVoice,
                              name == nil || names[other] == nil else { return 0 }
                        return Voiceprint.likeness(sample.vector, known.vector)
                    }
                    let alike = free.map { ($0, likeness($0)) }.filter { $0.1 >= Voiceprint.same }.max { $0.1 < $1.1 }?.0
                    new = free.first(where: isNamed) ?? alike ?? Speaker.remote((used.compactMap(number).max() ?? 0) + 1)
                }
                map[speaker] = new
                taken.insert(new)
                used.insert(new)
                if let name, names[new] == nil { names[new] = name }
                if let sample, voices[new] == nil { voices[new] = sample }
            }
            out.append(map)
        }
        return out
    }

    // MARK: Details

    private static func meeting(of parts: [Part], speakers: [[String: String]]) -> Meeting {
        var m = parts[0].meeting
        let ids = Set(parts.map(\.meeting.id))
        var named: Set<String> = [], typed: Set<String> = []
        (m.speakerNames, m.recognised, m.suggested, m.merged, m.onMic, m.gaps) = ([:], [], [:], [], [], [])
        var notes: [String] = []
        for (part, map) in zip(parts, speakers) {
            let p = part.meeting
            func new(_ speaker: String) -> String { map[speaker] ?? speaker }
            for (speaker, name) in p.speakerNames where !name.isEmpty {
                let speaker2 = new(speaker)
                if m.speakerNames[speaker2] == nil { m.speakerNames[speaker2] = name }
                if p.recognised.contains(speaker) { named.insert(speaker2) } else { typed.insert(speaker2) }
            }
            for (speaker, person) in p.suggested where m.suggested[new(speaker)] == nil { m.suggested[new(speaker)] = person }
            m.refused.formUnion(p.refused)
            m.merged.formUnion(p.merged.map(new))
            m.onMic.formUnion(p.onMic.map(new))
            m.gaps += p.gaps.map { Gap($0.reason, at: $0.at + part.offset, seconds: $0.seconds) }
            if !p.notes.isEmpty { notes.append(shift(notes: p.notes, by: part.offset)) }
        }
        // A name the user wrote in any part is the user's.
        m.recognised = named.subtracting(typed)
        m.suggested = m.suggested.filter { m.speakerNames[$0.key] == nil }
        m.notes = notes.joined(separator: "\n")
        let calls = parts.compactMap(\.meeting.hadCall)
        m.hadCall = calls.isEmpty ? nil : calls.contains(true)
        m.app = m.app ?? parts.lazy.compactMap(\.meeting.app).first
        m.kind = m.kind ?? parts.lazy.compactMap(\.meeting.kind).first
        m.continues = m.continues.flatMap { ids.contains($0) ? nil : $0 }
        // What was written covers parts only, so new results take over.
        (m.state, m.transcriptID, m.minutesID, m.transcriptPicked, m.minutesPicked) = (.recorded, nil, nil, false, false)
        (m.problems, m.stopped) = ([], false)
        return m
    }

    /// `[05:12]` and `[1:05:12]` anywhere in the notes.
    static func shift(notes: String, by offset: Double) -> String {
        guard offset > 0 else { return notes }
        return notes.replacing(#/\[(?:\d+:)?\d{1,2}:\d{2}\]/#) { match in
            "[\(clock(seconds(ofClock: String(match.output))! + offset))]"
        }
    }

    // MARK: Transcripts, minutes and voices

    private func documents(of parts: [Part], speakers: [[String: String]], into staging: Library, meeting: inout Meeting) throws {
        let id = meeting.id
        func moved(_ t: Transcript, _ i: Int) -> Transcript {
            var t = t
            let offset = parts[i].offset
            for k in t.turns.indices {
                t.turns[k].speaker = speakers[i][t.turns[k].speaker] ?? t.turns[k].speaker
                t.turns[k].t0 += offset
                t.turns[k].t1 += offset
                t.turns[k].starts = t.turns[k].starts.map { $0 + offset }
            }
            return t
        }
        func moved(_ run: MinutesRun, _ i: Int) -> MinutesRun {
            var run = run
            let offset = parts[i].offset
            func point(_ p: Minutes.Point) -> Minutes.Point { Minutes.Point(p.text, t: p.t.map { $0 + offset }) }
            for k in run.minutes.topics.indices { run.minutes.topics[k].points = run.minutes.topics[k].points.map(point) }
            run.minutes.decisions = run.minutes.decisions.map(point)
            run.minutes.questions = run.minutes.questions.map(point)
            for k in run.minutes.actions.indices { run.minutes.actions[k].t = run.minutes.actions[k].t.map { $0 + offset } }
            return run
        }
        var versions: [String: Int] = [:]
        func next(_ maker: String) -> Int {
            versions[maker, default: 0] += 1
            return versions[maker]!
        }

        // The transcripts in use, one after the other.
        let isWhole = parts.allSatisfy { $0.chosen != nil }
        var joined: Transcript?
        let chosen = parts.indices.compactMap { i in parts[i].chosen.map { moved($0, i) } }
        if let first = chosen.first {
            var turns = chosen.flatMap(\.turns)
            for k in turns.indices { turns[k].id = k }
            var t = Transcript(engineID: first.engineID, engineName: first.engineName, seconds: chosen.reduce(0) { $0 + $1.seconds }, turns: turns)
            t.edited = chosen.contains(where: \.edited)
            // Of an incomplete one only what is the user's stays, as an earlier version; the whole is transcribed again, and the speakers of
            // that run take their numbers from this one.
            if isWhole {
                meeting.transcriptID = t.id
                joined = t
            } else if t.edited || !meeting.speakerNames.isEmpty {
                t.version = next(t.engineID)
                joined = t
            }
            if let joined { try staging.save(joined, in: id) }
        }
        // What the user edited and is not in that one goes along as a version of its own.
        for (i, part) in parts.enumerated() {
            for t in part.transcripts where t.isEdited && (joined == nil || t.id != part.chosen?.id) {
                var t = moved(t, i)
                t.version = next(t.engineID)
                try staging.save(t, in: id)
            }
        }

        // The minutes in use, one after the other, to read until new ones are written over the whole.
        let runs = parts.indices.compactMap { i in parts[i].chosenMinutes.map { moved($0, i) } }
        versions = [:]
        if var whole = runs.first {
            for run in runs.dropFirst() {
                if !run.minutes.summary.isEmpty { whole.minutes.summary += (whole.minutes.summary.isEmpty ? "" : "\n\n") + run.minutes.summary }
                whole.minutes.topics += run.minutes.topics
                whole.minutes.decisions += run.minutes.decisions
                whole.minutes.actions += run.minutes.actions
                whole.minutes.questions += run.minutes.questions
                whole.terms = (whole.terms ?? []) + (run.terms ?? []).filter { term in !(whole.terms ?? []).contains { $0.id == term.id } }
            }
            var combined = MinutesRun(providerID: whole.providerID, name: whole.name, transcriptID: joined?.id ?? whole.transcriptID,
                                      // The first of the list, which is shown while none is chosen.
                                      createdAt: parts.flatMap(\.minutes).map(\.createdAt).min()!.addingTimeInterval(-1),
                                      seconds: runs.reduce(0) { $0 + $1.seconds }, inputTokens: nil, outputTokens: nil, minutes: whole.minutes)
            combined.terms = whole.terms
            combined.edited = runs.contains(where: \.isEdited)
            try staging.save(combined, in: id)
        }
        for (i, part) in parts.enumerated() {
            for run in part.minutes where run.isEdited && run.id != part.chosenMinutes?.id {
                var run = moved(run, i)
                run.version = next(run.providerID)
                try staging.save(run, in: id)
            }
        }

        var samples: [VoiceSample] = []
        for (part, map) in zip(parts, speakers) {
            for var sample in part.samples {
                (sample.meeting, sample.speaker) = (id, map[sample.speaker] ?? sample.speaker)
                if samples.contains(where: { $0.speaker == sample.speaker }) {
                    // Weighed together with what this person said before.
                    let (speaker, apart) = (sample.speaker, "+")
                    sample.speaker = apart
                    samples.append(sample)
                    samples.merge(apart, into: speaker)
                } else {
                    samples.append(sample)
                }
            }
        }
        if !samples.isEmpty { try staging.save(samples, in: id) }

        let logs = parts.compactMap { part in part.voices.map { (log: $0, offset: part.offset) } }
        if !logs.isEmpty {
            var whole = VoiceLog()
            whole.me = logs.lazy.compactMap(\.log.me).first
            for (log, offset) in logs {
                func name(_ name: String) -> String { name == log.me ? whole.me ?? name : name }
                whole.spans += log.spans.map { NamedSpan(name($0.name), $0.t0 + offset, $0.t1 + offset) }
                whole.people.formUnion(log.people.map(name))
            }
            if let me = whole.me { whole.people.remove(me) }
            try staging.save(whole, in: id)
        }
    }
}

extension [Person] {
    /// The remembered voices of meetings that were joined now belong to the speakers of the joined one.
    public mutating func follow(_ speakers: [String: [String: String]], into meeting: String) {
        for i in indices {
            var samples: [VoiceSample] = []
            for var sample in self[i].samples {
                if let map = speakers[sample.meeting] { (sample.meeting, sample.speaker) = (meeting, map[sample.speaker] ?? sample.speaker) }
                if let k = samples.firstIndex(where: { $0.meeting == sample.meeting && $0.speaker == sample.speaker }) {
                    if sample.seconds > samples[k].seconds { samples[k] = sample }
                } else {
                    samples.append(sample)
                }
            }
            self[i].samples = samples
        }
    }
}
