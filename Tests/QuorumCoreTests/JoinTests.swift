import Foundation
import Testing
@testable import QuorumCore

private let start = Date(timeIntervalSince1970: 1_800_000_000)

/// A recording with a steady tone of `level` on each side; a side with no seconds has no file.
private func record(_ library: Library, _ title: String, at minutes: Double = 0, mic: Double = 1, system: Double = 1, level: Int16 = 100,
                    change: (inout Meeting) -> Void = { _ in }) throws -> Meeting {
    var m = try library.create(title: title, app: nil, at: start.addingTimeInterval(minutes * 60))
    for (track, seconds, value) in [("mic", mic, level), ("system", system, level + 1)] where seconds > 0 {
        try Wav.write([Int16](repeating: value, count: Int(seconds * Double(sampleRate))), to: library.audio(m.id, track))
    }
    m.duration = max(mic, system)
    m.state = .recorded
    change(&m)
    try library.save(m)
    return m
}

private func turn(_ speaker: String, _ text: String, at t: Double) -> Turn {
    Turn(speaker: speaker, words: text.split(separator: " ").enumerated().map { SpokenWord(String($1), t + Double($0) * 0.1, t + Double($0) * 0.1 + 0.1) })
}

private func transcript(_ turns: [Turn], edited: Bool = false, engine: String = "cohere-2") -> Transcript {
    var t = Transcript(engineID: engine, engineName: "Cohere", seconds: 1, turns: turns)
    for i in t.turns.indices { t.turns[i].id = i }
    t.edited = edited
    return t
}

private func minutes(_ summary: String, at t: Double) -> MinutesRun {
    MinutesRun(providerID: "ollama", name: "Ollama", transcriptID: "cohere-2", seconds: 1, inputTokens: nil, outputTokens: nil,
               minutes: Minutes(title: summary, summary: summary, topics: [.init(title: "T", points: [.init("p", t: t)])], decisions: [.init("d", t: t)],
                                actions: [.init(task: "a", t: t)], questions: [.init("q", t: t)]))
}

/// Every file of the meetings, to see that nothing was touched.
private func contents(_ library: Library) throws -> [String: Data] {
    var out: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: library.meetings.path) {
        if let data = FileManager.default.contents(atPath: library.meetings.appending(path: path).path) { out[path] = data }
    }
    return out
}

/// Stands in for the Trash, which tests must not fill.
private struct Bin {
    let url = FileManager.default.temporaryDirectory.appending(path: "quorum-bin-\(UUID().uuidString)")
    func take(_ file: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: url.appending(path: "\(file.lastPathComponent)-\(UUID().uuidString)"))
    }
    var count: Int { (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.count ?? 0 }
}

private func join(_ library: Library, _ ids: [String], into target: String? = nil, bin: Bin = Bin()) throws -> Meeting {
    let draft = try library.prepareJoin(ids, into: target)
    #expect(try library.commit(draft, trash: bin.take) == [])
    return draft.meeting
}

private func leftovers(_ library: Library) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: library.root.appending(path: "joining").path)) ?? []
}

@Suite struct JoinTests {
    @Test func everyTimedThingMovesByTheLengthBefore() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A", mic: 2, system: 2) {
            $0.notes = "[00:01] first"
            $0.gaps = [Gap(.microphone, at: 1, seconds: 0.5)]
        }
        let b = try record(library, "B", at: 60, mic: 3, system: 3) {
            $0.notes = "[00:01] ★ price\nno stamp, see [00:02]"
            $0.gaps = [Gap(.system, at: 1, seconds: 0.5)]
        }
        for (m, text) in [(a, "one two"), (b, "three four")] {
            try library.add(transcript([turn("me", text, at: 1)]), in: m.id)
            try library.add(minutes(m.title, at: 1), in: m.id)
            var log = VoiceLog()
            log.me = m.title == "A" ? "Kyle" : "Kyle N."
            log.spans = [NamedSpan(log.me!, 0.2, 0.4), NamedSpan("Lan", 0.5, 1)]
            log.people = ["Lan"]
            try library.save(log, in: m.id)
        }
        let joined = try join(library, [b.id, a.id])

        #expect(joined.id == a.id && joined.title == "A" && joined.duration == 5)
        #expect(joined.notes == "[00:01] first\n[00:03] ★ price\nno stamp, see [00:04]")
        #expect(Moments.marks(in: joined.notes).map(\.t) == [3])
        #expect(joined.gaps == [Gap(.microphone, at: 1, seconds: 0.5), Gap(.system, at: 3, seconds: 0.5)])
        let t = try #require(library.chosenTranscript(joined))
        #expect(joined.transcriptID == t.id && library.transcripts(a.id).count == 1)
        #expect(t.turns.map(\.id) == [0, 1] && t.turns.map(\.text) == ["one two", "three four"])
        #expect(t.turns[1].t0 == 3 && t.turns[1].t1 == 3.2 && t.turns[1].starts == [3, 3.1])
        // Kept to read, but not in use: new minutes of the whole take over.
        let run = try #require(library.chosenMinutes(joined))
        #expect(joined.minutesID == nil && joined.state == .recorded && run.minutes.summary == "A\n\nB")
        #expect(run.minutes.decisions.map(\.t) == [1, 3] && run.minutes.questions.map(\.t) == [1, 3])
        #expect(run.minutes.actions.map(\.t) == [1, 3] && run.minutes.topics.flatMap(\.points).map(\.t) == [1, 3])
        let log = try #require(library.voices(a.id))
        #expect(log.me == "Kyle" && log.people == ["Lan"])
        #expect(log.spans == [NamedSpan("Kyle", 0.2, 0.4), NamedSpan("Lan", 0.5, 1), NamedSpan("Kyle", 2.2, 2.4), NamedSpan("Lan", 2.5, 3)])
        #expect(library.stored() == [joined] && leftovers(library) == [])
    }

    @Test func stampsWithHoursMoveToo() {
        #expect(Library.shift(notes: "[59:59] a [1:05:12] ★ b [x] 12:00", by: 3600) == "[1:59:59] a [2:05:12] ★ b [x] 12:00")
        #expect(Library.shift(notes: "[00:30]", by: 3590) == "[1:00:20]")
    }

    @Test func missingAndShorterTracksBecomeSilence() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A", mic: 1, system: 2, level: 10)
        let b = try record(library, "B", at: 1, mic: 0.5, system: 0, level: 20)
        let c = try record(library, "C", at: 2, mic: 0, system: 0.5, level: 30)
        let joined = try join(library, [a.id, b.id, c.id])
        let second = sampleRate
        func expect(_ track: String, _ pieces: [(Int16, Int)]) throws {
            let audio = try Wav.read(library.audio(joined.id, track))
            #expect(audio == pieces.flatMap { [Int16](repeating: $0.0, count: $0.1) })
            #expect(try Data(contentsOf: library.peaks(joined.id, track)) == Wav.peaks(of: audio))
        }
        try expect("mic", [(10, second), (0, second), (20, second / 2), (0, second / 2)])
        try expect("system", [(11, 2 * second), (0, second / 2), (31, second / 2)])
        #expect(joined.duration == 3)
    }

    @Test func partsGoInTheOrderTheyWereRecordedAndAnAdditionAfterItsMeeting() throws {
        let library = try temporaryLibrary()
        func level(_ id: String) throws -> [Int16] { try Wav.read(library.audio(id, "mic")).enumerated().filter { $0.offset % sampleRate == 0 }.map(\.element) }
        let late = try record(library, "late", at: 30, level: 3), early = try record(library, "early", at: 10, level: 1),
            middle = try record(library, "middle", at: 20, level: 2)
        let bin = Bin()
        let joined = try join(library, [late.id, early.id, middle.id], bin: bin)
        #expect(joined.id == early.id && joined.title == "early" && joined.startedAt == early.startedAt)
        #expect(try level(joined.id) == [1, 2, 3])
        // The two that are gone and the original of the one that stays.
        #expect(bin.count == 3 && library.stored().map(\.id) == [early.id])

        // A file added to an old meeting may be older than it.
        let file = try record(library, "file", at: -100, level: 9) { $0.continues = early.id }
        let added = try join(library, [file.id, early.id], into: early.id)
        #expect(added.id == early.id && added.startedAt == early.startedAt && added.continues == nil)
        #expect(try level(added.id) == [1, 2, 3, 9])
    }

    @Test func laterSpeakersGetFreeNumbersAndTheSamePersonBecomesOne() throws {
        let library = try temporaryLibrary()
        func sample(_ m: Meeting, _ speaker: String, _ vector: [Float]) -> VoiceSample {
            VoiceSample(meeting: m.id, speaker: speaker, seconds: 10, vector: vector)
        }
        let a = try record(library, "A") {
            $0.speakerNames = ["s1": "Lan"]
            $0.recognised = ["s1"]
            $0.onMic = ["me"]
        }
        let b = try record(library, "B", at: 1) {
            $0.speakerNames = ["s2": "lan", "s4": "Minh"]
            $0.merged = ["s3"]
            $0.suggested = ["s1": Person(name: "Hoa")]
        }
        try library.add(transcript([turn("me", "a", at: 0), turn("s1", "b", at: 0.2), turn("s2", "c", at: 0.4)]), in: a.id)
        try library.add(transcript(["me", "s1", "s2", "s3", "s4"].map { turn($0, "x", at: 0) }), in: b.id)
        // s2 of the first sounds like s1 of the second; "Minh" sounds like it too, but has a name of their own, and so does the other.
        try library.save([sample(a, "s1", [1, 0, 0]), sample(a, "s2", [0, 1, 0])], in: a.id)
        try library.save([sample(b, "s1", [0, 1, 0]), sample(b, "s3", [0, 0, 1]), sample(b, "s4", [1, 0, 0])], in: b.id)
        var people: [Person] = [Person(name: "Lan", samples: [sample(a, "s1", [1, 0, 0]), sample(b, "s2", [1, 0, 0])]),
                                Person(name: "Minh", samples: [sample(b, "s4", [1, 0, 0])])]
        let draft = try library.prepareJoin([a.id, b.id])
        try library.commit(draft, trash: Bin().take)
        let joined = draft.meeting

        #expect(draft.speakers[b.id] == ["me": "me", "s1": "s2", "s2": "s1", "s3": "s3", "s4": "s4"])
        #expect(try #require(library.chosenTranscript(joined)).turns.map(\.speaker) == ["me", "s1", "s2", "me", "s2", "s1", "s3", "s4"])
        // Typed in one part, so it is the user's word.
        #expect(joined.speakerNames == ["s1": "Lan", "s4": "Minh"] && joined.recognised.isEmpty)
        #expect(joined.merged == ["s3"] && joined.onMic == ["me"] && joined.suggested.keys.sorted() == ["s2"])
        let samples = library.samples(joined.id)
        #expect(samples.map(\.speaker).sorted() == ["s1", "s2", "s3", "s4"] && samples.allSatisfy { $0.meeting == joined.id })
        #expect(samples.first { $0.speaker == "s2" }?.seconds == 20)
        people.follow(draft.speakers, into: joined.id)
        #expect(people[0].samples.map(\.speaker) == ["s1"] && people[1].samples.map(\.meeting) == [a.id])
    }

    @Test func whatTheUserEditedIsKeptWhenTheWholeIsTranscribedAgain() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A") { $0.transcriptPicked = true }
        let b = try record(library, "B", at: 1)
        try library.add(transcript([turn("s1", "corrected", at: 0.5)], edited: true), in: a.id)
        let joined = try join(library, [a.id, b.id])
        #expect(joined.transcriptID == nil && !joined.transcriptPicked && joined.state == .recorded)
        let kept = library.transcripts(joined.id)
        #expect(kept.map(\.id) == ["cohere-2@1"] && kept[0].edited && kept[0].turns[0].text == "corrected")
        // A new run of the same model lands beside it.
        try library.add(transcript([turn("s1", "heard", at: 0)]), in: joined.id)
        #expect(library.transcripts(joined.id).map(\.id).sorted() == ["cohere-2", "cohere-2@1"])
    }

    @Test func editsThatAreNotInUseGoAlongAsVersions() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A"), b = try record(library, "B", at: 1) { $0.transcriptID = "cohere-2" }
        try library.add(transcript([turn("s1", "a", at: 0)]), in: a.id)
        try library.add(transcript([turn("s1", "b", at: 0)]), in: b.id)
        try library.add(transcript([turn("s1", "mine", at: 0)], edited: true, engine: "whisper"), in: b.id)
        let joined = try join(library, [a.id, b.id])
        let other = try #require(library.transcripts(joined.id).first { $0.id == "whisper@1" })
        #expect(other.turns[0].text == "mine" && other.turns[0].t0 == 1 && other.turns[0].speaker == "s2")
        #expect(library.chosenTranscript(joined)?.turns.map(\.text) == ["a", "b"])
    }

    @Test func aJoinThatFailsOnTheWayLeavesEverythingAsItWas() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A"), b = try record(library, "B", at: 1)
        let before = try contents(library)
        struct Stop: Error {}
        var calls = 0
        #expect(throws: Stop.self) {
            try library.prepareJoin([a.id, b.id]) { _ in
                calls += 1
                if calls == 3 { throw Stop() }
            }
        }
        #expect(throws: ServiceError.self) { try library.prepareJoin([a.id, b.id], free: 1000) }
        #expect(throws: ServiceError.self) { try library.prepareJoin([a.id]) }
        #expect(throws: ServiceError.self) { try library.prepareJoin([a.id, "gone"]) }
        #expect(try contents(library) == before && leftovers(library) == [])

        // Something was typed while the sound was copied.
        let draft = try library.prepareJoin([a.id, b.id])
        var changed = b
        changed.notes = "typed meanwhile"
        try library.save(changed)
        let bin = Bin()
        #expect(throws: ServiceError.self) { try library.commit(draft, trash: bin.take) }
        #expect(bin.count == 0 && leftovers(library) == [] && library.meeting(b.id)?.notes == "typed meanwhile")
        #expect(library.meeting(a.id) == a && library.stored().count == 2)
    }

    @Test func aRecordingThatRunsOrHasNoSoundIsRefused() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A"), running = try record(library, "B", at: 1) { $0.state = .recording }
        let silent = try record(library, "C", at: 2, mic: 0, system: 0)
        #expect(throws: ServiceError.self) { try library.prepareJoin([a.id, running.id]) }
        #expect(throws: ServiceError.self) { try library.prepareJoin([a.id, silent.id]) }
        #expect(library.stored().count == 3 && leftovers(library) == [])
    }

    @Test func editedMinutesKeepTheirDocument() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A"), b = try record(library, "B", at: 1)
        var first = minutes("A", at: 0.5)
        first.minutes.body = [.init(.heading, "Mine"), .init(.quote, RichText(runs: [.init("said", .bold)]), t: 0.5), .init(.task, "call", t: 0.5)]
        try library.add(first, in: a.id)
        try library.add(minutes("B", at: 0.5), in: b.id)
        try library.commit(library.prepareJoin([a.id, b.id]), trash: Bin().take)
        let joined = try #require(library.minutes(a.id).first).minutes
        #expect(joined.blocks?.prefix(3).map(\.kind) == [.heading, .quote, .task] && joined.blocks?[1].text.runs.first?.style == .bold)
        #expect(joined.blocks?.compactMap(\.t).max() == 1.5 && joined.actions.map(\.t) == [0.5, 1.5])
    }

    @Test func aCrashBeforeTheSwapLosesNothing() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A"), b = try record(library, "B", at: 1)
        let before = try contents(library)
        do {
            let draft = try library.prepareJoin([a.id, b.id])
            // A second copy of the app leaves a running join alone.
            library.finishJoins(trash: Bin().take)
            #expect(leftovers(library).count == 1)
            withExtendedLifetime(draft) {}
        }
        let bin = Bin()
        library.finishJoins(trash: bin.take)
        #expect(try contents(library) == before && leftovers(library) == [] && bin.count == 0)
    }

    @Test func aCrashAfterTheSwapIsFinishedAtTheNextStart() throws {
        let library = try temporaryLibrary()
        let a = try record(library, "A"), b = try record(library, "B", at: 1)
        do { try library.swap(library.prepareJoin([a.id, b.id])) }
        #expect(library.stored().count == 2)
        let bin = Bin()
        library.finishJoins(trash: bin.take)
        #expect(library.stored().map(\.id) == [a.id] && library.meeting(a.id)?.duration == 2)
        #expect(bin.count == 2 && leftovers(library) == [])
        #expect(!FileManager.default.fileExists(atPath: library.folder(a.id).appending(path: ".joined").path))
    }

    @Test func meetingsSavedBeforeContinuationsStillDecode() throws {
        let library = try temporaryLibrary()
        let old = #"{"id":"x","title":"Old","startedAt":"2026-01-02T03:04:05Z","duration":3,"state":"processed"}"#
        try FileManager.default.createDirectory(at: library.folder("x"), withIntermediateDirectories: true)
        try Data(old.utf8).write(to: library.folder("x").appending(path: "meeting.json"))
        var m = try #require(library.meeting("x"))
        #expect(m.continues == nil && m.duration == 3)
        m.continues = "y"
        try library.save(m)
        #expect(library.meeting("x")?.continues == "y")
    }
}
