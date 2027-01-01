import Foundation
import Testing
@testable import QuorumCore

/// Answers requests from a queue and keeps what was sent.
final class Stub: URLProtocol {
    struct Call { var request: URLRequest, body: Data }
    nonisolated(unsafe) static var replies: [(Int, [String: String], String)] = []
    nonisolated(unsafe) static var calls: [Call] = []

    static func http(_ replies: [(Int, [String: String], String)], meeting: String? = nil, gate: Gate = Gate()) -> HTTP {
        self.replies = replies
        calls = []
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Stub.self]
        return HTTP(configuration: c, meeting: meeting, gate: gate)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { body.append(contentsOf: buffer[..<n]) }
        }
        Self.calls.append(Call(request: request, body: body))
        let (status, headers, text) = Self.replies.isEmpty ? (500, [:], "no reply left") : Self.replies.removeFirst()
        // A service that is still thinking.
        if status < 0 { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func json(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }

@Suite(.serialized) struct ClientTests {
    private var meeting: Meeting {
        var m = Meeting(id: "m1", title: "Họp", startedAt: Date(timeIntervalSince1970: 0), app: nil)
        m.duration = 600
        return m
    }
    private func talk(_ turns: Int) -> Transcript {
        Transcript(engineID: "cohere-2", engineName: "c", seconds: 1, turns: (0..<turns).map {
            var t = Turn(speaker: "s1", words: Turns.words(of: String(repeating: "một hai ba ", count: 30), t0: Double($0), t1: Double($0) + 1))
            t.id = $0
            return t
        })
    }
    private let minutes = #"{\"title\":\"T\",\"summary\":\"S\",\"topics\":[]}"#

    @Test func longMeetingIsWrittenInPartsThenMerged() async throws {
        let reply = (200, [String: String](), #"{"choices":[{"message":{"content":"\#(minutes)"}}],"usage":{"prompt_tokens":10,"completion_tokens":2}}"#)
        let http = Stub.http([reply, reply, reply])
        let provider = LLMProvider(name: "x", kind: .openAI, baseURL: "http://h/v1/", model: "m", budget: 160)
        let run = try await LLMClient(http: http).writeMinutes(provider, key: "k", transcript: talk(2), meeting: meeting, brief: .init())
        #expect(run.inputTokens == 30 && run.minutes.summary == "S")
        #expect(Stub.calls.count == 3)
        #expect(Stub.calls[0].request.url?.absoluteString == "http://h/v1/chat/completions")
        #expect(Stub.calls[0].request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        #expect(json(Stub.calls[0].body)["stream"] as? Bool == true)
    }

    @Test func ollamaAlwaysStatesItsContext() async throws {
        let http = Stub.http([(200, [:], "{}"), (200, [:], #"{"message":{"content":"\#(minutes)"},"eval_count":3}"#)])
        let provider = LLMProvider(name: "x", kind: .ollama, baseURL: "http://127.0.0.1:11434", model: "m")
        _ = try await LLMClient(http: http).writeMinutes(provider, key: "", transcript: talk(40), meeting: meeting, brief: .init())
        let context = (json(Stub.calls[1].body)["options"] as? [String: Any])?["num_ctx"] as? Int ?? 0
        #expect(context > 11_000)
        #expect(Stub.calls[1].request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(provider.isLocal)
    }

    @Test func modelsAreListedForTheKey() async throws {
        let http = Stub.http([(200, [:], #"{"data":[{"id":"models/gemini-b"},{"id":"models/gemini-a"}]}"#), (200, [:], #"{"data":[{"id":"claude-x"}]}"#),
                              (200, [:], #"{"models":[{"name":"qwen3.5:9b"}]}"#)])
        let client = LLMClient(http: http)
        func preset(_ id: String) -> LLMProvider { LLMProvider.templates.first { $0.id == id }! }
        #expect(try await client.models(preset("gemini"), key: "k") == ["gemini-a", "gemini-b"])
        #expect(try await client.models(preset("anthropic"), key: "k") == ["claude-x"])
        #expect(try await client.models(preset("ollama"), key: "") == ["qwen3.5:9b"])
        #expect(Stub.calls[0].request.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        #expect(Stub.calls[1].request.value(forHTTPHeaderField: "x-api-key") == "k" && Stub.calls[1].request.value(forHTTPHeaderField: "anthropic-version") != nil)
        #expect(Stub.calls[2].request.url?.path == "/api/tags")
    }

    @Test func aDownloadThatStopsEarlyIsAnError() async throws {
        let layer = #"{"status":"pulling a","digest":"a","total":100,"completed":50}"#
        let http = Stub.http([(200, [:], layer + "\n" + #"{"status":"success"}"#), (200, [:], layer), (200, [:], #"{"error":"file does not exist"}"#)])
        let client = OllamaClient(http: http)
        try await client.pull("m", from: "http://127.0.0.1:11434") { _ in }
        await #expect(throws: ServiceError.self) { try await client.pull("m", from: "http://127.0.0.1:11434") { _ in } }
        let error = await #expect(throws: ServiceError.self) { try await client.pull("m", from: "http://127.0.0.1:11434") { _ in } }
        #expect(error?.message == "file does not exist")
    }

    @Test func errorsNameTheServiceAndTheReason() async {
        let http = Stub.http([(429, [:], #"{"error":{"message":"quota"}}"#)])
        let error = await #expect(throws: ServiceError.self) {
            try await LLMClient(http: http).ask(LLMProvider(name: "x", kind: .openAI, baseURL: "https://api.test/v1", model: "m"), key: "", system: "", user: "")
        }
        #expect(error?.message == "api.test says the quota is used up (429). quota")
        #expect(HTTP.errorText(Data("\n<!doctype html><html><body>Not here</body></html>".utf8)).isEmpty)
        #expect(HTTP.errorText(Data("no such thing".utf8)) == "no such thing")
    }

    @Test func transcriptionUsesTheBestTimesAvailable() async throws {
        let engine = CloudEngine.presets.first { $0.id == "groq-whisper" }!
        let http = Stub.http([(200, [:], #"{"text":"xin chào","segments":[{"text":" xin chào","start":1,"end":2}]}"#)])
        let words = try await CloudTranscriber(http: http).transcribe(engine, key: "k", flac: Data("fLaC".utf8), duration: 9, languages: ["vi"], vocabulary: ["dbt"])
        #expect(words.map(\.text) == ["xin", "chào"] && words[0].t0 == 1 && words[1].t1 == 2)
        let body = String(decoding: Stub.calls[0].body, as: UTF8.self)
        #expect(body.contains("name=\"language\"\r\n\r\nvi") && body.contains("dbt") && body.contains("fLaC"))
        #expect(CloudTranscriber.words(["words": [["word": "a", "start": 0.5, "end": 1.0]], "segments": []], duration: 2) == [SpokenWord("a", 0.5, 1)])
        #expect(CloudTranscriber.words(["text": "a b"], duration: 4).map(\.t1) == [2, 4])
        #expect(CloudTranscriber.words([:], duration: 4).isEmpty)
    }

    @Test func geminiUploadsReadsWordsAndDeletesTheFile() async throws {
        let http = Stub.http([
            (200, ["X-Goog-Upload-URL": "https://up.test/x"], ""),
            (200, [:], #"{"file":{"uri":"https://g/files/abc","name":"files/abc"}}"#),
            (200, [:], #"{"steps":[{"content":[{"type":"text","text":"xin","annotations":[{"type":"word_info","text":"xin","start_offset":"0.100s","end_offset":"0.400s"}]}]}]}"#),
            (200, [:], "{}"),
        ])
        let words = try await CloudTranscriber(http: http).transcribe(CloudEngine.presets[0], key: "k", flac: Data([1]), duration: 1, languages: ["vi", "en"], vocabulary: [])
        #expect(words == [SpokenWord("xin", 0.1, 0.4)])
        #expect(Stub.calls.last?.request.httpMethod == "DELETE")
        #expect(Stub.calls.last?.request.url?.path() == "/v1beta/files/abc")
    }

    @Test func notionLinks() {
        let id = "0123456789abcdef0123456789abcdef"
        #expect(NotionClient.id(from: "https://www.notion.so/team/Hop-tuan-\(id)?v=99") == id)
        #expect(NotionClient.id(from: "01234567-89ab-cdef-0123-456789abcdef") == id)
        #expect(NotionClient.id(from: "https://www.notion.so/team") == nil)
        #expect(NotionClient.id(from: "") == nil)
    }

    @Test func notionDatabaseGetsTheTitleProperty() async throws {
        let http = Stub.http([
            (404, [:], "{}"),
            (200, [:], #"{"title":[{"plain_text":"Biên bản"}],"data_sources":[{"id":"ds"}]}"#),
            (200, [:], #"{"properties":{"Ngày":{"type":"date"},"Tên":{"type":"title"}}}"#),
            (200, [:], #"{"id":"page","url":"https://notion.so/p"}"#),
        ])
        let notion = NotionClient(http: http)
        let (parent, name) = try await notion.resolve("0123456789abcdef0123456789abcdef", token: "t")
        #expect(parent == .dataSource("ds", titleProperty: "Tên") && name == "Biên bản")
        #expect(try await notion.publish(title: "Họp", markdown: "x", in: parent, updating: nil, token: "t") == ("page", "https://notion.so/p"))
        let body = json(Stub.calls[3].body)
        #expect((body["properties"] as? [String: Any])?["Tên"] != nil && body["markdown_version"] as? String == "v2")
    }

    @Test func settingsFromAnOlderVersionSurvive() {
        let old = Data(#"{"language":"vi","vocabulary":["dbt"],"minutesLanguage":"Tiếng Việt","cloud":[{"id":"groq-whisper","name":"G","kind":"openAI","baseURL":"u","model":"m","note":"n"}],"destinations":{"hubOn":true}}"#.utf8)
        let s = AppSettings.load(old)
        #expect(s.languages == ["vi"] && s.keywords.map(\.text) == ["dbt"] && s.minutesLanguage == "vi" && s.cloud.map(\.model) == ["m"] && s.outputs.isEmpty && s.engines == ["cohere-2"])
        #expect(AppSettings.load(Data("junk".utf8)) == AppSettings() && AppSettings.load(nil) == AppSettings())
    }

    @Test func hubDocumentHasTheFieldsTheCollectorReads() throws {
        let library = try Library(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        try library.queueForHub(meeting, content: "# Họp", machine: "mac")
        let doc = json(try Data(contentsOf: library.outbox.appending(path: "m1.json")))
        #expect(Set(doc.keys) == ["source", "machine", "external_id", "project", "title", "content", "started_at", "last_at"])
        #expect(doc["last_at"] as? String == "1970-01-01T00:10:00Z")
    }
}

/// Services of the user's own choice, by address and kind of API.
extension ClientTests {
    private func ask(_ kind: LLMProvider.Kind, _ base: String, _ reply: String, key: String = "k") async throws -> LLMClient.Reply {
        let provider = LLMProvider(name: "x", kind: kind, baseURL: base, model: "m/1")
        return try await LLMClient(http: Stub.http([(200, [:], reply)])).ask(provider, key: key, system: "SYS", user: "USR")
    }
    private func header(_ name: String) -> String? { Stub.calls[0].request.value(forHTTPHeaderField: name) }

    @Test func responsesAreAskedNotToBeKept() async throws {
        let r = try await ask(.responses, "https://gate.test/v1", #"{"status":"completed","output":[{"type":"reasoning","content":[]},{"type":"message","content":[{"type":"output_text","text":"A"}]}],"usage":{"input_tokens":5,"output_tokens":2}}"#)
        #expect(r.text == "A" && r.inputTokens == 5 && r.outputTokens == 2)
        let body = json(Stub.calls[0].body)
        #expect(Stub.calls[0].request.url?.absoluteString == "https://gate.test/v1/responses" && header("Authorization") == "Bearer k")
        #expect(body["store"] as? Bool == false && body["instructions"] as? String == "SYS" && body["input"] as? String == "USR")
    }

    @Test func anthropicGetsItsOwnFormAndAnswersWithoutItsThinking() async throws {
        let reply = #"{"content":[{"type":"thinking","thinking":"no"},{"type":"text","text":"A"}],"stop_reason":"end_turn","usage":{"input_tokens":5,"output_tokens":2}}"#
        #expect(try await ask(.anthropic, "https://api.anthropic.com/v1", reply).text == "A")
        #expect(Stub.calls[0].request.url?.path == "/v1/messages" && header("x-api-key") == "k" && header("anthropic-version") != nil && header("Authorization") == nil)
        let body = json(Stub.calls[0].body)
        #expect(body["system"] as? String == "SYS" && (body["messages"] as? [[String: Any]])?.count == 1 && (body["max_tokens"] as? Int ?? 0) > 8_000)
        // A gateway may want the key the other way.
        _ = try await ask(.anthropic, "https://gate.test/v1", reply)
        #expect(header("x-api-key") == "k" && header("Authorization") == "Bearer k")
        await #expect(throws: ServiceError.self) { try await ask(.anthropic, "https://gate.test/v1", #"{"content":[{"type":"text","text":"{"}],"stop_reason":"max_tokens"}"#) }
    }

    /// As the services send them, with the signs of life and the thinking in between.
    @Test(arguments: [
        (LLMProvider.Kind.openAI, [#"{"choices":[{"delta":{"role":"assistant","content":null,"reasoning_content":"no"}}]}"#, #"{"choices":[{"delta":{"content":"Xin "}}]}"#,
                                   #"{"choices":[{"delta":{"content":"chào\n"},"finish_reason":"stop"}],"usage":null}"#,
                                   #"{"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":2}}"#, "[DONE]"]),
        (.responses, [#"{"type":"response.created","response":{"status":"in_progress","output":[],"error":null}}"#, #"{"type":"response.output_text.delta","delta":"Xin "}"#,
                      #"{"type":"response.output_text.delta","delta":"chào\n"}"#,
                      #"{"type":"response.completed","response":{"status":"completed","output":[],"error":null,"usage":{"input_tokens":5,"output_tokens":2}}}"#]),
        (.anthropic, [#"{"type":"message_start","message":{"content":[],"usage":{"input_tokens":5,"output_tokens":1}}}"#, #"{"type":"ping"}"#,
                      #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"no"}}"#,
                      #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Xin "}}"#,
                      #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"chào\n"}}"#,
                      #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}"#]),
        (.gemini, [#"{"candidates":[{"content":{"parts":[{"text":"no","thought":true},{"text":"Xin "}]}}],"usageMetadata":{"promptTokenCount":5}}"#,
                   #"{"candidates":[{"content":{"parts":[{"text":"chào\n"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":5,"candidatesTokenCount":2}}"#]),
    ])
    func anAnswerInPiecesIsPutTogether(_ kind: LLMProvider.Kind, _ events: [String]) async throws {
        let r = try await ask(kind, "https://gate.test/v1", ": PROCESSING\r\n\r\n" + events.map { "event: x\r\ndata: \($0)\r\n\r\n" }.joined())
        #expect(r.text == "Xin chào\n" && r.inputTokens == 5 && r.outputTokens == 2)
    }

    @Test func anAnswerThatBreaksOffIsAnErrorWithItsReason() async throws {
        let start = #"data: {"choices":[{"delta":{"content":"{"}}]}"# + "\n\n"
        let error = await #expect(throws: ServiceError.self) { try await ask(.openAI, "https://gate.test/v1", start + #"data: {"error":{"message":"upstream overloaded"}}"#) }
        #expect(error?.message.contains("upstream overloaded") == true)
        await #expect(throws: ServiceError.self) { try await ask(.openAI, "https://gate.test/v1", start + #"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#) }
        let failed = await #expect(throws: ServiceError.self) { try await ask(.responses, "https://gate.test/v1", #"data: {"type":"response.failed","response":{"status":"failed","error":{"message":"no credit"}}}"#) }
        #expect(failed?.message.contains("no credit") == true)
    }

    @Test func aServerThatCannotAnswerInPiecesIsAskedForOne() async throws {
        let http = Stub.http([(400, [:], #"{"error":{"message":"Your organization must be verified to stream this model."}}"#), (200, [:], #"{"choices":[{"message":{"content":"A"}}]}"#)])
        let provider = LLMProvider(name: "x", kind: .openAI, baseURL: "https://gate.test/v1", model: "m")
        #expect(try await LLMClient(http: http).ask(provider, key: "k", system: "SYS", user: "USR").text == "A")
        #expect(json(Stub.calls[1].body)["stream"] as? Bool == false && json(Stub.calls[1].body)["stream_options"] == nil)
    }

    @Test func geminiIsAskedInItsOwnWay() async throws {
        let r = try await ask(.gemini, "https://g.test/v1beta", #"{"candidates":[{"content":{"parts":[{"text":"no","thought":true},{"text":"A"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":5,"candidatesTokenCount":2}}"#)
        #expect(r.text == "A" && r.inputTokens == 5 && r.outputTokens == 2 && header("x-goog-api-key") == "k")
        #expect(Stub.calls[0].request.url?.absoluteString == "https://g.test/v1beta/models/m%2F1:streamGenerateContent?alt=sse")
        let http = Stub.http([(200, [:], #"{"models":[{"name":"models/gemini-a"}]}"#)])
        #expect(try await LLMClient(http: http).models(LLMProvider(name: "x", kind: .gemini, baseURL: "https://g.test/v1beta", model: ""), key: "k") == ["gemini-a"])
    }

    @Test(arguments: [("https://h.test/v1", "https://h.test/v1/chat/completions"), ("https://h.test/v1/chat/completions/", "https://h.test/v1/chat/completions"),
                      ("https://h.test/openai?api-version=3", "https://h.test/openai/chat/completions?api-version=3"),
                      ("https://h.test/v1/messages", "https://h.test/v1/chat/completions"), (" http://192.168.1.5:8000/v1 ", "http://192.168.1.5:8000/v1/chat/completions")])
    func anAddressMayBeTheWholeOne(_ typed: String, _ goal: String) {
        #expect(LLMProvider(name: "x", kind: .openAI, baseURL: typed, model: "m").endpoint?.absoluteString == goal)
    }

    @Test func halfAnAddressIsNoneAndOnlyPublicServicesNeedAKey() {
        func provider(_ base: String, _ kind: LLMProvider.Kind = .openAI) -> LLMProvider { LLMProvider(name: "x", kind: kind, baseURL: base, model: "m") }
        for bad in ["", "https://", "h.test/v1", "http://h.test/v1"] { #expect(provider(bad).endpoint == nil) }
        #expect(provider("https://h.test/v1").needsKey && !provider("http://192.168.1.5:8000/v1").needsKey && !provider("http://127.0.0.1:1/v1").needsKey)
        #expect(!provider("https://h.test", .ollama).needsKey)
    }

    @Test func aSpeechServerThatKnowsNoTimesIsAskedWithout() async throws {
        let own = CloudEngine(name: "Mine", kind: .openAI, baseURL: "http://192.168.1.5:8000/v1", model: "large-v3")
        let http = Stub.http([(400, [:], #"{"error":{"message":"response_format"}}"#), (200, [:], #"{"text":"xin chào"}"#), (401, [:], "{}")])
        let client = CloudTranscriber(http: http)
        let words = try await client.transcribe(own, key: "", flac: Data([1]), duration: 2, languages: [], vocabulary: [])
        #expect(words.map(\.text) == ["xin", "chào"] && Stub.calls.count == 2)
        #expect(String(decoding: Stub.calls[0].body, as: UTF8.self).contains("verbose_json") && !String(decoding: Stub.calls[1].body, as: UTF8.self).contains("verbose_json"))
        // A refused key is no reason to ask again.
        await #expect(throws: ServiceError.self) { try await client.test(own, key: "", flac: Data([1])) }
        #expect(Stub.calls.count == 3 && !own.isLocal && !own.needsKey)
    }

    @Test func claudeOfOlderSettingsSpeaksItsOwnAPI() {
        func kinds(_ version: Int) -> [LLMProvider.Kind] {
            AppSettings.load(Data(#"{"version":\#(version),"providers":[{"id":"anthropic","name":"C","kind":"openAI","baseURL":"https://api.anthropic.com/v1","model":"m","budget":1,"sshHost":""},{"id":"x","name":"X","kind":"openAI","baseURL":"https://h.test/v1","model":"m","budget":1,"sshHost":""}]}"#.utf8)).providers.map(\.kind)
        }
        #expect(kinds(3) == [.anthropic, .openAI])
        // Since then it is the user's choice.
        #expect(kinds(4) == [.openAI, .openAI])
    }
}
