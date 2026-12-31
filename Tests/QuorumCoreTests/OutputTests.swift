import Foundation
import Testing
@testable import QuorumCore

private func meeting() -> Meeting {
    var m = Meeting(id: "m1", title: "Họp \"tuần\" & {{secret.token}}", startedAt: Date(timeIntervalSince1970: 0), app: "Google Meet")
    m.duration = 600
    m.speakerNames = ["s1": "Lan"]
    return m
}

private let minutes = Minutes(title: "", summary: "Chốt\n\"thứ sáu\" <!channel>", decisions: [.init("Phát hành")],
                              actions: [.init(task: "Gửi file", owner: "Lan", due: "thứ sáu", dueDate: "1970-01-09"), .init(task: "Đặt phòng")])

private func json(_ text: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

@Suite struct MigrationTests {
    @Test func everySwitchOfVersion02BecomesAnOutput() throws {
        let old = Data(#"""
        {"destinations":{"notionOn":true,"notionAuto":true,"notionParent":"https://notion.so/x","hubName":"Kho","hubOn":true,"hubAuto":false,
        "folderOn":false,"folderAuto":true,"folder":"/tmp/v","webhookOn":true,"webhookAuto":false,"webhook":"https://h.test/x?k=1",
        "commandOn":true,"commandAuto":true,"command":"cat"}}
        """#.utf8)
        let outputs = AppSettings.load(old).outputs
        #expect(outputs.map(\.id) == ["notion", "hub", "folder", "webhook", "command"])
        #expect(outputs.map(\.isOn) == [true, true, false, true, true] && outputs.map(\.isAuto) == [true, false, true, false, true])
        #expect(outputs[0].config["parent"] == "https://notion.so/x" && outputs[0].account("token") == "notion")
        #expect(outputs[1].kind == "hub" && outputs[1].name == "Kho")
        #expect(outputs[2].config["folder"] == "/tmp/v")
        #expect(outputs[3].request?.url == "https://h.test/x?k=1" && outputs[3].request?.body == "default" && outputs[3].request?.sign == false)
        #expect(outputs[4].config["command"] == "cat")
        // Saved again, the outputs stay and are not made a second time.
        var settings = AppSettings.load(old)
        settings.outputs.removeAll { $0.id == "command" }
        #expect(AppSettings.load(try JSONEncoder().encode(settings)).outputs == settings.outputs)
    }

    @Test func theHubStaysHiddenWithoutAName() {
        #expect(AppSettings.load(Data(#"{"destinations":{"hubOn":true,"hubName":""}}"#.utf8)).outputs.isEmpty)
    }

    @Test func anOutputThatCannotBeReadIsDroppedAlone() {
        let saved = Data(#"{"welcomed":true,"outputs":[{"id":"a","kind":"hologram","isOn":true,"extra":1},{"kind":"folder"},7,{"id":"b","kind":"http","request":{"url":"u","later":true}}]}"#.utf8)
        let settings = AppSettings.load(saved)
        #expect(settings.welcomed && settings.outputs.map(\.id) == ["a", "b"] && settings.outputs[1].request?.method == "POST")
    }
}

@Suite struct TemplateTests {
    private let handover = Handover(meeting(), minutes, nil)

    private func render(_ template: RequestTemplate, secrets: [String: String] = [:], config: [String: String] = [:], masked: Bool = false) throws -> [Outgoing] {
        try template.requests(handover, config: config, secrets: secrets, masked: masked)
    }

    @Test func jsonBodiesEscapeInsideQuotesAndInsertValuesOutside() throws {
        let body = try render(RequestTemplate(url: "https://h.test", body: "json", template: #"""
            {"t": "Về: {{ title }}", "s": "{{summary|slack}}", "a": {{actions}}, "d": {{decisions}}, "q": {{questions}}, "n": {{duration}},
             "none": {{config.project}}, "cut": "{{summary|truncate:4}}", "esc": "a\"{{title|truncate:2}}"}
            """#), config: ["project": "p1"])[0].body
        let o = try json(body)
        // Text said in a meeting is never read as a placeholder.
        #expect(o["t"] as? String == "Về: Họp \"tuần\" & {{secret.token}}")
        #expect(o["s"] as? String == "Chốt\n\"thứ sáu\" &lt;!channel&gt;")
        #expect((o["a"] as? [[String: Any]])?.first?["dueDate"] as? String == "1970-01-09")
        #expect(o["d"] as? [String] == ["Phát hành"] && o["q"] as? [String] == [] && o["n"] as? Int == 600)
        #expect(o["none"] as? String == "p1" && o["cut"] as? String == "Chốt" && o["esc"] as? String == "a\"Họ")
    }

    @Test func emptyValuesOnTheirOwnAreNull() throws {
        let empty = Handover(meeting(), nil, nil)
        let body = try RequestTemplate(url: "https://h.test", body: "json", template: #"{"s": {{summary}}}"#).requests(empty, config: [:], secrets: [:])[0].body
        #expect(try json(body)["s"] is NSNull)
    }

    @Test func addressesAreEncodedAndASecretAddressGoesInAsItIs() throws {
        let r = try render(RequestTemplate(url: "https://h.test/bot{{secret.token}}/x?q={{title|truncate:6}}&c={{config.c}}",
                                           headers: [.init("Authorization", "Bearer {{secret.token}}"), .init("X-Title", "{{summary}}")]),
                           secrets: ["token": "12:a/b"], config: ["c": "a b"])[0]
        #expect(r.url == "https://h.test/bot12:a%2Fb/x?q=H%E1%BB%8Dp%20%22t&c=a%20b")
        #expect(r.headers.first { $0.name == "Authorization" }?.value == "Bearer 12:a/b")
        #expect(r.headers.first { $0.name == "X-Title" }?.value == "Chốt \"thứ sáu\" <!channel>")
        #expect(try render(RequestTemplate(url: "{{secret.url}}?wait=true"), secrets: ["url": "https://s.test/a/b"])[0].url == "https://s.test/a/b?wait=true")
    }

    @Test func previewsShowSecretsByNameOnly() throws {
        var template = Preset.telegram.request
        template.headers = [.init("X", "{{secret.key}}")]
        let shown = try render(template, secrets: ["token": "SECRET", "key": "SECRET"], config: ["chat_id": "7"], masked: true)[0]
        #expect(!(shown.preview + shown.curl).contains("SECRET") && shown.url == "https://api.telegram.org/bot<token>/sendRichMessage")
        #expect(shown.curl.hasPrefix("curl -X POST 'https://api.telegram.org/bot<token>/sendRichMessage'"))
        #expect(Outgoing(method: "POST", url: "u", headers: [], body: "it's").curl.hasSuffix(#"--data-binary 'it'\''s'"#))
    }

    @Test func mistakesAreRefusedBeforeSending() {
        for (template, body) in [("json", "{\"a\": \"{{nope}}\"}"), ("json", "{\"a\": {{title}}"), ("json", "{\"a\": {{secret.missing}}}"), ("text", "{{title|shout}}")] {
            #expect(throws: ServiceError.self) { try render(RequestTemplate(url: "https://h.test", body: template, template: body)) }
        }
    }

    @Test(arguments: Preset.allCases) func everyPresetRendersTheSample(_ preset: Preset) throws {
        let secrets = ["url": "https://h.test/x", "token": "t"]
        let requests = try preset.request.requests(.sample, config: ["chat_id": "-1"], secrets: secrets)
        #expect(requests.count == 1 && requests[0].url.hasPrefix("https://"))
        #expect((try? json(requests[0].body)) != nil || preset == .webhook && preset.request.url == requests[0].url)
    }

    @Test func theDefaultBodyIsTheOldPayloadWithAVersion() throws {
        let o = try json(String(decoding: handover.payload(), as: UTF8.self))
        #expect(Set(o.keys) == ["schema_version", "event", "meeting", "minutes", "markdown"])
        #expect(o["event"] as? String == "minutes.ready" && (o["meeting"] as? [String: Any])?["id"] as? String == "m1")
    }

    @Test func longMinutesAreSentInPartsThatKeepHeadingsWithTheirText() throws {
        let text = "## A\n\n- một\n- hai\n\n## B\n\n- ba"
        #expect(RequestTemplate.chunks(text, limit: 22) == ["## A\n\n- một\n- hai", "## B\n\n- ba"])
        let parts = RequestTemplate.chunks(String(repeating: "abcd ", count: 50), limit: 40)
        #expect(parts.allSatisfy { $0.count <= 40 } && parts.joined(separator: " ").split(separator: " ").count == 50)
        var zalo = Preset.zalo.request
        zalo.split = 60
        let many = try zalo.requests(handover, config: ["chat_id": "1"], secrets: ["token": "t"])
        #expect(many.count > 1 && many.allSatisfy { (try? json($0.body))?["chat_id"] as? String == "1" })
    }

    @Test func leftOutPartsDoNotLeave() {
        var output = Output(kind: "http", name: "x", leftOut: ["notes", "actions", "transcript"])
        var m = meeting()
        m.notes = "riêng"
        let (picked, chosen, transcript) = output.pick(m, minutes, Transcript(engineID: "e", engineName: "e", seconds: 1, turns: []))
        #expect(picked.notes.isEmpty && chosen?.actions == [] && chosen?.decisions.count == 1 && transcript == nil)
        output.leftOut = []
        #expect(output.pick(m, minutes, nil).0.notes == "riêng")
    }

    @Test func secretsStayWithTheHostTheyWereGivenFor() {
        #expect(Preset.telegram.request.host == "api.telegram.org" && Preset.slack.request.host == "{{secret.url}}")
        #expect(Preset.telegram.request.secretNames == ["token"] && Preset.telegram.request.configNames == ["chat_id"])
        #expect(RequestTemplate(url: "https://a.test/x", sign: true).secretNames == ["signing"])
    }
}

@Suite struct DeliveryTests {
    /// The example published with Standard Webhooks.
    @Test func signatureMatchesThePublishedExample() throws {
        let signature = try StandardWebhooks.signature(id: "msg_p5jXN8AQM9LWM0D4loKWxJek", timestamp: 1_614_265_330,
                                                       body: Data(#"{"test": 2432232314}"#.utf8), secret: "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw")
        #expect(signature == "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE=")
        #expect(throws: ServiceError.self) { try StandardWebhooks.signature(id: "a", timestamp: 1, body: Data(), secret: "whsec_?!") }
    }

    @Test func aFewRetriesThenItIsTheUsersTurn() {
        #expect((1...4).map { Deliveries.delay(afterAttempt: $0) } == [5, 30, 120, nil])
        #expect(Deliveries.delay(afterAttempt: 1, retryAfter: 60) == 60 && Deliveries.delay(afterAttempt: 1, retryAfter: 1) == 5)
        var deliveries = Deliveries()
        for i in 0..<80 { deliveries.record(.init(output: "o", meeting: "\(i)")) }
        #expect(deliveries.log.count == 50 && deliveries.log.last?.meeting == "79")
    }

    @Test func onlyPrivateHostsMayUsePlainHTTP() throws {
        for good in ["https://example.com/x", "http://localhost:5678/h", "http://127.0.0.1/h", "http://192.168.1.4/h", "http://nas.local/h", "http://server:5678/h"] {
            _ = try HTTPDelivery.address(good)
        }
        for bad in ["http://example.com", "ftp://example.com", "https://", "http://8.8.8.8", "http://172.32.0.1"] {
            #expect(throws: ServiceError.self) { try HTTPDelivery.address(bad) }
        }
        #expect(HTTPDelivery.staysOnHost(URL(string: "http://a.test"), URL(string: "https://a.test/b")))
        #expect(!HTTPDelivery.staysOnHost(URL(string: "https://a.test"), URL(string: "https://b.test")))
        #expect(!HTTPDelivery.staysOnHost(URL(string: "https://a.test"), URL(string: "http://a.test")))
    }
}

/// Part of the serial suite: the stub has one queue of replies.
extension ClientTests {
    private var requests: [Outgoing] {
        ["một", "hai"].map { Outgoing(method: "POST", url: "https://h.test/x", headers: [.init("Content-Type", "application/json")], body: $0) }
    }

    @Test func aDeliveryGoesOnWhereItStopped() async {
        let http = Stub.http([(200, [:], "ok"), (503, ["Retry-After": "90"], "later"), (200, [:], #"{"url":"https://h.test/done"}"#)])
        let delivery = HTTPDelivery(http: http)
        let first = await delivery.send(requests, id: "d", signing: "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw")
        #expect(first.done == 1 && first.retryable && first.retryAfter == 90 && first.error != nil)
        let second = await delivery.send(requests, from: first.done, id: "d")
        #expect(second.done == 2 && second.error == nil && second.link == "https://h.test/done")
        #expect(Stub.calls.map { String(decoding: $0.body, as: UTF8.self) } == ["một", "hai", "hai"])
        // The same request keeps its ID, so the receiver can tell a retry.
        #expect(Stub.calls.map { $0.request.value(forHTTPHeaderField: "Idempotency-Key") } == ["msg_d_0", "msg_d_1", "msg_d_1"])
        #expect(Stub.calls[0].request.value(forHTTPHeaderField: "webhook-id") == "msg_d_0")
        #expect(Stub.calls[0].request.value(forHTTPHeaderField: "webhook-signature")?.hasPrefix("v1,") == true)
        #expect(Stub.calls[2].request.value(forHTTPHeaderField: "webhook-signature") == nil)
    }

    @Test(arguments: [(400, "{}", false), (401, "{}", false), (408, "{}", true), (429, "{}", true), (500, "{}", true),
                      (200, #"{"ok":false,"description":"chat not found TOKEN"}"#, false), (200, #"{"errors":[{"message":"x"}]}"#, false)])
    func failuresSayWhetherToTryAgain(_ status: Int, _ body: String, _ retryable: Bool) async {
        let result = await HTTPDelivery(http: Stub.http([(status, [:], body)])).send([requests[0]], id: "d", secrets: ["TOKEN"])
        #expect(result.done == 0 && result.retryable == retryable)
        #expect(result.error?.contains("h.test") == true && result.error?.contains("TOKEN") == false && !result.reply.contains("TOKEN"))
    }
}

@Suite struct AppleTests {
    @Test func notesGetHeadingsListsAndBoxes() {
        var done = minutes
        done.actions[1].done = true
        let html = NotesHTML.document(meeting(), minutes: done, transcript: nil)
        #expect(html.hasPrefix("<h1>Họp \"tuần\" &amp; {{secret.token}}</h1>"))
        #expect(html.contains("<h2>Decisions</h2>\n<ul><li>Phát hành</li></ul>"))
        #expect(html.contains("<div>☐ Gửi file (Lan, due thứ sáu)</div><div>☑ Đặt phòng</div>"))
        #expect(html.contains("&lt;!channel&gt;") && !html.contains("<!channel>") && !html.contains("Transcript"))
    }

    @Test func tasksBecomeReminders() {
        let items = ReminderItem.from(meeting(), minutes)
        #expect(items.map(\.title) == ["Gửi file", "Đặt phòng"])
        #expect(items[0].due == DateComponents(year: 1970, month: 1, day: 9) && items[1].due == nil)
        #expect(items[0].notes.hasPrefix("Lan\ndue thứ sáu\n") && items[0].notes.hasSuffix("quorum://open?id=m1"))
        #expect(ReminderItem.from(meeting(), minutes, onlyFor: "lan").map(\.title) == ["Gửi file"])
    }

    @Test func sendingAgainUpdatesTheSameReminders() {
        let items = ReminderItem.from(meeting(), minutes)
        #expect(ReminderItem.match(items, to: []) == [nil, nil])
        #expect(ReminderItem.match(items, to: [("b", "Đặt phòng"), ("a", "Gửi file")]) == ["a", "b"])
        // A reworded task keeps its reminder.
        #expect(ReminderItem.match(items, to: [("a", "Gửi tệp"), ("b", "Đặt phòng")]) == ["a", "b"])
        #expect(ReminderItem.match(items, to: [("b", "Đặt phòng")]) == [nil, "b"])
    }

    @Test func onlyRealDaysAreDueDates() throws {
        #expect(Markdown.day("2027-02-28") != nil)
        for bad in ["2027-02-29", "thứ sáu", "2027-1", "27-01-01", ""] { #expect(Markdown.day(bad) == nil) }
        let reply = #"{"summary":"s","actions":[{"task":"a","due":"mai","dueDate":"2027-01-02"},{"task":"b","dueDate":"next week"}]}"#
        #expect(try MinutesWriter.parse(reply, duration: 1).actions.map(\.dueDate) == ["2027-01-02", nil])
    }

    @Test func obsidianPropertiesAreQuoted() {
        let front = Markdown.frontMatter(meeting(), transcript: nil)
        #expect(front.hasPrefix("---\ntitle: \"Họp \\\"tuần\\\" & {{secret.token}}\"\ndate: "))
        #expect(front.contains("\nattendees:\n  - \"Lan\"\ntags:\n  - meeting\n---\n\n"))
    }
}

/// Outputs that are called at the steps before the minutes.
@Suite struct StepTests {
    private let hook = Output(id: "h", kind: "http", name: "Hook", events: [.recorded, .transcribed, .written])
    private var meeting: Meeting { Meeting(id: "m", title: "Họp", startedAt: .now, app: nil) }

    @Test func eachStepIsToldOnce() {
        var m = meeting
        #expect(hook.isDue(m, at: .recorded) && hook.isDue(m, at: .transcribed))
        m.told.insert(hook.mark(.recorded))
        #expect(!hook.isDue(m, at: .recorded) && hook.isDue(m, at: .transcribed))
        // Being told of the steps does not stand for the minutes, and the transcript does not come twice.
        #expect(hook.isDue(m, hasMinutes: true, askedForMinutes: true) && !hook.isDue(m, hasMinutes: false, askedForMinutes: false))
        var off = hook
        off.isOn = false
        #expect(!off.isDue(m, at: .transcribed) && !Output(kind: "http", name: "x", events: [.written]).isDue(m, at: .recorded))
    }

    @Test func whatIsToldSurvivesSavingAndOlderMeetingsHaveNone() throws {
        var m = meeting
        m.told = [hook.mark(.recorded)]
        #expect(try JSONDecoder().decode(Meeting.self, from: JSONEncoder().encode(m)).told == m.told)
    }

    @Test func outputsOfOlderVersionsStillSendWhenTheMinutesAreReady() throws {
        func output(_ rest: String) throws -> Output { try JSONDecoder().decode(Output.self, from: Data(#"{"id":"h","kind":"http"\#(rest)}"#.utf8)) }
        #expect(try output(#","isAuto":true"#).events == [.written] && output(#","isAuto":false"#).events.isEmpty)
        #expect(try output(#","events":["transcript.ready","of.a.newer.version"]"#).events == [.transcribed])
        #expect(try JSONDecoder().decode(Output.self, from: JSONEncoder().encode(hook)) == hook)
    }

    @Test func thePayloadNamesTheStepAndHoldsWhatThereIs() throws {
        let all = Handover.sample
        let quiet = Output(kind: "http", name: "x", leftOut: ["transcript"])
        #expect(quiet.pick(all.meeting, nil, all.transcript).2 == nil && quiet.pick(all.meeting, nil, all.transcript, at: .transcribed).2 != nil)
        let recorded = Handover(all.meeting, nil, nil, event: .recorded, audio: ["mic": "/m/mic.wav"])
        let o = try #require(try JSONSerialization.jsonObject(with: recorded.payload()) as? [String: Any])
        #expect(o["event"] as? String == "recording.finished" && o["minutes"] == nil && (o["audio"] as? [String: String])?["mic"] == "/m/mic.wav")
        #expect(recorded.content == .details && Handover(all.meeting, nil, all.transcript).content == .transcript)
        let own = RequestTemplate(url: "https://h.test", body: "json", template: #"{"e":"{{event}}","id":"{{id}}","t":{{transcript.json}}}"#)
        let body = try own.requests(Handover(all.meeting, nil, all.transcript, event: .transcribed), config: [:], secrets: [:])[0].body
        let filled = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(filled["e"] as? String == "transcript.ready" && filled["id"] as? String == "sample" && ((filled["t"] as? [String: Any])?["turns"] as? [Any])?.count == 1)
    }

    @Test func aRecordingGoesAlongAsAForm() throws {
        var request = try RequestTemplate(url: "https://h.test").requests(.sample, config: [:], secrets: [:])[0]
        request.file = .init(name: "m.m4a", type: "audio/mp4", data: Data("SOUND".utf8))
        let (body, type) = request.sent(), text = String(decoding: body, as: UTF8.self)
        let boundary = try #require(type?.split(separator: "boundary=").last.map(String.init))
        #expect(text.components(separatedBy: "--\(boundary)").count == 4 && text.hasSuffix("SOUND\r\n--\(boundary)--\r\n"))
        #expect(text.contains("name=\"payload\"\r\nContent-Type: application/json\r\n\r\n{") && text.contains("name=\"file\"; filename=\"m.m4a\""))
        #expect(request.curl.contains("-F 'file=@m.m4a;type=audio/mp4'") && !request.curl.contains("Content-Type"))
    }

    @Test func stepsWaitForTheirRetriesApart() {
        var d = Deliveries()
        d.wait(.init(id: "1", output: "h", meeting: "m", step: .recorded), output: "h", meeting: "m", step: .recorded)
        d.wait(.init(id: "2", output: "h", meeting: "m"), output: "h", meeting: "m")
        d.wait(nil, output: "h", meeting: "m")
        #expect(d.pending("h", "m", step: .recorded)?.id == "1" && d.pending("h", "m") == nil)
    }
}
