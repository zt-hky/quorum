import Foundation

public struct ServiceError: LocalizedError {
    public var message: String
    /// What the server answered with, when it did.
    var status: Int?
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct HTTP: Sendable {
    private let session: URLSession
    private let gate: Gate
    /// The meeting the requests are about, for the ledger.
    private let meeting: String?
    /// What the requests carry; every client says so itself.
    private(set) var content = Ledger.Content.lookup
    /// Where the requests end when the address does not tell: behind a tunnel, or behind a server on this Mac that passes them on.
    private var beyond: String?

    public init(configuration: URLSessionConfiguration = .ephemeral, meeting: String? = nil, gate: Gate = .shared) {
        // A model may think for minutes before the first byte.
        configuration.timeoutIntervalForRequest = 900
        configuration.timeoutIntervalForResource = 3600
        session = URLSession(configuration: configuration)
        self.meeting = meeting
        self.gate = gate
    }

    func carrying(_ content: Ledger.Content, beyond: String? = nil) -> HTTP {
        var copy = self
        copy.content = content
        copy.beyond = beyond ?? self.beyond
        return copy
    }

    /// Nil when the request stays on this Mac.
    private func leave(_ url: URL?, _ bytes: Int) throws -> Gate.Exit? {
        if beyond == nil, Gate.isThisMac(url?.host()) { return nil }
        return try gate.leave(for: beyond ?? url?.host() ?? "", content, bytes: bytes, meeting: meeting)
    }

    /// Errors that come before anything was sent.
    private static let neverSent: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff,
        .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
    ]

    /// All requests of the app are made here and nowhere else, so this is where "Nothing leaves this Mac" is kept and the ledger is
    /// written. With `sameHost` a redirect to another host is not followed.
    private func passing<T>(_ request: URLRequest, _ bytes: Int, sameHost: Bool = false, _ make: (URLSessionTaskDelegate) async throws -> T) async throws -> T {
        let exit = try leave(request.url, bytes)
        do {
            return try await make(Redirects { from, to in
                if sameHost, !HTTPDelivery.staysOnHost(from, to) { return false }
                return from.host() == to.host() || (try? leave(to, bytes)) != nil
            })
        } catch let error as URLError {
            if let exit, Self.neverSent.contains(error.code) { gate.undo(exit) }
            throw error
        }
    }

    func load(_ request: URLRequest, body: Data? = nil, sameHost: Bool = false) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await passing(request, body?.count ?? 0, sameHost: sameHost) { redirects in
            if let body { return try await session.upload(for: request, from: body, delegate: redirects) }
            return try await session.data(for: request, delegate: redirects)
        }
        return (data, response as! HTTPURLResponse)
    }

    func lines(_ request: URLRequest) async throws -> AsyncLineSequence<URLSession.AsyncBytes> {
        try await passing(request, request.httpBody?.count ?? 0) { try await session.bytes(for: request, delegate: $0).0.lines }
    }

    /// A redirect is a request to a new place and is judged like one.
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let follows: @Sendable (URL, URL) -> Bool
        init(_ follows: @escaping @Sendable (URL, URL) -> Bool) { self.follows = follows }

        func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let from = response.url, let to = newRequest.url else { return completionHandler(nil) }
            completionHandler(follows(from, to) ? newRequest : nil)
        }
    }

    static func url(_ base: String, _ path: String) throws -> URL {
        let trimmed = base.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: trimmed + path), url.host() != nil else { throw ServiceError(tr("This address is not valid: \(base)")) }
        // Keys, transcripts and audio go unencrypted only on the user's own network.
        return try HTTPDelivery.address(url.absoluteString)
    }

    /// `path` at an address that may be the whole one already, copied from the documentation of a service, and may carry a query.
    static func endpoint(_ base: String, _ path: String) throws -> URL {
        let parts = base.trimmingCharacters(in: .whitespaces).split(separator: "?", maxSplits: 1).map(String.init)
        var root = (parts.first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let known = ["/chat/completions", "/responses", "/messages", "/audio/transcriptions", "/models", "/api/chat"].first(where: root.hasSuffix) {
            root.removeLast(known.count)
        }
        return try url(root, path + (parts.count > 1 ? "?\(parts[1])" : ""))
    }

    @discardableResult
    func send(_ request: URLRequest, body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        let host = request.url?.host() ?? ""
        let data: Data, http: HTTPURLResponse
        do { (data, http) = try await load(request, body: body) } catch let error as URLError where error.code != .cancelled {
            throw ServiceError(tr("No connection to \(host): \(error.localizedDescription)"))
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = Self.errorText(data)
            let text = switch http.statusCode {
            case 401, 403: tr("\(host) refused the key or the access (\(http.statusCode)). \(detail)")
            case 404 where detail.contains("not found") && ["/api/chat", "/api/show"].contains(request.url?.path()):
                tr("Ollama does not have this model yet. Download it in Settings → Minutes. \(detail)")
            case 429: tr("\(host) says the quota is used up (429). \(detail)")
            case 408, 504, 522, 524: tr("\(host) took too long to answer (\(http.statusCode)). Try again, or choose a faster model. \(detail)")
            default: tr("\(host) returned error \(http.statusCode). \(detail)")
            }
            var error = ServiceError(text)
            error.status = http.statusCode
            throw error
        }
        return (data, http)
    }

    static func errorText(_ data: Data) -> String {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = object?["error"]
        // A page made for a browser says nothing to a reader of one line.
        if object == nil, String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") { return "" }
        let text = (error as? [String: Any])?["message"] as? String ?? error as? String ?? object?["message"] as? String
            ?? String(decoding: data.prefix(300), as: UTF8.self)
        return String(text.prefix(300))
    }

    /// `raw` adds one field whose JSON is sent as written, for a value in which the order of keys counts.
    func json(_ method: String, _ url: URL, headers: [String: String] = [:], _ body: [String: Any]? = nil,
              raw: (key: String, json: String)? = nil) async throws -> [String: Any] {
        let data = try await exchange(method, url, headers, body, raw)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Self.unreadable(url) }
        return object
    }

    /// The answer to a request that asked for it in pieces: never empty, and one object from a server that answers in one piece anyway.
    func events(_ url: URL, headers: [String: String], _ body: [String: Any]) async throws -> [[String: Any]] {
        let events = Self.events(try await exchange("POST", url, headers, body, nil))
        if events.isEmpty { throw Self.unreadable(url) }
        return events
    }

    static func events(_ data: Data) -> [[String: Any]] {
        func object(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
        if let whole = object(data) { return [whole] }
        let mark = Data("data:".utf8)
        return data.split(separator: UInt8(ascii: "\n")).compactMap { $0.starts(with: mark) ? object(Data($0.dropFirst(mark.count))) : nil }
    }

    private static func unreadable(_ url: URL) -> ServiceError { ServiceError(tr("\(url.host() ?? "") returned data that could not be read.")) }

    private func exchange(_ method: String, _ url: URL, _ headers: [String: String], _ body: [String: Any]?,
                          _ raw: (key: String, json: String)?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        var payload: Data?
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var data = try JSONSerialization.data(withJSONObject: body)
            if let raw { data.replaceSubrange(data.startIndex...data.startIndex, with: Data("{\"\(raw.key)\":\(raw.json),".utf8)) }
            payload = data
        }
        return try await send(request, body: payload).0
    }
}

func bearer(_ key: String) -> [String: String] { key.isEmpty ? [:] : ["Authorization": "Bearer \(key)"] }

/// Ollama, on this Mac or another one.
public struct OllamaClient: Sendable {
    let http: HTTP
    public init(http: HTTP = HTTP()) { self.http = http }

    /// Downloads a model, reporting the part done.
    public func pull(_ model: String, from base: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        var request = URLRequest(url: try HTTP.url(base, "/api/pull"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model])
        var sizes: [String: (done: Double, total: Double)] = [:], isDone = false
        for try await line in try await http.lines(request) {
            guard let update = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let error = update["error"] as? String { throw ServiceError(error) }
            if update["status"] as? String == "success" { isDone = true }
            // Every layer reports for itself; the first ones are small, so the total grows at the start.
            if let layer = update["digest"] as? String, let total = update["total"] as? Double {
                sizes[layer] = (update["completed"] as? Double ?? 0, total)
                let total = sizes.values.reduce(0) { $0 + $1.total }
                if total > 0 { progress(sizes.values.reduce(0) { $0 + $1.done } / total) }
            }
        }
        guard isDone else { throw ServiceError(tr("The download stopped. Try again.")) }
    }
}

// MARK: - Minutes

public struct LLMClient: Sendable {
    public struct Reply: Sendable {
        public var text: String
        public var inputTokens: Int?
        public var outputTokens: Int?
    }

    let http: HTTP
    public init(http: HTTP = HTTP()) { self.http = http }

    /// The models the service offers to this key, for the user to choose from.
    public func models(_ provider: LLMProvider, key: String, baseURL: String? = nil) async throws -> [String] {
        let base = baseURL ?? provider.baseURL
        switch provider.kind {
        case .ollama:
            let r = try await http.json("GET", HTTP.endpoint(base, "/api/tags"))
            return (r["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.sorted()
        case .apple: return []
        case .openAI, .responses, .anthropic, .gemini:
            let r = try await http.json("GET", HTTP.endpoint(base, "/models"), headers: headers(provider, key))
            // Google's own API says "models" and "name", the others "data" and "id".
            return ((r["data"] ?? r["models"]) as? [[String: Any]] ?? []).compactMap { (($0["id"] ?? $0["name"]) as? String)?.replacing(#/^models\//#, with: "") }.sorted()
        }
    }

    private func headers(_ provider: LLMProvider, _ key: String) -> [String: String] {
        switch provider.kind {
        case .openAI, .responses, .ollama: return bearer(key)
        case .gemini: return key.isEmpty ? [:] : ["x-goog-api-key": key]
        case .apple: return [:]
        case .anthropic:
            let version = ["anthropic-version": "2023-06-01"]
            if key.isEmpty { return version }
            // Gateways with the same API take the key in one place or the other; Anthropic itself refuses it in both.
            let own = provider.keyPlace.hasSuffix("anthropic.com") ? [:] : bearer(key)
            return version.merging(["x-api-key": key]) { a, _ in a }.merging(own) { a, _ in a }
        }
    }

    /// Where a model behind an Ollama on this Mac really runs, when that is not here: its hosted models go through the local server.
    public func host(of provider: LLMProvider, baseURL: String? = nil) async throws -> String? {
        guard provider.kind == .ollama else { return nil }
        let shown = try await http.json("POST", HTTP.endpoint(baseURL ?? provider.baseURL, "/api/show"), ["model": provider.model])
        guard let host = ["remote_host", "remote_model"].lazy.compactMap({ shown[$0] as? String }).first(where: { !$0.isEmpty }) else { return nil }
        return URL(string: host)?.host() ?? host
    }

    public struct Hosted: LocalizedError {
        public var host: String
        public var errorDescription: String? { tr("This model runs at \(host). Run again to send it.") }
    }

    /// Before a model that passes for one on this Mac is given a meeting: throws `Hosted` when it runs elsewhere after all.
    public func checkStays(_ provider: LLMProvider) async throws {
        if provider.isLocal, let host = try await host(of: provider) { throw Hosted(host: host) }
    }

    /// Requests with a transcript, which know where they end.
    private func carrier(_ provider: LLMProvider, _ base: String) async throws -> HTTP {
        if !provider.sshHost.isEmpty { return http.carrying(.transcript, beyond: provider.sshHost) }
        guard provider.isLocalAddress else { return http.carrying(.transcript) }
        // Ollama does not say of every such name that it is passed on.
        if provider.isCloudName { return http.carrying(.transcript, beyond: "ollama.com") }
        // Asked before anything is sent. When there is no answer, there is no request either.
        return http.carrying(.transcript, beyond: try await host(of: provider, baseURL: base))
    }

    /// `baseURL` replaces the provider's own when it is reached through a tunnel.
    /// `schema` is a JSON schema the answer has to follow, where the server can enforce one.
    public func ask(_ provider: LLMProvider, key: String, baseURL: String? = nil, system: String, user: String, schema: String = "\"json\"") async throws -> Reply {
        let base = baseURL ?? provider.baseURL, http = try await carrier(provider, base)
        let messages = [["role": "system", "content": system], ["role": "user", "content": user]]
        let headers = headers(provider, key)
        /// `isCut`: the answer ended at a limit, so what there is of it is of no use.
        func reply(_ text: String?, isCut: Bool = false, _ usage: Any?, _ input: String, _ output: String) throws -> Reply {
            if isCut { throw ServiceError(tr("\(provider.name) stopped in the middle of its answer.")) }
            guard let text, !text.isEmpty else { throw ServiceError(tr("\(provider.name) returned an empty answer.")) }
            let usage = usage as? [String: Any]
            return Reply(text: text, inputTokens: usage?[input] as? Int, outputTokens: usage?[output] as? Int)
        }
        /// The pieces of an answer without the thinking that came before it.
        func text(_ parts: Any?, _ isAnswer: ([String: Any]) -> Bool) -> String {
            (parts as? [[String: Any]] ?? []).filter(isAnswer).compactMap { $0["text"] as? String }.joined()
        }
        /// Asked for in pieces, because a proxy such as Cloudflare gives up on a server that says nothing for 100 seconds, and the minutes of
        /// a long meeting take longer.
        func request(_ body: [String: Any], _ more: [String: Any] = [:]) async throws -> [[String: Any]] {
            let url = try provider.endpoint(at: base), events: [[String: Any]]
            do {
                events = try await http.events(url, headers: headers, body.merging(more) { $1 })
            } catch let error as ServiceError where [400, 422].contains(error.status) && [.openAI, .responses].contains(provider.kind) {
                // Not every server can do it, and OpenAI does it only for organizations it has verified.
                events = [try await http.json("POST", url, headers: headers, body.merging(["stream": false]) { $1 })]
            }
            // What goes wrong after the first piece comes as one more of them.
            if let why = events.lazy.compactMap(Self.failure).first {
                throw ServiceError(tr("\(provider.name) stopped in the middle of its answer.") + " " + why)
            }
            return events
        }
        switch provider.kind {
        case .openAI:
            let events = try await request(["model": provider.model, "messages": messages], ["stream": true, "stream_options": ["include_usage": true]])
            let choices = events.compactMap { ($0["choices"] as? [[String: Any]])?.first }
            let answer = choices.compactMap { (($0["delta"] ?? $0["message"]) as? [String: Any])?["content"] as? String }.joined()
            return try reply(answer, isCut: choices.contains { $0["finish_reason"] as? String == "length" },
                             events.compactMap { $0["usage"] as? [String: Any] }.last, "prompt_tokens", "completion_tokens")
        case .responses:
            // Without `store` the service would keep the transcript for later turns.
            let events = try await request(["model": provider.model, "instructions": system, "input": user, "store": false], ["stream": true])
            // The last event has the whole answer, though some gateways leave the text out of it.
            let r = events.compactMap { $0["response"] as? [String: Any] }.last ?? events[0]
            let whole = (r["output"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "message" }
                .map { text($0["content"]) { $0["type"] as? String == "output_text" } }.joined()
            let pieces = events.filter { $0["type"] as? String == "response.output_text.delta" }.compactMap { $0["delta"] as? String }
            return try reply(whole.isEmpty ? pieces.joined() : whole, isCut: r["status"] as? String == "incomplete",
                             r["usage"], "input_tokens", "output_tokens")
        case .anthropic:
            // This API wants a limit. Minutes take a fifth of it.
            let events = try await request(["model": provider.model, "system": system, "messages": [messages[1]], "max_tokens": 16_000, "stream": true])
            let deltas = events.compactMap { $0["delta"] as? [String: Any] }
            let answer = text(events[0]["content"]) { $0["type"] as? String == "text" } + text(deltas) { $0["type"] as? String == "text_delta" }
            // The first event counts what was sent, the last what was written.
            let usage = events.compactMap { ($0["usage"] ?? ($0["message"] as? [String: Any])?["usage"]) as? [String: Any] }
                .reduce(into: [String: Int]()) { $0.merge($1.compactMapValues { $0 as? Int }, uniquingKeysWith: max) }
            return try reply(answer, isCut: (events + deltas).contains { $0["stop_reason"] as? String == "max_tokens" }, usage, "input_tokens", "output_tokens")
        case .gemini:
            let events = try await request(["systemInstruction": ["parts": [["text": system]]], "contents": [["role": "user", "parts": [["text": user]]]],
                                            "generationConfig": ["responseMimeType": "application/json"]])
            let answers = events.compactMap { ($0["candidates"] as? [[String: Any]])?.first }
            let answer = answers.map { text(($0["content"] as? [String: Any])?["parts"]) { $0["thought"] as? Bool != true } }.joined()
            return try reply(answer, isCut: answers.contains { $0["finishReason"] as? String == "MAX_TOKENS" },
                             events.compactMap { $0["usageMetadata"] as? [String: Any] }.last, "promptTokenCount", "candidatesTokenCount")
        case .ollama:
            // Ollama cuts the prompt to its default context without a word, so the size is always stated.
            let context = MinutesWriter.tokens(system + user) * 5 / 4 + 6_000
            let r = try await http.json("POST", provider.endpoint(at: base), headers: headers,
                                        ["model": provider.model, "messages": messages, "stream": false, "think": false,
                                         "options": ["num_ctx": context, "temperature": 0.2]], raw: ("format", schema))
            guard let message = (r["message"] as? [String: Any])?["content"] as? String, !message.isEmpty else {
                throw ServiceError(tr("\(provider.name) returned an empty answer."))
            }
            return Reply(text: message, inputTokens: r["prompt_eval_count"] as? Int, outputTokens: r["eval_count"] as? Int)
        case .apple: return Reply(text: try await AppleWriter.answer(system, user))
        }
    }

    /// Whether the AI answers. Minutes of a made-up meeting would prove no more, and a model that thinks first takes minutes for them.
    public func test(_ provider: LLMProvider, key: String, baseURL: String? = nil) async throws {
        _ = try await ask(provider, key: key, baseURL: baseURL, system: "This tests the connection. Answer at once, without thinking, with the JSON you are given and nothing else.",
                          user: #"{"ok":true}"#)
    }

    /// What an event says went wrong; each API has its own place for it.
    private static func failure(_ event: [String: Any]) -> String? {
        let error = event["error"] ?? (event["response"] as? [String: Any])?["error"]
        if let text = (error as? [String: Any])?["message"] as? String ?? error as? String { return String(text.prefix(300)) }
        return event["type"] as? String == "error" ? event["message"] as? String ?? "" : nil
    }

    public func writeMinutes(_ provider: LLMProvider, key: String, baseURL: String? = nil, transcript: Transcript, meeting: Meeting,
                             brief: MinutesWriter.Brief) async throws -> MinutesRun {
        let clock = ContinuousClock(), start = clock.now
        var input = 0, output = 0, brief = brief, terms: [(term: String, heard: String?)] = []
        func ask(_ system: String, _ user: String) async throws -> Minutes {
            let r = try await self.ask(provider, key: key, baseURL: baseURL, system: system, user: user, schema: MinutesWriter.schema(brief))
            input += r.inputTokens ?? 0
            output += r.outputTokens ?? 0
            var minutes = try MinutesWriter.parse(r.text, duration: meeting.duration)
            terms += MinutesWriter.terms(r.text)
            minutes.kind = brief.kind ?? minutes.kind ?? .general
            // The first part decides for the others.
            brief.kind = minutes.kind
            return minutes
        }
        let lines = MinutesWriter.lines(transcript, meeting)
        guard !lines.isEmpty else { throw ServiceError(tr("The transcript has no speech to write minutes from.")) }
        var result: Minutes
        if provider.kind == .apple {
            result = try await AppleWriter.minutes(lines, meeting, brief)
            // Its answer holds no kind when one was asked for.
            result.kind = brief.kind ?? result.kind ?? .general
        } else {
            var drafts: [Minutes] = []
            for part in MinutesWriter.parts(lines, budget: provider.budget) {
                drafts.append(try await ask(MinutesWriter.system(brief), MinutesWriter.user(lines: part, meeting: meeting)))
            }
            result = drafts[0]
            if drafts.count > 1 {
                brief.asksTerms = false
                let joined = drafts.enumerated().map { "## Part \($0 + 1)\n\(Markdown.document(meeting, minutes: $1, transcript: nil))" }
                result = try await ask(MinutesWriter.mergeSystem(brief), joined.joined(separator: "\n\n"))
            }
        }
        let took = start.duration(to: clock.now)
        result.prompt = brief.prompt?.title
        var run = MinutesRun(providerID: provider.id, name: provider.writerName, transcriptID: transcript.id,
                             seconds: Double(took.components.seconds), inputTokens: input > 0 ? input : nil,
                             outputTokens: output > 0 ? output : nil, minutes: result)
        run.terms = Terms.check(terms, in: transcript)
        return run
    }
}

// MARK: - Speech to text

public struct CloudTranscriber: Sendable {
    let http: HTTP
    let uploads: Uploads?
    /// `uploads` remembers files that a service still has when they could not be deleted.
    public init(http: HTTP = HTTP(), uploads: Uploads? = nil) {
        self.http = http.carrying(.audio)
        self.uploads = uploads
    }

    /// Words of one FLAC file, timed from its start. `duration` spreads the text when the service returns no times.
    public func transcribe(_ engine: CloudEngine, key: String, flac: Data, duration: Double, languages: [String],
                           vocabulary: [String]) async throws -> [SpokenWord] {
        switch engine.kind {
        case .openAI:
            do { return try await openAI(engine, key, flac, duration, languages, vocabulary, timed: true) } catch let error as ServiceError
                where !engine.isPreset && [400, 422].contains(error.status) {
                // Nobody knows beforehand whether a server of the user's own can say when each word was spoken.
                return try await openAI(engine, key, flac, duration, languages, vocabulary, timed: false)
            }
        case .gemini: return try await gemini(engine, key, flac, duration, languages, vocabulary)
        }
    }

    /// Whether the service answers a second of silence.
    public func test(_ engine: CloudEngine, key: String, flac: Data) async throws {
        _ = try await transcribe(engine, key: key, flac: flac, duration: 1, languages: [], vocabulary: [])
    }

    private func openAI(_ engine: CloudEngine, _ key: String, _ flac: Data, _ duration: Double, _ languages: [String],
                        _ vocabulary: [String], timed: Bool) async throws -> [SpokenWord] {
        let cohere = engine.baseURL.contains("cohere"), whisper = engine.model.lowercased().contains("whisper")
        var fields = [("model", engine.model)]
        // The API takes one language or finds out by itself.
        if languages.count == 1 { fields.append(("language", languages[0])) } else if cohere { fields.append(("language", "auto")) }
        if timed, whisper || cohere || !engine.isPreset {
            fields += [("response_format", "verbose_json"), ("timestamp_granularities[]", "word")]
        }
        if whisper, !vocabulary.isEmpty { fields.append(("prompt", vocabulary.joined(separator: ", "))) }

        let boundary = UUID().uuidString
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.flac\"\r\nContent-Type: audio/flac\r\n\r\n".utf8))
        body.append(flac)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: try HTTP.endpoint(engine.baseURL, "/audio/transcriptions"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        bearer(key).forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, _) = try await http.send(request, body: body)
        return Self.words(try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:], duration: duration)
    }

    /// The best timing the reply has: words, else segments, else none.
    static func words(_ reply: [String: Any], duration: Double) -> [SpokenWord] {
        let words = (reply["words"] as? [[String: Any]] ?? []).compactMap { w -> SpokenWord? in
            guard let text = (w["word"] ?? w["text"]) as? String, let a = w["start"] as? Double, let b = w["end"] as? Double else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : SpokenWord(trimmed, a, b)
        }
        if !words.isEmpty { return words }
        let segments = (reply["segments"] as? [[String: Any]] ?? []).flatMap { s -> [SpokenWord] in
            guard let text = s["text"] as? String, let a = s["start"] as? Double, let b = s["end"] as? Double else { return [] }
            return Turns.words(of: text, t0: a, t1: b)
        }
        return segments.isEmpty ? Turns.words(of: reply["text"] as? String ?? "", t0: 0, t1: duration) : segments
    }

    private func gemini(_ engine: CloudEngine, _ key: String, _ flac: Data, _ duration: Double, _ languages: [String],
                        _ vocabulary: [String]) async throws -> [SpokenWord] {
        let auth = ["x-goog-api-key": key]
        // Named here and not by Google, so that the file can be deleted even when the answer to the upload never comes.
        var file = Uploads.File(engine: engine.id, baseURL: engine.baseURL, name: "files/quorum-\(UUID().uuidString.lowercased().filter { $0 != "-" })")
        var start = URLRequest(url: try HTTP.url(engine.baseURL, "/upload/v1beta/files"))
        start.httpMethod = "POST"
        for (k, v) in auth.merging(["X-Goog-Upload-Protocol": "resumable", "X-Goog-Upload-Command": "start",
                                    "X-Goog-Upload-Header-Content-Length": "\(flac.count)", "X-Goog-Upload-Header-Content-Type": "audio/flac",
                                    "Content-Type": "application/json"], uniquingKeysWith: { a, _ in a }) { start.setValue(v, forHTTPHeaderField: k) }
        let (_, opened) = try await http.carrying(.lookup).send(start, body: Data(#"{"file":{"name":"\#(file.name)","display_name":"quorum"}}"#.utf8))
        guard let target = opened.value(forHTTPHeaderField: "X-Goog-Upload-URL").flatMap(URL.init) else {
            throw ServiceError(tr("Google did not accept the upload."))
        }
        var upload = URLRequest(url: target)
        upload.httpMethod = "POST"
        upload.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        upload.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        var config: [String: Any] = ["mode": ["type": "verbatim", "timestamp_granularities": ["word"]]]
        if !languages.isEmpty { config["language_codes"] = languages.map { ["vi": "vi-VN", "en": "en-US"][$0] ?? $0 } }
        if !vocabulary.isEmpty { config["custom_vocabulary"] = vocabulary }
        uploads?.add(file)
        let result: Result<[String: Any], Error>
        do {
            let (data, _) = try await http.send(upload, body: flac)
            guard let made = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["file"] as? [String: Any],
                  let uri = made["uri"] as? String, let name = made["name"] as? String else {
                throw ServiceError(tr("Google did not accept the audio file."))
            }
            file.name = name
            result = .success(try await http.json("POST", HTTP.url(engine.baseURL, "/v1beta/interactions"), headers: auth, [
                "model": engine.model,
                "input": [["type": "audio", "uri": uri, "mime_type": "audio/flac"]],
                "generation_config": ["transcription_config": config],
            ]))
        } catch { result = .failure(error) }
        // A task of its own: "Stop" cancels this one, and a request in a cancelled task is never made.
        await Task.detached { [file] in await delete(file, key: key) }.value
        return Self.geminiWords(try result.get(), duration: duration)
    }

    /// Google keeps an upload for two days otherwise.
    private func delete(_ file: Uploads.File, key: String) async {
        guard let url = try? HTTP.url(file.baseURL, "/v1beta/\(file.name)") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        do { _ = try await http.carrying(.lookup).send(request) } catch {
            guard (error as? ServiceError)?.status == 404 else { return }
        }
        uploads?.remove(file)
    }

    /// Deletes what an earlier run left behind: the app was closed, or there was no connection.
    public func deleteLeftovers(key: (_ engine: String, _ baseURL: String) -> String) async {
        for file in uploads?.files ?? [] {
            let key = key(file.engine, file.baseURL)
            if !key.isEmpty { await delete(file, key: key) }
        }
    }

    static func geminiWords(_ reply: [String: Any], duration: Double) -> [SpokenWord] {
        let contents = (reply["steps"] as? [[String: Any]] ?? []).flatMap { $0["content"] as? [[String: Any]] ?? [] }
        func time(_ v: Any?) -> Double? { (v as? String).flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) } }
        let words = contents.flatMap { $0["annotations"] as? [[String: Any]] ?? [] }.compactMap { a -> SpokenWord? in
            guard a["type"] as? String == "word_info", let text = a["text"] as? String,
                  let t0 = time(a["start_offset"]), let t1 = time(a["end_offset"]) else { return nil }
            return SpokenWord(text.trimmingCharacters(in: .whitespaces), t0, t1)
        }
        return words.isEmpty ? Turns.words(of: contents.compactMap { $0["text"] as? String }.joined(separator: " "), t0: 0, t1: duration) : words
    }
}

// MARK: - Notion with a pasted token

public struct NotionClient: Sendable {
    let http: HTTP
    let base: String
    public init(http: HTTP = HTTP(), base: String = "https://api.notion.com") {
        self.http = http
        self.base = base
    }

    private func headers(_ token: String) -> [String: String] { bearer(token).merging(["Notion-Version": "2026-12-01"]) { a, _ in a } }

    /// The 32-digit ID at the end of a Notion link's path, or the ID itself.
    public static func id(from link: String) -> String? {
        let path = link.split(separator: "?").first.map(String.init) ?? ""
        let hex = path.split(separator: "/").last.map { $0.filter { $0 != "-" } } ?? ""
        let id = String(hex.suffix(32))
        return id.count == 32 && id.allSatisfy(\.isHexDigit) ? id.lowercased() : nil
    }

    public enum Parent: Sendable, Equatable { case page(String), dataSource(String, titleProperty: String) }

    /// Finds out whether the link is a page or a database, and that the token may see it.
    public func resolve(_ link: String, token: String) async throws -> (Parent, name: String) {
        guard let id = Self.id(from: link) else { throw ServiceError(tr("The Notion link has no page ID. Open the page, choose Copy link and paste it again.")) }
        if let page = try? await http.json("GET", HTTP.url(base, "/v1/pages/\(id)"), headers: headers(token)) {
            return (.page(id), Self.title(page["properties"] as? [String: Any] ?? [:]) ?? tr("Notion page"))
        }
        do {
            let db = try await http.json("GET", HTTP.url(base, "/v1/databases/\(id)"), headers: headers(token))
            guard let source = (db["data_sources"] as? [[String: Any]])?.first?["id"] as? String else {
                throw ServiceError(tr("This Notion database has no data source."))
            }
            let schema = try await http.json("GET", HTTP.url(base, "/v1/data_sources/\(source)"), headers: headers(token))
            let title = (schema["properties"] as? [String: [String: Any]])?.first { $0.value["type"] as? String == "title" }?.key
            return (.dataSource(source, titleProperty: title ?? "title"), Self.plain(db["title"]) ?? tr("Notion database"))
        } catch let error as ServiceError where error.message.contains("404") {
            throw ServiceError(tr("Notion cannot see this page. Open it, go to ••• → Connections and add your connection."))
        }
    }

    private static func plain(_ rich: Any?) -> String? {
        let s = (rich as? [[String: Any]] ?? []).compactMap { $0["plain_text"] as? String }.joined()
        return s.isEmpty ? nil : s
    }

    private static func title(_ properties: [String: Any]) -> String? {
        properties.values.lazy.compactMap { ($0 as? [String: Any])?["title"] }.compactMap(plain).first
    }

    /// Creates the page, or replaces the content of the one made before. A page that is gone is made again.
    public func publish(title: String, markdown: String, in parent: Parent, updating page: String?, token: String,
                        content: Ledger.Content = .meeting) async throws -> (id: String, link: String) {
        let http = http.carrying(content)
        let text: [String: Any] = ["title": [["text": ["content": String(title.prefix(2000))]]]]
        if let page {
            do {
                _ = try await http.json("PATCH", HTTP.url(base, "/v1/pages/\(page)/markdown"), headers: headers(token),
                                        ["type": "replace_content", "replace_content": ["new_str": markdown], "markdown_version": "v2"])
                // The title property of any page answers to the ID "title".
                let reply = try await http.json("PATCH", HTTP.url(base, "/v1/pages/\(page)"), headers: headers(token), ["properties": ["title": text]])
                return (page, reply["url"] as? String ?? "")
            } catch let error as ServiceError where error.message.contains("404") {}
        }
        var body: [String: Any] = ["markdown": markdown, "markdown_version": "v2"]
        switch parent {
        case .page(let id):
            body["parent"] = ["type": "page_id", "page_id": id]
            body["properties"] = ["title": text]
        case .dataSource(let id, let property):
            body["parent"] = ["type": "data_source_id", "data_source_id": id]
            body["properties"] = [property: text]
        }
        let reply = try await http.json("POST", HTTP.url(base, "/v1/pages"), headers: headers(token), body)
        return (reply["id"] as? String ?? "", reply["url"] as? String ?? "")
    }
}
