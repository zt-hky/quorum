import Foundation
import Testing
@testable import QuorumCore

// One test per finding of the review of 0.2 (C1 to F1), each seen to fail before its fix.

func temporaryLibrary() throws -> Library {
    try Library(root: FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString)"))
}

private func object(_ data: Data) throws -> [String: Any] { try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]) }

@Suite struct SettingsSafetyTests {
    /// C3. The settings of 0.2 with one thing changed by a newer version.
    private func saved(_ change: (inout [String: Any]) -> Void) throws -> Data {
        var s = AppSettings()
        s.keywords = [Keyword("Airflow"), Keyword("dbt")]
        s.welcomed = true
        s.outputs = [Output(id: "folder", kind: "folder", name: "F", config: ["folder": "/tmp/v"])]
        var o = try object(JSONEncoder().encode(s))
        change(&o)
        return try JSONSerialization.data(withJSONObject: o)
    }

    @Test func oneUnknownValueCostsOnlyItself() throws {
        let s = AppSettings.load(try saved { $0["autoProcess"] = "whenCallEnds" })
        #expect(s.keywords.map(\.text) == ["Airflow", "dbt"] && s.welcomed && s.outputs.count == 1)
        #expect(s.autoProcess == .never)
    }

    @Test func oneUnknownItemCostsOnlyItself() throws {
        let s = AppSettings.load(try saved { o in
            var providers = o["providers"] as! [[String: Any]]
            providers[1]["kind"] = "telepathy"
            o["providers"] = providers
            o["keywords"] = (o["keywords"] as! [[String: Any]]) + [["text": 7]]
        })
        #expect(s.providers.map(\.id) == ["ollama", "openai", "anthropic"])
        #expect(s.keywords.count == 2 && s.welcomed)
    }

    @Test func theCallerLearnsThatSomethingWouldBeLost() throws {
        #expect(AppSettings.read(nil).isWhole)
        #expect(AppSettings.read(try saved { _ in }).isWhole)
        #expect(AppSettings.read(try saved { $0["version"] = nil }).isWhole)
        for damaged in [try saved { $0["autoProcess"] = "whenCallEnds" }, try saved { $0["version"] = AppSettings.current + 1 }, Data("junk".utf8)] {
            #expect(!AppSettings.read(damaged).isWhole)
        }
        // Saved again, it is of this version and whole.
        let again = try JSONEncoder().encode(AppSettings.load(try saved { $0["version"] = 99 }))
        #expect(AppSettings.read(again).isWhole)
    }

    /// D3
    @Test func aHostedModelBehindOllamaIsNotOnThisMac() {
        var p = LLMProvider.local
        for (model, isLocal) in [("qwen3.5:9b", true), ("gpt-oss:120b-cloud", false), ("qwen3.5:cloud", false), ("", true)] {
            p.model = model
            #expect(p.isLocal == isLocal && p.isLocalAddress)
        }
        p.model = "mine"
        p.hostedModel = "mine"
        #expect(!p.isLocal)
        p.model = "other"
        #expect(p.isLocal)
        p.sshHost = "gpu"
        #expect(!p.isLocal && !p.isLocalAddress)
    }

    /// D1
    @Test func aLinkMayNotSendToWhatIsNotSwitchedOn() throws {
        var s = AppSettings()
        s.engines = ["cohere-2", "groq-whisper"]
        s.writers = ["gemini"]
        #expect(s.unasked(engines: ["cohere-2", "groq-whisper"], writers: ["ollama", "gemini"]).isEmpty)
        #expect(s.unasked(engines: ["openai-transcribe"], writers: ["openai"]) == ["OpenAI gpt-transcribe", "OpenAI"])
        #expect(AppLink(URL(string: "quorum://process?engines=a,b&writers=")!) == .process("last", engines: ["a", "b"], writers: []))
        #expect(AppLink(URL(string: "quorum://open?id=x")!) == .open("x") && AppLink(URL(string: "quorum://erase")!) == nil)
    }
}

@Suite struct LibrarySafetyTests {
    /// A6
    @Test func aMeetingWithAnUnknownStateStaysInTheList() throws {
        let library = try temporaryLibrary()
        let m = try library.create(title: "Họp", app: nil)
        var o = try object(Data(contentsOf: library.folder(m.id).appending(path: "meeting.json")))
        o["state"] = "imported"
        o["sent"] = [["destination": "notion", "at": "2026-12-31T00:00:00Z"], ["destination": 7]]
        try JSONSerialization.data(withJSONObject: o).write(to: library.folder(m.id).appending(path: "meeting.json"))
        let found = try #require(library.stored().first)
        #expect(found.title == "Họp" && found.state == .recorded && found.sent.map(\.destination) == ["notion"])
    }

    /// A6
    @Test func audioWithoutReadableDetailsIsStillShown() throws {
        let library = try temporaryLibrary()
        let m = try library.create(title: "Họp", app: nil)
        try Wav.write([Int16](repeating: 9, count: 16_000), to: library.audio(m.id, "mic"))
        try Data("{broken".utf8).write(to: library.folder(m.id).appending(path: "meeting.json"))
        // A folder without sound or details is not a meeting.
        try FileManager.default.createDirectory(at: library.folder("empty"), withIntermediateDirectories: true)
        #expect(library.stored().map(\.id) == [m.id])
    }

    /// A6
    @Test func recoveringKeepsTheUnreadableDetails() throws {
        let library = try temporaryLibrary()
        let id = "2026-12-31-093045-ab12"
        try FileManager.default.createDirectory(at: library.folder(id), withIntermediateDirectories: true)
        try Wav.write([Int16](repeating: 9, count: 32_000), to: library.audio(id, "system"))
        try Data("{broken".utf8).write(to: library.folder(id).appending(path: "meeting.json"))
        let found = try #require(library.stored().first)
        #expect(Calendar.current.dateComponents([.year, .hour, .second], from: found.startedAt) == DateComponents(year: 2026, hour: 9, second: 45))
        let m = try library.recover(found)
        #expect(m.duration == 2 && m.state == .recorded && !m.waitsForPower && library.stored().map(\.id) == [id])
        #expect(try Data(contentsOf: library.folder(id).appending(path: "meeting.unreadable.json")) == Data("{broken".utf8))
    }

    /// A9
    @Test func peaksOfALongFileAreTheSameReadInParts() throws {
        let samples = (0..<sampleRate * 130 + 77).map { Int16($0 % 30_000) }, url = try temporaryLibrary().root.appending(path: "a.wav")
        try Wav.write(samples, to: url)
        #expect(try Wav.peaks(in: url) == Wav.peaks(of: samples))
    }

    /// A8
    @Test func namesOfARunningCallCanBeSavedAtAnyMoment() throws {
        var log = VoiceLog()
        #expect(log.upTo(5) == nil)
        log.present(["Lan", "Minh"], me: "Minh")
        log.speaking(["Lan"], at: 2)
        #expect(log.upTo(10)?.spans == [NamedSpan("Lan", 2, 10)])
        // The log itself goes on: the turn is one, not two.
        log.finish(at: 20)
        #expect(log.spans == [NamedSpan("Lan", 2, 20)])
    }

    /// C6
    @Test func aRunTheUserStoppedDoesNotStartByItself() throws {
        var m = Meeting(id: "m", title: "", startedAt: .now, app: nil)
        m.state = .recorded
        #expect(m.waitsForPower)
        m.stopped = true
        let library = try temporaryLibrary()
        try library.save(m)
        #expect(library.meeting("m")?.waitsForPower == false)
    }

    /// C7
    @Test func aLateSaveDoesNotBringADeletedMeetingBack() throws {
        let library = try temporaryLibrary()
        let m = try library.create(title: "Họp", app: nil)
        try FileManager.default.removeItem(at: library.folder(m.id))
        try? library.save(Transcript(engineID: "e", engineName: "e", seconds: 1, turns: []), in: m.id)
        try? library.save(MinutesRun(providerID: "p", name: "p", transcriptID: "e", seconds: 1, inputTokens: nil, outputTokens: nil,
                                     minutes: Minutes(title: "", summary: "s")), in: m.id)
        try? library.save([VoiceSample](), in: m.id)
        #expect(!FileManager.default.fileExists(atPath: library.folder(m.id).path))
    }

    /// D6
    @Test func whatIsHandedOverHoldsNoPrivateBookkeeping() throws {
        var m = Meeting(id: "m1", title: "Họp", startedAt: Date(timeIntervalSince1970: 0), app: "Zoom")
        m.speakerNames = ["s1": "Lan"]
        m.problems = ["OpenAI: key sk-1 refused"]
        m.sent = [.init(destination: "folder", link: "file:///Users/ai/x.md")]
        let handover = Handover(m, nil, nil)
        let meeting = try #require(try object(handover.payload())["meeting"] as? [String: Any])
        #expect(Set(meeting.keys) == ["id", "title", "startedAt", "duration", "app", "speakerNames"])
        let body = try RequestTemplate(url: "https://h.test", body: "json", template: "{{meeting.json}}").requests(handover, config: [:], secrets: [:])[0].body
        #expect(!body.contains("sk-1") && !body.contains("/Users/"))
    }
}

@Suite struct VersionTests {
    private func run(_ summary: String, _ actions: [Minutes.Action] = []) -> MinutesRun {
        MinutesRun(providerID: "ollama", name: "Ollama", transcriptID: "cohere-2", seconds: 1, inputTokens: nil, outputTokens: nil,
                   minutes: Minutes(title: "", summary: summary, actions: actions))
    }

    /// C1
    @Test func writingAgainKeepsEditedMinutesAsAVersion() throws {
        let library = try temporaryLibrary(), id = try library.create(title: "Họp", app: nil).id
        #expect(try library.add(run("one", [.init(task: "Gửi file"), .init(task: "Đặt phòng")]), in: id) == nil)
        // Not edited: replaced without a trace.
        #expect(try library.add(run("two", [.init(task: "Gửi file"), .init(task: "Đặt phòng")]), in: id) == nil)
        var mine = try #require(library.minutes(id).first)
        #expect(library.minutes(id).count == 1 && !mine.isEdited)
        mine.minutes.summary = "mine"
        mine.minutes.actions[0].done = true
        try library.save(mine, in: id)

        #expect(try library.add(run("three", [.init(task: "Đặt phòng"), .init(task: "gửi file.")]), in: id) == "ollama@1")
        let all = Dictionary(uniqueKeysWithValues: library.minutes(id).map { ($0.id, $0) })
        #expect(all["ollama@1"]?.minutes.summary == "mine" && all["ollama"]?.minutes.summary == "three")
        #expect(all["ollama"]?.minutes.actions.map(\.done) == [false, true] && all["ollama"]?.isEdited == false)

        // A version can be edited too, and a second one does not replace it.
        var old = try #require(all["ollama@1"])
        old.minutes.summary = "mine again"
        try library.save(old, in: id)
        var new = try #require(all["ollama"])
        new.minutes.summary = "mine too"
        try library.save(new, in: id)
        #expect(try library.add(run("four"), in: id) == "ollama@2")
        #expect(Set(library.minutes(id).map(\.minutes.summary)) == ["mine again", "mine too", "four"])
        #expect(VersionID.maker(of: "ollama@2") == "ollama" && VersionID.maker(of: "me@home") == "me@home")
    }

    /// C1: minutes of 0.2 do not say whether they were edited.
    @Test func minutesOfVersion02AreNeverOverwritten() throws {
        let library = try temporaryLibrary(), id = try library.create(title: "Họp", app: nil).id
        try library.add(run("old"), in: id)
        let file = library.folder(id).appending(path: "minutes/ollama.json")
        var o = try object(Data(contentsOf: file))
        o["edited"] = nil
        try JSONSerialization.data(withJSONObject: o).write(to: file)
        #expect(try library.add(run("new"), in: id) == "ollama@1")
        #expect(library.minutes(id).count == 2)
    }

    /// C2
    @Test func transcribingAgainKeepsACorrectedTranscript() throws {
        let library = try temporaryLibrary(), id = try library.create(title: "Họp", app: nil).id
        var t = Transcript(engineID: "cohere-2", engineName: "Cohere", seconds: 1, turns: [Turn(speaker: "me", words: [SpokenWord("dbt", 0, 1)])])
        try library.add(t, in: id)
        t.edited = true
        try library.save(t, in: id)
        #expect(try library.add(Transcript(engineID: "cohere-2", engineName: "Cohere", seconds: 1, turns: []), in: id) == "cohere-2@1")
        #expect(library.transcripts(id).first { $0.id == "cohere-2@1" }?.turns.count == 1)
    }

    /// C2: a link or an automatic run was not told to replace what the user corrected.
    @Test func whatTheUserEditedStaysInUseUnlessTheyAskedForANewOne() {
        var m = Meeting(id: "m", title: "", startedAt: .now, app: nil)
        m.use(transcript: "a", kept: nil, keepingEdits: false)
        #expect(m.transcriptID == "a")
        var asked = m
        asked.use(transcript: "a", kept: "a@1", keepingEdits: false)
        #expect(asked.transcriptID == "a")
        m.use(transcript: "a", kept: "a@1", keepingEdits: true)
        #expect(m.transcriptID == "a@1")
        m.use(transcript: "b", kept: nil, keepingEdits: true)
        #expect(m.transcriptID == "a@1")
        m.use(transcript: "b", kept: nil, keepingEdits: false)
        #expect(m.transcriptID == "b")
        (m.minutesID, m.minutesPicked) = ("w", true)
        m.use(minutes: "x", kept: nil, keepingEdits: false)
        #expect(m.minutesID == "w")
        // The same AI again: its new result is what the user asked for, also when an earlier version was picked.
        m.minutesID = "w@1"
        m.use(minutes: "w", kept: nil, keepingEdits: true)
        #expect(m.minutesID == "w@1")
        m.use(minutes: "w", kept: nil, keepingEdits: false)
        #expect(m.minutesID == "w" && m.uses(minutesBy: "w"))
    }
}

@Suite struct HandingTests {
    /// C4
    @Test func anOutputGetsAMeetingOnceAndNotWithoutItsMinutes() {
        let output = Output(id: "notion", kind: "notion", name: "Notion", events: [.written])
        var m = Meeting(id: "m", title: "", startedAt: .now, app: nil)
        #expect(output.isDue(m, hasMinutes: true, askedForMinutes: true) && output.isDue(m, hasMinutes: false, askedForMinutes: false))
        // The writer failed: half a document stays here.
        #expect(!output.isDue(m, hasMinutes: false, askedForMinutes: true))
        m.sent = [.init(destination: "notion")]
        #expect(!output.isDue(m, hasMinutes: true, askedForMinutes: true))
        m.sent = [.init(destination: "notion", withoutMinutes: true)]
        #expect(output.isDue(m, hasMinutes: true, askedForMinutes: true) && !output.isDue(m, hasMinutes: false, askedForMinutes: false))
        #expect(!Output(kind: "notes", name: "n").isDue(m, hasMinutes: true, askedForMinutes: false))
    }

    /// C5
    @Test func twoMeetingsOfOneDayGetTwoFiles() throws {
        let folder = try temporaryLibrary().root
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 0, minute: 5))!
        func meeting(_ id: String, _ minutes: Double) -> Meeting { Meeting(id: id, title: "Google Meet: call", startedAt: day.addingTimeInterval(minutes * 60), app: nil) }
        var files: [URL] = []
        for m in [meeting("a-1111", 0), meeting("b-2222", 60), meeting("c-3333", 60), meeting("d-4444", 60)] {
            files.append(MarkdownFolder.file(for: m, in: folder, previous: nil))
            try Data(m.id.utf8).write(to: files.last!)
        }
        #expect(files.map(\.lastPathComponent) == ["2026-12-31 Google Meet- call.md", "2026-12-31 01.05 Google Meet- call.md",
                                                   "2026-12-31 01.05 Google Meet- call 3333.md", "2026-12-31 01.05 Google Meet- call 4444.md"])
        // Sent again, also with only the link that 0.2 kept, it stays in its file.
        for sent in [Meeting.Sent(destination: "folder", externalID: files[0].path), .init(destination: "folder", link: files[0].absoluteString)] {
            #expect(MarkdownFolder.file(for: meeting("a-1111", 0), in: folder, previous: sent).path == files[0].path)
        }
    }

    @Test func outputsThatSyncElsewhereAreKnown() {
        func leaves(_ kind: String, _ folder: String = "") -> Bool { Output(kind: kind, name: "x", config: ["folder": folder]).mayLeaveThisMac }
        #expect(leaves("notes") && leaves("reminders") && leaves("command") && leaves("hub") && leaves("notion"))
        func leaves(to url: String) -> Bool { Output(kind: "http", name: "x", request: RequestTemplate(url: url)).mayLeaveThisMac }
        #expect(leaves(to: "https://h.test") && leaves(to: "{{secret.url}}") && !leaves(to: "http://localhost:5678/h?t={{config.t}}"))
        let home = URL.homeDirectory.path
        #expect(leaves("folder", home + "/Library/Mobile Documents/com~apple~CloudDocs/Notes") && leaves("folder", home + "/Library/CloudStorage/OneDrive-X/Notes"))
        #expect(leaves("folder", home + "/Dropbox/Notes") && !leaves("folder", "/tmp/Notes"))
        #expect(leaves("folder", home + "/Dropbox (Acme)/Notes") && leaves("folder", home + "/My Drive/Notes") && leaves("folder", home + "/OneDrive - Acme"))
    }
}

@Suite struct ReviewFixTests {
    @Test func aKeyGoesOnlyToTheHostItWasSavedFor() throws {
        var s = AppSettings()
        let i = try #require(s.providers.firstIndex { $0.id == "openai" })
        // A key of 0.2 counts for the address in use at the first start, and only then.
        s.adoptKeys { $0 == "openai" }
        func account(_ id: String, _ place: String, saved: String = "openai") throws -> String? { try s.keyAccount(id, at: place) { $0 == saved } }
        #expect(try account("openai", "api.openai.com") == "openai")
        #expect(try account("openai-transcribe", "api.openai.com") == "openai")
        #expect(try account("gemini", "generativelanguage.googleapis.com") == nil)
        s.providers[i].baseURL = "https://llm.acme.co/v1"
        s.adoptKeys { _ in true }
        #expect(throws: ServiceError.self) { try account("openai", s.providers[i].keyPlace) }
        s.keyChanged("openai", saved: true)
        #expect(try account("openai", s.providers[i].keyPlace) == "openai")
        #expect(throws: ServiceError.self) { try account("openai-transcribe", "api.openai.com") }
        // Through another machine it is another place.
        s.providers[i].sshHost = "gpu"
        #expect(throws: ServiceError.self) { try account("openai", s.providers[i].keyPlace) }
        s.keyChanged("openai", saved: false)
        #expect(s.keyHosts == [:])
    }

    @Test func plainHTTPStaysOnTheOwnNetwork() throws {
        for base in ["http://203.0.113.5:8000/v1", "http://api.example.com"] {
            #expect(throws: ServiceError.self) { try HTTP.url(base, "/chat/completions") }
        }
        #expect(try HTTP.url("http://192.168.1.4:8000/v1/", "/models").absoluteString == "http://192.168.1.4:8000/v1/models")
    }

    @Test func aDeletedMeetingLeavesNoCopies() throws {
        let library = try temporaryLibrary()
        let meeting = try library.create(title: "Họp", app: nil)
        try library.queueForHub(meeting, content: "# Họp", machine: "mac")
        let mail = Library.mailFolder(meeting.id)
        try FileManager.default.createDirectory(at: mail, withIntermediateDirectories: true)
        try library.delete(meeting.id)
        #expect(!FileManager.default.fileExists(atPath: mail.path))
        #expect(!FileManager.default.fileExists(atPath: library.outbox.appending(path: "\(meeting.id).json").path))

        var deliveries = Deliveries()
        deliveries.record(.init(output: "o", meeting: meeting.id, error: "Họp"))
        deliveries.record(.init(output: "o", meeting: "other"))
        deliveries.wait(.init(id: "1", output: "o", meeting: meeting.id), output: "o", meeting: meeting.id)
        deliveries.forget(meeting.id)
        #expect(deliveries.log.map(\.meeting) == ["other"] && deliveries.queue.isEmpty)
    }

    @Test func aNegativeContentLengthIsNoRequest() {
        #expect(LoopbackServer.parse(Data("POST /x HTTP/1.1\r\nContent-Length: -1\r\n\r\nabc".utf8)) == nil)
    }

    @Test func textForXMLHasNoForbiddenCharacters() {
        #expect(MeetingDocument.xml("a\u{FFFE}b\u{FFFF}c\u{1}") == "abc")
    }
}

/// Part of the serial suite: the stub has one queue of replies.
extension ClientTests {
    /// D2
    @Test func stoppingAGeminiRunStillDeletesTheAudio() async throws {
        let http = Stub.http([
            (200, ["X-Goog-Upload-URL": "https://up.test/x"], ""),
            (200, [:], #"{"file":{"uri":"https://g/files/abc","name":"files/abc"}}"#),
            (-1, [:], ""),
            (200, [:], "{}"),
        ])
        let run = Task { try await CloudTranscriber(http: http).transcribe(CloudEngine.presets[0], key: "k", flac: Data([1]), duration: 1, languages: [], vocabulary: []) }
        while Stub.calls.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
        run.cancel()
        await #expect(throws: (any Error).self) { try await run.value }
        #expect(Stub.calls.last?.request.httpMethod == "DELETE")
    }

    /// D2
    @Test func audioThatCouldNotBeDeletedIsDeletedAtTheNextStart() async throws {
        let library = try temporaryLibrary()
        let started = (200, ["X-Goog-Upload-URL": "https://up.test/x"], "")
        let http = Stub.http([started, (500, [:], "{}"), (503, [:], "{}"), (200, [:], "{}")])
        await #expect(throws: ServiceError.self) {
            try await CloudTranscriber(http: http, uploads: Uploads(library: library))
                .transcribe(CloudEngine.presets[0], key: "k", flac: Data([1]), duration: 1, languages: [], vocabulary: [])
        }
        // Named by this app, so it is known even though the upload was never answered.
        let name = try #require((object(Stub.calls[0].body)["file"] as? [String: Any])?["name"] as? String)
        #expect(name.wholeMatch(of: #/files\/[a-z0-9-]{1,40}/#) != nil)
        let next = Uploads(library: library)
        #expect(next.files.map(\.engine) == ["gemini-transcribe"])
        await CloudTranscriber(http: http, uploads: next).deleteLeftovers { _, _ in "k" }
        #expect(Stub.calls.last?.request.httpMethod == "DELETE" && Stub.calls.last?.request.url?.path() == "/v1beta/\(name)")
        #expect(next.files.isEmpty && Uploads(library: library).files.isEmpty)
    }

    // MARK: Nothing leaves this Mac, and the ledger

    @Test func nothingLeavesWhicheverClientAsks() async throws {
        let gate = Gate(nothingLeaves: true), http = Stub.http([], gate: gate)
        let online = LLMProvider(name: "x", kind: .openAI, baseURL: "https://api.test/v1", model: "m")
        var tunnel = online
        (tunnel.baseURL, tunnel.sshHost) = ("http://127.0.0.1:9", "gpu")
        await #expect(throws: ServiceError.self) { try await LLMClient(http: http).ask(online, key: "", system: "", user: "") }
        await #expect(throws: ServiceError.self) { try await LLMClient(http: http).ask(tunnel, key: "", baseURL: "http://127.0.0.1:9", system: "", user: "") }
        await #expect(throws: ServiceError.self) { try await LLMClient(http: http).models(online, key: "") }
        for engine in CloudEngine.presets {
            await #expect(throws: ServiceError.self) {
                try await CloudTranscriber(http: http).transcribe(engine, key: "k", flac: Data(), duration: 1, languages: [], vocabulary: [])
            }
        }
        await #expect(throws: ServiceError.self) { try await NotionClient(http: http).publish(title: "", markdown: "", in: .page("p"), updating: nil, token: "") }
        await #expect(throws: ServiceError.self) { try await NotionMCP(http: http) { _ in "t" }.search("") }
        await #expect(throws: ServiceError.self) {
            try await OAuth(http: http).signIn(to: NotionMCP.server, name: "", clientID: nil) { _ in Issue.record("the browser opened") }
        }
        await #expect(throws: ServiceError.self) { try await OllamaClient(http: http).pull("m", from: "https://ollama.test") { _ in } }
        let delivery = await HTTPDelivery(http: http).send([Outgoing(method: "POST", url: "https://h.test", headers: [], body: "x")], id: "d")
        #expect(delivery.done == 0 && !delivery.retryable && delivery.error?.contains("h.test") == true)
        #expect(Stub.calls.isEmpty && gate.ledger.entries.isEmpty)
    }

    @Test func thisMacStaysAllowedAndIsNotInTheLedger() async throws {
        let gate = Gate(nothingLeaves: true)
        let http = Stub.http([(200, [:], "{}"), (200, [:], #"{"message":{"content":"x"}}"#), (200, [:], "ok")], gate: gate)
        #expect(try await LLMClient(http: http).ask(.local, key: "", system: "", user: "").text == "x")
        #expect(await HTTPDelivery(http: http).send([Outgoing(method: "POST", url: "http://localhost:5678/h", headers: [], body: "x")], id: "d").done == 1)
        #expect(gate.ledger.entries.isEmpty)
        for host in ["localhost", "127.0.0.1", "127.8.8.8", "::1", "[::1]", "LOCALHOST"] { #expect(Gate.isThisMac(host)) }
        for host in ["127.0.0.1.evil.test", "127.evil.test.x", "192.168.1.4", "nas.local", "", "127.0.0.999"] { #expect(!Gate.isThisMac(host)) }
        #expect(!Gate.isThisMac(nil))
    }

    /// D3
    @Test func anOllamaThatPassesTheTextOnCountsAsLeaving() async throws {
        let shown = (200, [String: String](), #"{"remote_model":"gpt-oss:120b","remote_host":"https://ollama.com:443"}"#)
        let closed = Gate(nothingLeaves: true)
        await #expect(throws: ServiceError.self) { try await LLMClient(http: Stub.http([shown], gate: closed)).ask(.local, key: "", system: "secret", user: "") }
        #expect(Stub.calls.count == 1 && !String(decoding: Stub.calls[0].body, as: UTF8.self).contains("secret"))
        // No answer is no permission.
        await #expect(throws: ServiceError.self) { try await LLMClient(http: Stub.http([(500, [:], "{}")], gate: closed)).ask(.local, key: "", system: "", user: "") }
        #expect(Stub.calls.count == 1)
        let open = Gate()
        _ = try await LLMClient(http: Stub.http([shown, (200, [:], #"{"message":{"content":"x"}}"#)], gate: open)).ask(.local, key: "", system: "", user: "")
        #expect(open.ledger.entries.map(\.place) == ["ollama.com"] && open.ledger.entries.first?.content == .transcript)
    }

    @Test func aCloudNameLeavesWhateverOllamaSaysOfIt() async throws {
        var cloud = LLMProvider.local
        cloud.model = "gpt-oss:120b-cloud"
        await #expect(throws: ServiceError.self) { try await LLMClient(http: Stub.http([], gate: Gate(nothingLeaves: true))).ask(cloud, key: "", system: "secret", user: "") }
        #expect(Stub.calls.isEmpty)
        let open = Gate()
        _ = try await LLMClient(http: Stub.http([(200, [:], #"{"message":{"content":"x"}}"#)], gate: open)).ask(cloud, key: "", system: "", user: "")
        #expect(open.ledger.entries.map(\.place) == ["ollama.com"])
    }

    @Test func aModelThatTurnsOutToBeHostedGetsNoMeeting() async throws {
        var plain = LLMProvider.local
        plain.model = "minutes"
        let http = Stub.http([(200, [:], #"{"remote_host":"","remote_model":""}"#), (200, [:], #"{"remote_host":"https://ollama.com:443"}"#)])
        try await LLMClient(http: http).checkStays(plain)
        let hosted = await #expect(throws: LLMClient.Hosted.self) { try await LLMClient(http: http).checkStays(plain) }
        #expect(hosted?.host == "ollama.com" && Stub.calls.count == 2)
    }

    @Test func aNotionTitleIsNotALookUp() async throws {
        let gate = Gate()
        func text(_ s: String) -> (Int, [String: String], String) { (200, [:], #"{"result":{"content":[{"type":"text","text":"\#(s)"}]}}"#) }
        let http = Stub.http([(200, [:], #"{"result":{"tools":[{"name":"notion-update-page"}]}}"#), text("ok"), text("ok")], meeting: "m1", gate: gate)
        _ = try await NotionMCP(http: http) { _ in "t" }.publish(title: "Họp kín", full: "x", short: "x", transcript: nil,
                                                                 into: NotionPlace(id: "p", title: "", isDatabase: false), updating: ("page", nil))
        #expect(gate.ledger.entries.first { $0.content == .lookup }?.bytes == Stub.calls[0].body.count)
    }

    @Test func aRedirectIsJudgedLikeARequest() async throws {
        let gate = Gate(nothingLeaves: true)
        let away = try await LoopbackServer(port: 0) { _ in .init(307, headers: ["Location": "http://quorum.invalid/x"]) }
        defer { away.stop() }
        let local = LLMProvider(name: "x", kind: .openAI, baseURL: "http://127.0.0.1:\(away.port)", model: "m")
        let error = await #expect(throws: ServiceError.self) { try await LLMClient(http: HTTP(gate: gate)).ask(local, key: "", system: "", user: "") }
        #expect(error?.message.contains("307") == true)
        // With the way open it is followed, and found in the ledger only when it got out.
        gate.nothingLeaves = false
        await #expect(throws: ServiceError.self) { try await LLMClient(http: HTTP(gate: gate)).ask(local, key: "", system: "", user: "") }
        #expect(gate.ledger.entries.allSatisfy { $0.place == "quorum.invalid" })
    }

    @Test func theLedgerSaysWhatWentWhereAndNothingOfIt() async throws {
        let gate = Gate(), seen = Uploads(library: try temporaryLibrary())
        let http = Stub.http([(200, ["X-Goog-Upload-URL": "https://up.test/x"], ""), (200, [:], #"{"file":{"uri":"u","name":"files/a"}}"#), (200, [:], "{}"), (200, [:], "{}"),
                              (200, [:], #"{"choices":[{"message":{"content":"x"}}]}"#), (200, [:], "ok")], meeting: "m1", gate: gate)
        _ = try await CloudTranscriber(http: http, uploads: seen).transcribe(CloudEngine.presets[0], key: "KEY", flac: Data(count: 9000), duration: 1, languages: [], vocabulary: [])
        _ = try await LLMClient(http: http).ask(LLMProvider(name: "x", kind: .openAI, baseURL: "https://api.test/v1", model: "m"), key: "KEY", system: "", user: "bí mật")
        _ = await HTTPDelivery(http: http).send([Outgoing(method: "POST", url: "https://h.test/TOKEN", headers: [], body: "bí mật")], id: "d", content: .minutes)
        let entries = gate.ledger.entries
        #expect(entries.contains { $0.content == .audio && $0.place == "up.test" && $0.bytes == 9000 && $0.meeting == "m1" })
        #expect(entries.suffix(2).map(\.content) == [.transcript, .minutes] && entries.suffix(2).map(\.place) == ["api.test", "h.test"])
        let text = String(decoding: try JSONEncoder().encode(gate.ledger), as: UTF8.self)
        #expect(!text.contains("bí mật") && !text.contains("KEY") && !text.contains("TOKEN"))
    }

    /// F1
    @Test func aNotionPageWithoutATitleIsNamedInTheLanguageOfTheApp() async throws {
        let http = Stub.http([(200, [:], "{}")])
        let (_, name) = try await NotionClient(http: http).resolve("0123456789abcdef0123456789abcdef", token: "t")
        #expect(name == "Notion page")
    }
}
