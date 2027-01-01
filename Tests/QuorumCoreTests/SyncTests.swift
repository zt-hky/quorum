import Foundation
import Testing
@testable import QuorumCore

/// A Mac and an iPhone, each with a library of its own, and one folder both see.
@Suite struct SyncTests {
    fileprivate struct Device {
        let library: Library, syncer: Syncer

        @discardableResult
        func sync(busy: Set<String> = []) async throws -> Syncer.Report { try await syncer.run(busy: { busy.contains($0) }) }

        func change(_ id: String, _ work: (inout Meeting) -> Void) throws {
            var meeting = try #require(library.meeting(id))
            work(&meeting)
            try library.save(meeting)
        }
    }

    private let base = FileManager.default.temporaryDirectory.appending(path: "quorum-sync-\(UUID().uuidString)")
    private var shared: URL { base.appending(path: "shared") }
    private var remote: URL { shared.appending(path: "Quorum") }
    private let mac: Device, phone: Device
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        let base = base, shared = base.appending(path: "shared")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        func device(_ name: String, keepsM4A: Bool) throws -> Device {
            let library = try Library(root: base.appending(path: name))
            return Device(library: library, syncer: Syncer(library: library, folder: shared, keepsM4A: keepsM4A, outside: Self.outside()))
        }
        mac = try device("mac", keepsM4A: false)
        phone = try device("phone", keepsM4A: true)
    }

    private static let remove: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }

    /// The real Trash is the user's.
    fileprivate static func outside() -> Syncer.Outside {
        var outside = Syncer.Outside()
        outside.trash = remove
        return outside
    }

    /// The same device again, with something of iCloud standing in.
    private func device(_ device: Device, keepsM4A: Bool, folder: URL? = nil, _ change: (inout Syncer.Outside) -> Void = { _ in }) -> Device {
        var outside = Self.outside()
        change(&outside)
        return Device(library: device.library, syncer: Syncer(library: device.library, folder: folder ?? shared, keepsM4A: keepsM4A, outside: outside))
    }

    private func bytes(_ device: Device, _ id: String, _ track: String) throws -> Data { try Data(contentsOf: device.library.audio(id, track)) }

    private func lengthen(_ device: Device, _ id: String, to frames: Int) throws {
        for track in ["mic", "system"] { try Wav.write(Self.tone(frames), to: device.library.audio(id, track)) }
        try device.change(id) { $0.duration = Double(frames) / Double(sampleRate) }
    }

    private func turns(_ texts: [String]) -> Transcript {
        Transcript(engineID: "ear", engineName: "Ear", createdAt: date, seconds: 1, turns: texts.enumerated().map { i, text in
            Turn(id: i, speaker: "s1", words: [SpokenWord(text, Double(i), Double(i) + 1)])
        })
    }


    private func delete(_ id: String, on device: Device) throws {
        try device.library.delete(id, trash: Self.remove)
        Syncer.forget(id, in: device.library)
    }

    /// A tone in the second half only, so that a shifted or empty track is noticed.
    private static func tone(_ frames: Int) -> [Int16] {
        (0..<frames).map { i in i < frames / 2 ? 0 : Int16(12_000 * sin(Double(i) * 2 * .pi * 440 / Double(sampleRate))) }
    }

    private func record(on device: Device, _ title: String = "Weekly", frames: Int = 16_000, later: Double = 0) throws -> String {
        var meeting = try device.library.create(title: title, app: nil, at: date.addingTimeInterval(later))
        try Wav.write(Self.tone(frames), to: device.library.audio(meeting.id, "mic"))
        try Wav.peaks(of: Self.tone(frames)).write(to: device.library.peaks(meeting.id, "mic"))
        meeting.state = .recorded
        meeting.duration = Double(frames) / Double(sampleRate)
        try device.library.save(meeting)
        return meeting.id
    }

    /// A meeting of the Mac that both have.
    private func both() async throws -> String {
        let id = try record(on: mac)
        try await mac.sync()
        try await phone.sync()
        return id
    }

    private func run(_ text: String, at offset: Double = 0) -> MinutesRun {
        MinutesRun(providerID: "ai", name: "AI", transcriptID: "t", createdAt: date.addingTimeInterval(offset), seconds: 1,
                   inputTokens: nil, outputTokens: nil, minutes: Minutes(title: "Weekly", summary: text))
    }

    private func edit(_ device: Device, _ id: String, _ text: String) throws {
        var run = try #require(device.library.minutes(id).first { $0.id == "ai" })
        run.minutes.summary = text
        try device.library.save(run, in: id)
    }

    private func summaries(_ device: Device, _ id: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: device.library.minutes(id).map { ($0.id, $0.minutes.summary) })
    }

    /// Both ran twice; after that a run has nothing to report and writes nothing.
    private func settle(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<2 {
            try await mac.sync()
            try await phone.sync()
        }
        let before = try written()
        #expect(try await mac.sync() == Syncer.Report(), sourceLocation: sourceLocation)
        #expect(try await phone.sync() == Syncer.Report(), sourceLocation: sourceLocation)
        #expect(try written() == before, sourceLocation: sourceLocation)
    }

    private func written() throws -> [String: Date] {
        var out: [String: Date] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: shared.path) {
            out[path] = try FileManager.default.attributesOfItem(atPath: shared.appending(path: path).path)[.modificationDate] as? Date
        }
        return out
    }

    @Test func whatAMeetingAsksOfItsMinutesReachesTheOtherSide() async throws {
        let id = try await both()
        try mac.change(id) { $0.choose(.prompt(MinutesPrompt(id: "a", name: "A", text: "first"))) }
        try await mac.sync()
        try await phone.sync()
        #expect(phone.library.meeting(id)?.prompt?.text == "first")
        // Each side changes something else; of a prompt picked on both, one wins whole.
        try mac.change(id) { $0.choose(.prompt(MinutesPrompt(id: "a", name: "A", text: "changed"))) }
        try phone.change(id) {
            $0.choose(.prompt(MinutesPrompt(id: "b", name: "B", text: "second")))
            $0.request = "Budget first"
        }
        try await settle()
        let meeting = try #require(mac.library.meeting(id))
        #expect(meeting.request == "Budget first" && phone.library.meeting(id)?.prompt == meeting.prompt)
        #expect([MinutesPrompt(id: "a", name: "A", text: "changed"), MinutesPrompt(id: "b", name: "B", text: "second")].contains(meeting.prompt))
    }

    @Test func aFirstSyncBringsBothSidesTogether() async throws {
        let fromMac = try record(on: mac, "On the Mac"), fromPhone = try record(on: phone, "On the phone")
        try Data("[]".utf8).write(to: mac.library.folder(fromMac).appending(path: "voiceprints.json"))
        #expect(try await mac.sync() == Syncer.Report())
        let phoneReport = try await phone.sync()
        #expect(phoneReport.added == [fromMac])
        #expect(try await mac.sync().added == [fromPhone])
        #expect(Set(mac.library.stored().map(\.title)) == ["On the Mac", "On the phone"])
        #expect(Set(phone.library.stored().map(\.title)) == ["On the Mac", "On the phone"])
        // How the voices sound stays on its device.
        #expect(!FileManager.default.fileExists(atPath: remote.appending(path: "meetings/\(fromMac)/voiceprints.json").path))
        try await settle()
    }

    @Test func soundArrivesWithTheExactLengthAndIsHeard() async throws {
        let id = try record(on: phone, frames: 40_123)
        try await phone.sync()
        try await mac.sync()
        let mic = try Wav.read(mac.library.audio(id, "mic")), system = try Wav.read(mac.library.audio(id, "system"))
        #expect(mic.count == 40_123 && system.count == 40_123 && system.allSatisfy { $0 == 0 })
        func energy(_ samples: some Collection<Int16>) -> Double { (samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot() }
        // The tone of the second half has about 8500, the silence before it next to nothing.
        #expect(energy(mic.suffix(16_000)) > 6_000 && energy(mic.suffix(16_000)) < 11_000)
        #expect(energy(mic.prefix(16_000)) < 500)
        #expect(try Data(contentsOf: mac.library.peaks(id, "system")).allSatisfy { $0 == 0 })
        try await settle()
        // The phone keeps what it recorded, and its silent track was never sent.
        #expect(phone.library.sound(id, "mic")?.pathExtension == "wav" && phone.library.sound(id, "system") == nil)
    }

    @Test func aPhoneKeepsTheSmallSoundOfBothSides() async throws {
        let id = try record(on: mac)
        try Wav.write(Self.tone(16_000), to: mac.library.audio(id, "system"))
        try await mac.sync()
        try await phone.sync()
        #expect(phone.library.sound(id, "mic")?.pathExtension == "m4a" && phone.library.sound(id, "system")?.pathExtension == "m4a")
        #expect(try phone.library.spoken(id).count >= 16_000)
        try await settle()
    }

    @Test func aLongerRecordingReplacesTheSoundOnTheOtherSide() async throws {
        let id = try await both()
        try Wav.write(Self.tone(24_000), to: mac.library.audio(id, "mic"))
        try Wav.write(Self.tone(24_000), to: mac.library.audio(id, "system"))
        try await mac.sync()
        #expect(try await phone.sync().changed == [id])
        #expect(try phone.library.spoken(id).count >= 24_000)
        try await settle()
    }

    @Test func anEditOnEitherSideReachesTheOther() async throws {
        let id = try await both()
        try mac.change(id) { $0.title = "Planning" }
        try await mac.sync()
        #expect(try await phone.sync().changed == [id])
        #expect(phone.library.meeting(id)?.title == "Planning")
        try phone.change(id) { $0.notes = "Bring the numbers" }
        try await phone.sync()
        #expect(try await mac.sync().changed == [id])
        #expect(mac.library.meeting(id)?.notes == "Bring the numbers")
        try await settle()
    }

    @Test func differentFieldsAreBothKept() async throws {
        let id = try await both()
        try mac.change(id) { ($0.title, $0.titleEdited) = ("Planning", true) }
        try phone.change(id) { $0.speakerNames["s1"] = "Lan" }
        try await settle()
        for device in [mac, phone] {
            let meeting = try #require(device.library.meeting(id))
            #expect(meeting.title == "Planning" && meeting.speakerNames == ["s1": "Lan"])
        }
    }

    @Test func theSameFieldConvergesAndNotesKeepBothTexts() async throws {
        let id = try await both()
        try mac.change(id) { ($0.title, $0.notes) = ("From the Mac", "Mac line") }
        try phone.change(id) { ($0.title, $0.notes) = ("From the phone", "Phone line") }
        try await mac.sync()
        try await phone.sync()
        // The device that finds both edits keeps its own.
        #expect(phone.library.meeting(id)?.title == "From the phone")
        try await settle()
        #expect(mac.library.meeting(id)?.title == "From the phone")
        for device in [mac, phone] {
            let notes = try #require(device.library.meeting(id)).notes
            #expect(notes.contains("Mac line") && notes.contains("Phone line"))
        }
    }

    @Test func whereAMeetingWasSentStaysWithItsDevice() async throws {
        let id = try await both()
        try mac.change(id) {
            $0.sent = [Meeting.Sent(destination: "notes")]
            $0.problems = ["only here"]
        }
        try phone.change(id) { $0.title = "Planning" }
        try await settle()
        let meeting = try #require(mac.library.meeting(id))
        #expect(meeting.title == "Planning" && meeting.sent.map(\.destination) == ["notes"] && meeting.problems == ["only here"])
        #expect(phone.library.meeting(id)?.sent == [] && phone.library.meeting(id)?.problems == [])
    }

    @Test func bothEditsOfTheSameMinutesSurvive() async throws {
        let id = try record(on: mac)
        try mac.library.add(run("first"), in: id)
        try await mac.sync()
        try await phone.sync()
        try edit(mac, id, "the Mac's words")
        try edit(phone, id, "the phone's words")
        try await settle()
        #expect(summaries(mac, id) == summaries(phone, id))
        #expect(summaries(mac, id) == ["ai": "the phone's words", "ai@1": "the Mac's words"])
    }

    @Test func aNewResultKeepsTheEditMadeElsewhere() async throws {
        let id = try record(on: mac)
        try mac.library.add(run("first"), in: id)
        try await mac.sync()
        try await phone.sync()
        try edit(phone, id, "corrected by hand")
        try mac.library.add(run("second", at: 60), in: id)
        try await settle()
        #expect(summaries(mac, id) == summaries(phone, id))
        #expect(summaries(mac, id) == ["ai": "second", "ai@1": "corrected by hand"])
    }

    @Test func aDeletionReachesTheOtherSide() async throws {
        let id = try await both()
        try delete(id, on: phone)
        try await phone.sync()
        #expect(try await mac.sync().removed == [id])
        #expect(mac.library.stored().isEmpty)
        try await settle()
        #expect(mac.library.stored().isEmpty && phone.library.stored().isEmpty)
    }

    @Test func anEditOutlivesADeletion() async throws {
        let id = try await both()
        try mac.change(id) { $0.notes = "Still needed" }
        try delete(id, on: phone)
        try await phone.sync()
        #expect(try await mac.sync().removed.isEmpty)
        #expect(try await phone.sync().added == [id])
        #expect(phone.library.meeting(id)?.notes == "Still needed")
        try await settle()
    }

    @Test func aMissingFileIsNoDeletion() async throws {
        let id = try await both()
        try FileManager.default.removeItem(at: remote.appending(path: "meetings/\(id)"))
        #expect(try await mac.sync().removed.isEmpty)
        #expect(try await phone.sync().removed.isEmpty)
        #expect(mac.library.meeting(id) != nil && phone.library.meeting(id) != nil)
        #expect(FileManager.default.fileExists(atPath: remote.appending(path: "meetings/\(id)/meeting.json").path))
        try await settle()
    }

    @Test func aBusyMeetingIsLeftAlone() async throws {
        let id = try record(on: mac)
        #expect(try await mac.sync(busy: [id]).held == 1)
        #expect(!FileManager.default.fileExists(atPath: remote.appending(path: "meetings/\(id)").path))
        try await mac.sync()
        try await phone.sync()
        try mac.change(id) { $0.title = "Planning" }
        try await mac.sync()
        try await phone.sync(busy: [id])
        #expect(phone.library.meeting(id)?.title == "Weekly")
    }

    @Test func aHalfArrivedMeetingDoesNotShow() async throws {
        let id = try record(on: mac)
        try mac.library.add(run("first"), in: id)
        try await mac.sync()
        let file = remote.appending(path: "meetings/\(id)/minutes/ai.json"), placeholder = file.deletingLastPathComponent().appending(path: ".ai.json.icloud")
        try FileManager.default.moveItem(at: file, to: placeholder)
        let report = try await phone.sync()
        #expect(report.waiting == 1 && report.added.isEmpty && phone.library.stored().isEmpty)
        try FileManager.default.moveItem(at: placeholder, to: file)
        #expect(try await phone.sync().added == [id])
        #expect(summaries(phone, id) == ["ai": "first"])
    }

    @Test func aNewerFormatIsLeftUntouched() async throws {
        _ = try record(on: mac)
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try Data(#"{"format":2}"#.utf8).write(to: remote.appending(path: "quorum.json"))
        let before = try written()
        await #expect(throws: ServiceError.self) { try await mac.sync() }
        #expect(try written() == before)
    }

    // MARK: What must not be lost

    @Test func aRecordingIsNotReplacedByACopyOfItself() async throws {
        // Recorded on the phone; the folder is emptied and the Mac fills it again, with a silent second track.
        let id = try record(on: phone)
        try await phone.sync()
        try await mac.sync()
        let original = try bytes(phone, id, "mic")
        try FileManager.default.removeItem(at: remote.appending(path: "meetings/\(id)"))
        try await mac.sync()
        try await phone.sync()
        try await settle()
        #expect(try bytes(phone, id, "mic") == original)
        #expect(phone.library.sound(id, "mic")?.pathExtension == "wav")
    }

    @Test func aMacRecordingStaysWhenAPhoneFillsTheFolderAgain() async throws {
        let id = try record(on: mac)
        try Wav.write([Int16](repeating: 0, count: 16_000), to: mac.library.audio(id, "system"))
        try await mac.sync()
        try await phone.sync()
        let mic = try bytes(mac, id, "mic")
        try FileManager.default.removeItem(at: remote.appending(path: "meetings/\(id)"))
        try await phone.sync()
        try await mac.sync()
        #expect(try bytes(mac, id, "mic") == mic)
        // Both pick another folder, and the phone is first.
        let other = base.appending(path: "other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try await device(phone, keepsM4A: true, folder: other).sync()
        try await device(mac, keepsM4A: false, folder: other).sync()
        #expect(try bytes(mac, id, "mic") == mic)
    }

    @Test func aNewListingWithAnOldSoundIsWaitedFor() async throws {
        let id = try await both()
        let file = remote.appending(path: "meetings/\(id)/mic.m4a"), old = try Data(contentsOf: file)
        try lengthen(mac, id, to: 64_000)
        try await mac.sync()
        let new = try Data(contentsOf: file)
        // iCloud brought the list of the files before the file.
        try old.write(to: file)
        #expect(try await phone.sync().waiting == 1)
        #expect(try phone.library.spoken(id).count < 32_000)
        try new.write(to: file)
        #expect(try await phone.sync().resounded == [id])
        #expect(try phone.library.spoken(id).count >= 64_000)
        try await settle()
    }

    @Test func anEditSavedWhileTheOtherFileIsReadIsKept() async throws {
        let id = try record(on: mac)
        try mac.library.add(run("first"), in: id)
        try await mac.sync()
        try await phone.sync()
        try edit(phone, id, "from the phone")
        try await phone.sync()
        let library = mac.library, once = Once()
        var late = run("saved meanwhile")
        late.edited = true
        let saved = late
        let slow = device(mac, keepsM4A: false) { outside in
            outside.reading = { url in if url.path.hasSuffix("minutes/ai.json"), once.take() { try? library.save(saved, in: id) } }
        }
        #expect(try await slow.sync().held == 1)
        #expect(summaries(mac, id) == ["ai": "saved meanwhile"])
        try await settle()
        #expect(Set(summaries(mac, id).values) == ["saved meanwhile", "from the phone"])
    }

    @Test func aCorrectionAndATickGoOntoWhatIsOnDisk() throws {
        let id = try record(on: phone)
        try phone.library.add(turns(["one", "two"]), in: id)
        var minutes = Minutes(title: "Weekly", summary: "as written", actions: [Minutes.Action(task: "call Minh")])
        minutes.body = minutes.body
        var written = run("")
        written.minutes = minutes
        try phone.library.add(written, in: id)
        let transcript = try #require(phone.library.transcripts(id).first), shown = try #require(phone.library.minutes(id).first)
        // A sync brings the Mac's words while the page still shows the old ones.
        try phone.library.correct(transcript.turns[0], of: transcript, to: "One, from the Mac", in: id)
        var theirs = shown.minutes
        let summary = try #require(theirs.body.firstIndex { $0.text.plain == "as written" })
        theirs.body[summary].text = RichText("rewritten on the Mac")
        try phone.library.edit(shown, to: theirs, in: id)

        try phone.library.correct(transcript.turns[1], of: transcript, to: "Two, from the phone", in: id)
        #expect(phone.library.transcripts(id).first?.turns.map(\.text) == ["One, from the Mac", "Two, from the phone"])
        #expect(throws: ServiceError.self) { try phone.library.correct(transcript.turns[0], of: transcript, to: "over it", in: id) }

        var ticked = shown.minutes
        let task = try #require(ticked.body.firstIndex { $0.kind == .task })
        ticked.body[task].done = true
        let result = try phone.library.edit(shown, to: ticked, in: id)
        #expect(result.minutes.body.contains { $0.text.plain == "rewritten on the Mac" })
        #expect(result.minutes.actions.map(\.done) == [true])
    }

    @Test func aDeletionSparesWhatItsAuthorNeverSaw() async throws {
        let id = try await both()
        try phone.change(id) { $0.notes = "Decided after all" }
        try await phone.sync()
        try delete(id, on: mac)
        try await mac.sync()
        try await phone.sync()
        try await settle()
        #expect(phone.library.meeting(id)?.notes == "Decided after all")
        #expect(mac.library.meeting(id)?.notes == "Decided after all")
    }

    @Test(arguments: [1, 2]) func editsMadeOfflineMergeFromWhereTheyStarted(pushes: Int) async throws {
        let id = try await both()
        let file = remote.appending(path: "meetings/\(id)/meeting.json")
        var winner = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        // The phone writes into its own copy of the folder, once or twice.
        try phone.change(id) { $0.speakerNames["s1"] = "Lan" }
        try await phone.sync()
        if pushes == 2 {
            try phone.change(id) { $0.speakerNames["s2"] = "Hoa" }
            try await phone.sync()
        }
        let lost = try Data(contentsOf: file)
        // The Mac wrote at the same time, and iCloud kept the Mac's file.
        winner["title"] = "Planning"
        winner["titleEdited"] = true
        try JSONSerialization.data(withJSONObject: winner).write(to: file)
        let once = Once()
        let back = device(phone, keepsM4A: true) { outside in
            outside.conflicts = { url in url.lastPathComponent == "meeting.json" && once.take() ? [lost] : [] }
            outside.resolve = { _ in }
        }
        try await back.sync()
        try await settle()
        for device in [mac, phone] {
            let meeting = try #require(device.library.meeting(id))
            #expect(meeting.title == "Planning" && meeting.speakerNames["s1"] == "Lan")
            #expect(meeting.speakerNames["s2"] == (pushes == 2 ? "Hoa" : nil))
        }
    }

    @Test func aKilledRunRemembersWhatItAgreed() async throws {
        let first = try record(on: phone, "First"), second = try record(on: phone, "Second", later: 60)
        try phone.change(first) { $0.speakerNames["s1"] = "Minh" }
        let state = phone.library.root.appending(path: "sync"), kept = base.appending(path: "kept")
        let syncer = phone.syncer
        let run = Task {
            try await syncer.run(busy: { id in
                // The app is killed here: what is on disk now is all that the next start finds.
                if id == second {
                    try? FileManager.default.copyItem(at: state, to: kept)
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return false
            })
        }
        await #expect(throws: CancellationError.self) { try await run.value }
        try FileManager.default.removeItem(at: state)
        try FileManager.default.moveItem(at: kept, to: state)
        try await mac.sync()
        try mac.change(first) { $0.speakerNames["s1"] = "Lan" }
        try await mac.sync()
        try await phone.sync()
        #expect(phone.library.meeting(first)?.speakerNames == ["s1": "Lan"])
        try await settle()
        #expect(mac.library.meeting(first)?.speakerNames == ["s1": "Lan"])
    }

    @Test func eachFolderKeepsWhatWasAgreedWithIt() async throws {
        let id = try await both()
        let other = base.appending(path: "other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try await device(phone, keepsM4A: true, folder: other).sync()
        try mac.change(id) { $0.title = "Planning" }
        try await mac.sync()
        try await phone.sync()
        #expect(phone.library.meeting(id)?.title == "Planning")
    }

    @Test func withNothingAgreedTheEditedResultKeepsItsName() async throws {
        let id = try record(on: mac)
        try mac.library.add(run("as written"), in: id)
        try await mac.sync()
        try await phone.sync()
        try edit(mac, id, "corrected")
        try await mac.sync()
        try FileManager.default.removeItem(at: phone.library.root.appending(path: "sync"))
        try await phone.sync()
        #expect(summaries(phone, id) == ["ai": "corrected"])
    }

    @Test func aSaveJustBeforeTheWriteIsKept() async throws {
        let id = try await both()
        try mac.change(id) { $0.title = "Planning" }
        try await mac.sync()
        let library = phone.library, once = Once()
        let report = try await phone.syncer.run(busy: { _ in false }, commit: { meeting, work in
            // The app saved a note between the comparing and this step.
            if once.take(), var typed = library.meeting(meeting) {
                typed.notes = "typed meanwhile"
                try library.save(typed)
            }
            try work()
        })
        #expect(report.held == 1 && report.changed.isEmpty)
        #expect(phone.library.meeting(id)?.notes == "typed meanwhile")
        try await settle()
        for device in [mac, phone] {
            let meeting = try #require(device.library.meeting(id))
            #expect(meeting.title == "Planning" && meeting.notes == "typed meanwhile")
        }
    }

    @Test func thePartsOfAJoinGoOnlyOnceTheWholeIsShared() async throws {
        let first = try record(on: phone, "First", frames: 32_000), second = try record(on: phone, "Second", frames: 32_000, later: 60)
        try await phone.sync()
        try await mac.sync()
        var aside = run("one AI")
        (aside.providerID, aside.name) = ("other", "Other")
        try mac.library.add(run("the one in use"), in: first)
        try mac.library.add(aside, in: first)
        try mac.change(first) { $0.minutesID = "ai" }
        try await mac.sync()
        try await phone.sync()
        let draft = try mac.library.prepareJoin([first, second])
        _ = try mac.library.commit(draft, trash: Self.remove)
        Syncer.forget(second, in: mac.library, joinedInto: first)
        // The joined meeting is being worked on, so its sound is not over yet.
        try await mac.sync(busy: [first])
        try await phone.sync()
        #expect(phone.library.meeting(second) != nil)
        #expect(phone.library.sound(second, "mic")?.pathExtension == "wav")
        try await settle()
        #expect(phone.library.meeting(second) == nil && mac.library.meeting(second) == nil)
        #expect(try phone.library.spoken(first).count >= 64_000)
        // What the join took out does not come back.
        #expect(summaries(mac, first)["other"] == nil && summaries(phone, first)["other"] == nil)
    }

    @Test func aStoppedSyncerEndsItsRun() async throws {
        _ = try record(on: mac)
        mac.syncer.stop()
        await #expect(throws: CancellationError.self) { try await mac.sync() }
    }

    @Test func notesOfTwoSidesAreBothKept() {
        #expect(Meeting.merged(notes: "a\nmine", "theirs", base: "a") == "a\nmine\ntheirs")
        #expect(Meeting.merged(notes: "a", "a\nb", base: "a") == "a\nb")
        #expect(Meeting.merged(notes: "a\nb", "a", base: nil) == "a\nb")
    }

    // MARK: Anything in any order

    /// Edits, deletions and cut-off runs on two devices, then quiet: nothing a user wrote may be gone, no recording may have got
    /// shorter, and a further run has nothing to do.
    @Test(arguments: 0..<300) func nothingIsLostWhateverTheOrder(seed: Int) async throws {
        var random = Random(seed: UInt64(seed))
        let devices = [mac, phone]
        var written: Set<String> = [], excused: Set<String> = [], lengths: [String: Int] = [:], next = 0

        func token() -> String {
            next += 1
            written.insert("w\(next)w")
            return "w\(next)w"
        }
        func words(_ device: Device, _ id: String) -> String {
            let library = device.library
            return ([library.meeting(id)?.notes ?? ""] + library.transcripts(id).flatMap { $0.turns.map(\.text) } + library.minutes(id).map(\.minutes.summary))
                .joined(separator: " ")
        }
        func length(_ device: Device, _ id: String) -> Int {
            if let wav = try? Data(contentsOf: device.library.audio(id, "mic")) { return (wav.count - Wav.headerSize) / 2 }
            guard let data = try? Data(contentsOf: device.library.folder(id).appending(path: "sound.json")) else { return 0 }
            return (try? JSONDecoder().decode(Syncer.Sound.self, from: data))?.length ?? 0
        }
        func check(sourceLocation: SourceLocation = #_sourceLocation) {
            for (n, device) in devices.enumerated() {
                let ids = Set(device.library.stored().map(\.id))
                for key in lengths.keys where key.hasPrefix("\(n) ") && !ids.contains(String(key.dropFirst(2))) { lengths[key] = nil }
                for id in ids {
                    let now = length(device, id)
                    #expect(now >= lengths["\(n) \(id)", default: 0], "seed \(seed)", sourceLocation: sourceLocation)
                    lengths["\(n) \(id)"] = now
                }
            }
        }

        _ = try record(on: mac, frames: 1_600)
        for step in 0..<14 {
            let n = random.below(2), device = devices[n]
            let meetings = device.library.stored().map(\.id).sorted()
            let id = meetings.isEmpty ? nil : meetings[random.below(meetings.count)]
            switch (random.below(12), id) {
            case (0, _): _ = try record(on: device, frames: 1_600, later: Double(step + 1) * 60)
            case (1, let id?): try device.change(id) { $0.notes += ($0.notes.isEmpty ? "" : "\n") + token() }
            case (2, let id?):
                if var run = device.library.minutes(id).randomElement(using: &random) {
                    run.minutes.summary += " " + token()
                    try device.library.save(run, in: id)
                } else {
                    try device.library.add(run("start", at: Double(step)), in: id)
                }
            case (3, let id?): try device.library.add(run("new result", at: Double(step + 1) * 10), in: id)
            case (4, let id?):
                if let transcript = device.library.transcripts(id).randomElement(using: &random) {
                    try device.library.correct(transcript.turns[0], of: transcript, to: transcript.turns[0].text + " " + token(), in: id)
                } else {
                    try device.library.add(turns(["start"]), in: id)
                }
            case (5, let id?):
                excused.formUnion(words(device, id).split(whereSeparator: \.isWhitespace).map(String.init))
                try delete(id, on: device)
            case (6, let id?):
                if FileManager.default.fileExists(atPath: device.library.audio(id, "system").path) {
                    try lengthen(device, id, to: length(device, id) + 32_000)
                }
            case (7, _):
                let syncer = device.syncer, count = Once(after: random.below(4))
                let run = Task {
                    try await syncer.run(busy: { _ in
                        if count.take() { withUnsafeCurrentTask { $0?.cancel() } }
                        return false
                    })
                }
                do { _ = try await run.value } catch is CancellationError {}
            default: try await device.sync()
            }
            check()
        }
        for _ in 0..<3 {
            try await mac.sync()
            check()
            try await phone.sync()
            check()
        }
        let before = try self.written()
        #expect(try await mac.sync() == Syncer.Report(), "seed \(seed)")
        #expect(try await phone.sync() == Syncer.Report(), "seed \(seed)")
        #expect(try self.written() == before, "seed \(seed)")
        for device in devices {
            let found = device.library.stored().map { words(device, $0.id) }.joined(separator: " ")
            let lost = written.subtracting(excused).filter { !found.contains($0) }
            #expect(lost.isEmpty, "seed \(seed)")
        }
        try FileManager.default.removeItem(at: base)
    }
}

/// True once: at once, or after it was asked `after` times.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var left: Int
    init(after: Int = 0) { left = after }
    func take() -> Bool {
        lock.withLock {
            left -= 1
            return left == -1
        }
    }
}

private struct Random: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
}
