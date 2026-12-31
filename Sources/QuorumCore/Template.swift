import Foundation

/// What of one meeting is handed over, already cut down to what the output sends.
public struct Handover: Sendable {
    public var meeting: Meeting
    public var minutes: Minutes?
    public var transcript: Transcript?
    /// The step it is about.
    public var event: Output.Event
    /// Paths of the recording by track, "mic" and "system", for receivers on this Mac.
    public var audio: [String: String]?

    public init(_ meeting: Meeting, _ minutes: Minutes?, _ transcript: Transcript?, event: Output.Event = .written, audio: [String: String]? = nil) {
        self.meeting = meeting
        self.minutes = minutes
        self.transcript = transcript
        self.event = event
        self.audio = audio
    }

    public var markdown: String { Markdown.document(meeting, minutes: minutes, transcript: transcript) }

    /// What others get to know about the meeting itself. The bookkeeping of the app stays here: what went wrong, where it was sent to
    /// (with paths on this Mac), which AI was chosen.
    struct Facts: Encodable {
        var id: String, title: String, startedAt: Date, duration: Double, app: String?, speakerNames: [String: String], notes: String?

        init(_ m: Meeting) {
            (id, title, startedAt, duration, app, speakerNames) = (m.id, m.title, m.startedAt, m.duration, m.app, m.speakerNames)
            notes = m.notes.isEmpty ? nil : m.notes
        }
    }

    /// JSON with everything, for the default body of a custom request and for shell commands.
    public func payload() throws -> Data {
        struct Payload: Encodable {
            var schema_version = 1
            var event: Output.Event, meeting: Facts, minutes: Minutes?, transcript: Transcript?, markdown: String, audio: [String: String]?
        }
        return try Self.encoder.encode(Payload(event: event, meeting: Facts(meeting), minutes: minutes, transcript: transcript, markdown: markdown, audio: audio))
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    /// A made-up meeting for "Test" and "Preview", so that no real one leaves the Mac by trying something out.
    public static var sample: Handover {
        var meeting = Meeting(id: "sample", title: tr("Sample meeting"), startedAt: .now, app: "Google Meet")
        meeting.duration = 754
        meeting.state = .processed
        meeting.speakerNames = ["s1": "Lan"]
        let minutes = Minutes(title: meeting.title, summary: tr("A test from Quorum. The team agreed to ship on Friday."),
                              topics: [.init(title: tr("Release"), points: [.init(tr("Testing is nearly done."), t: 65)])],
                              decisions: [.init(tr("Ship on Friday."), t: 120)],
                              actions: [.init(task: tr("Write the release note"), owner: "Lan", due: tr("Friday"), t: 130)],
                              questions: [.init(tr("Who answers support that day?"), t: 300)])
        var turn = Turn(speaker: "s1", words: Turns.words(of: tr("We ship on Friday."), t0: 0, t1: 3))
        turn.id = 0
        return Handover(meeting, minutes, Transcript(engineID: "sample", engineName: "sample", seconds: 1, turns: [turn]))
    }
}

/// A request the user described: where to, with which headers, and a body with `{{placeholders}}`.
public struct RequestTemplate: Codable, Hashable, Sendable {
    public struct Header: Codable, Hashable, Sendable {
        public var name: String
        public var value: String
        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    public var method = "POST"
    public var url = ""
    public var headers: [Header] = []
    /// "default" (everything as JSON), "json" or "text".
    public var body = "default"
    public var template = ""
    /// Longer minutes are sent as several requests of at most this many characters; 0 sends them whole.
    public var split = 0
    /// Sign as Standard Webhooks with the secret "signing".
    public var sign = false
    /// Send the recording along when it is told that one ended.
    public var attachesAudio = false

    public init(method: String = "POST", url: String = "", headers: [Header] = [], body: String = "default", template: String = "",
                split: Int = 0, sign: Bool = false, attachesAudio: Bool = false) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.template = template
        self.split = split
        self.sign = sign
        self.attachesAudio = attachesAudio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        method = try c.decodeIfPresent(String.self, forKey: .method) ?? "POST"
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        headers = try c.decodeIfPresent([Header].self, forKey: .headers) ?? []
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? "default"
        template = try c.decodeIfPresent(String.self, forKey: .template) ?? ""
        split = try c.decodeIfPresent(Int.self, forKey: .split) ?? 0
        sign = try c.decodeIfPresent(Bool.self, forKey: .sign) ?? false
        attachesAudio = try c.decodeIfPresent(Bool.self, forKey: .attachesAudio) ?? false
    }

    public static let placeholders = ["event", "id", "title", "date", "date.iso", "duration", "attendees", "summary", "decisions", "actions", "questions",
                                      "minutes.markdown", "minutes.text", "minutes.html", "minutes.json", "meeting.json", "transcript.text", "transcript.json",
                                      "link"]

    private var texts: [String] { [url] + headers.map(\.value) + (body == "default" ? [] : [template]) }

    private func names(_ prefix: String) -> [String] {
        texts.flatMap(Self.pieces).reduce(into: []) { list, piece in
            if case .value(let name, _) = piece, name.hasPrefix(prefix), !list.contains(String(name.dropFirst(prefix.count))) {
                list.append(String(name.dropFirst(prefix.count)))
            }
        }
    }

    /// Where the request goes, as far as the template says.
    public var host: String {
        let after = url.range(of: "://").map { url[$0.upperBound...] } ?? url[...]
        return String(after.prefix { !"/?#".contains($0) })
    }

    /// The secrets to ask the user for. They are kept in the Keychain.
    public var secretNames: [String] { names("secret.") + (sign ? ["signing"] : []) }
    /// The other values to ask the user for.
    public var configNames: [String] { names("config.") }

    // MARK: Rendering

    enum Piece {
        case text(Substring)
        case value(String, filters: [Substring])
    }

    /// One pass over the template, so that `{{` said in a meeting is never read as a placeholder.
    static func pieces(_ template: String) -> [Piece] {
        var out: [Piece] = [], rest = template[...], text = template.startIndex
        while let open = rest.range(of: "{{") {
            guard let close = template.range(of: "}}", range: open.upperBound..<template.endIndex),
                  let match = template[open.upperBound..<close.lowerBound].wholeMatch(of: #/\s*([A-Za-z][A-Za-z0-9_.]*)((?:\|[a-z]+(?::[0-9]+)?)*)\s*/#)
            else {
                rest = template[template.index(after: open.lowerBound)...]
                continue
            }
            if text < open.lowerBound { out.append(.text(template[text..<open.lowerBound])) }
            out.append(.value(String(match.1), filters: match.2.split(separator: "|")))
            text = close.upperBound
            rest = template[text...]
        }
        if text < template.endIndex { out.append(.text(template[text...])) }
        return out
    }

    /// Every request this meeting takes, in order. `masked` shows secrets by their name, for previews.
    public func requests(_ handover: Handover, config: [String: String], secrets: [String: String], masked: Bool = false) throws -> [Outgoing] {
        // The long value the template uses is what is cut into parts.
        let long = split > 0 && body != "default"
            ? Self.pieces(template).lazy.compactMap { piece -> String? in
                if case .value(let name, _) = piece, ["minutes.markdown", "minutes.text", "transcript.text"].contains(name) { name } else { nil }
            }.first
            : nil
        let parts: [String?] = long.map { Self.chunks(value($0, handover).text, limit: split) } ?? [nil]

        return try parts.map { part in
            func resolve(_ name: String, _ filters: [Substring]) throws -> (text: String, json: () -> Any, secret: Bool) {
                if name.hasPrefix("secret.") || name.hasPrefix("config.") {
                    let key = String(name.dropFirst(7)), isSecret = name.hasPrefix("s")
                    if isSecret, masked { return ("<\(key)>", { "<\(key)>" }, true) }
                    guard let value = (isSecret ? secrets : config)[key], !value.isEmpty else {
                        throw ServiceError(tr("“\(key)” is not filled in yet."))
                    }
                    return (value, { value }, isSecret)
                }
                guard Self.placeholders.contains(name) else { throw ServiceError(tr("There is no placeholder {{\(name)}}.")) }
                var value = self.value(name, handover)
                if let part, name == long { value.text = part }
                if name == "minutes.text" { value.text = Self.plain(value.text) }
                for filter in filters {
                    if filter.hasPrefix("truncate:"), let count = Int(filter.dropFirst(9)) {
                        value.text = String(value.text.prefix(count))
                    } else if filter == "slack" {
                        value.text = value.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                            .replacingOccurrences(of: ">", with: "&gt;")
                    } else if filter != "json" {
                        throw ServiceError(tr("There is no filter “\(filter)”."))
                    }
                }
                let text = value.text
                if filters.contains("json") { return (Self.json(value.json()), value.json, false) }
                return (text, filters.isEmpty && part == nil ? value.json : { text.isEmpty ? NSNull() as Any : text }, false)
            }
            func fill(_ template: String, escape: (String) -> String) throws -> String {
                try Self.pieces(template).map { piece in
                    switch piece {
                    case .text(let text): String(text)
                    case .value(let name, let filters): escape(try resolve(name, filters).text)
                    }
                }.joined()
            }

            // A secret that begins the address is the address itself (Slack, Teams) and goes in as it is.
            var address = ""
            for (i, piece) in Self.pieces(url).enumerated() {
                switch piece {
                case .text(let text): address += text
                case .value(let name, let filters):
                    let value = try resolve(name, filters)
                    address += value.secret && (masked || i == 0) ? value.text : Self.encoded(value.text, keeping: ":@")
                }
            }
            let headers = try headers.filter { !$0.name.isEmpty }.map {
                Header($0.name, try fill($0.value) { $0.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: " ") })
            }

            var content = "", type = "text/plain; charset=utf-8"
            switch body {
            case "default":
                content = String(decoding: try handover.payload(), as: UTF8.self)
                type = "application/json"
            case "json":
                var inString = false, escaped = false
                for piece in Self.pieces(template) {
                    switch piece {
                    case .text(let text):
                        content += text
                        for c in text {
                            if escaped { escaped = false } else if c == "\\" { escaped = inString } else if c == "\"" { inString.toggle() }
                        }
                    case .value(let name, let filters):
                        let value = try resolve(name, filters)
                        // Between quotes the text is escaped; on its own it becomes a JSON value.
                        content += inString ? String(Self.json(value.text).dropFirst().dropLast()) : Self.json(value.json())
                    }
                }
                guard (try? JSONSerialization.jsonObject(with: Data(content.utf8), options: .fragmentsAllowed)) != nil else {
                    throw ServiceError(tr("The body is not valid JSON after filling it in. Put text placeholders between quotes."))
                }
                type = "application/json"
            default:
                content = try fill(template) { $0 }
            }
            let typed = headers.contains { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }
            return Outgoing(method: method, url: address, headers: (typed ? [] : [Header("Content-Type", type)]) + headers, body: content)
        }
    }

    private func value(_ name: String, _ handover: Handover) -> (text: String, json: () -> Any) {
        let meeting = handover.meeting, minutes = handover.minutes
        func text(_ s: String) -> (String, () -> Any) { (s, { s.isEmpty ? NSNull() as Any : s }) }
        func list(_ items: [String]) -> (String, () -> Any) { (items.map { "- \($0)" }.joined(separator: "\n"), { items }) }
        func object(_ value: some Encodable) -> Any {
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            return (try? JSONSerialization.jsonObject(with: e.encode(value), options: .fragmentsAllowed)) ?? NSNull()
        }
        switch name {
        case "event": return text(handover.event.rawValue)
        case "id": return text(meeting.id)
        case "title": return text(meeting.title)
        case "date": return text(meeting.startedAt.long)
        case "date.iso": return text(meeting.startedAt.formatted(.iso8601))
        case "duration": return (clock(meeting.duration), { Int(meeting.duration) })
        case "attendees": return (meeting.attendees(handover.transcript).joined(separator: ", "), { meeting.attendees(handover.transcript) })
        case "summary": return text(minutes?.summary ?? "")
        case "decisions": return list(minutes?.decisions.map(\.text) ?? [])
        case "questions": return list(minutes?.questions.map(\.text) ?? [])
        case "actions":
            let actions = minutes?.actions ?? []
            return (list(actions.map { a in
                let who = [a.owner, a.due.map { tr("due \($0)") }].compactMap { $0 }.joined(separator: ", ")
                return who.isEmpty ? a.task : "\(a.task) (\(who))"
            }).0, { object(actions) })
        case "minutes.markdown", "minutes.text": return text(Markdown.document(meeting, minutes: minutes, transcript: nil))
        case "minutes.html": return text(NotesHTML.document(meeting, minutes: minutes, transcript: nil))
        case "minutes.json": return (minutes.map { Self.json(object($0)) } ?? "", { minutes.map(object) ?? NSNull() })
        case "meeting.json": return (Self.json(object(Handover.Facts(meeting))), { object(Handover.Facts(meeting)) })
        case "transcript.text":
            return text(handover.transcript?.turns.map { "\(meeting.name(of: $0.speaker)) (\(clock($0.t0))): \($0.text)" }.joined(separator: "\n") ?? "")
        case "transcript.json": return (handover.transcript.map { Self.json(object($0)) } ?? "", { handover.transcript.map(object) ?? NSNull() })
        case "link": return text("quorum://open?id=\(meeting.id)")
        default: return text("")
        }
    }

    static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes, .sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    static func encoded(_ s: String, keeping: String = "") -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~" + keeping)) ?? ""
    }

    /// Markdown without its marks, for chats that show it as it is.
    static func plain(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var line = String(line)
            for (mark, symbol) in [("- [ ] ", "☐ "), ("- [x] ", "☑ "), ("- ", "• "), ("### ", ""), ("## ", ""), ("# ", "")] where line.hasPrefix(mark) {
                line = symbol + line.dropFirst(mark.count)
                break
            }
            return line
        }.joined(separator: "\n")
    }

    /// Pieces of at most `limit` characters, cut between lines. A heading stays with what follows it.
    static func chunks(_ text: String, limit: Int) -> [String] {
        func size(_ s: String) -> Int { s.unicodeScalars.count }
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(line)
            while size(line) > limit {
                let head = String(line.unicodeScalars.prefix(limit))
                let cut = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
                lines.append(cut)
                line = String(line.unicodeScalars.dropFirst(size(cut))).trimmingCharacters(in: .whitespaces)
            }
            lines.append(line)
        }
        var out: [String] = [], current: [String] = [], used = 0
        func flush(_ lines: [String]) {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { out.append(text) }
        }
        for line in lines {
            if used + size(line) > limit, !current.isEmpty {
                var carried: [String] = []
                while let last = current.last, last.isEmpty || last.hasPrefix("#") { carried.insert(current.removeLast(), at: 0) }
                if current.isEmpty || carried.reduce(size(line), { $0 + size($1) + 1 }) > limit {
                    current += carried
                    carried = []
                }
                flush(current)
                current = carried
                used = carried.reduce(0) { $0 + size($1) + 1 }
            }
            current.append(line)
            used += size(line) + 1
        }
        flush(current)
        return out.isEmpty ? [""] : out
    }
}

/// One rendered request.
public struct Outgoing: Sendable, Equatable {
    public var method: String
    public var url: String
    public var headers: [RequestTemplate.Header]
    public var body: String
    /// Goes with the body, which then becomes the field "payload" of a form.
    public var file: File?

    public struct File: Sendable, Equatable {
        public var name: String, type: String, data: Data
        public init(name: String, type: String, data: Data) { (self.name, self.type, self.data) = (name, type, data) }

        /// A second of silence, for "Test" and "Preview".
        public static let sample = File(name: "sample.wav", type: "audio/wav", data: Wav.header(frames: sampleRate) + Data(count: sampleRate * 2))
    }

    /// The bytes on the wire, and their type when that is not the one of the headers.
    func sent() -> (body: Data, type: String?) {
        guard let file else { return (Data(body.utf8), nil) }
        let boundary = "quorum-\(UUID().uuidString)"
        let type = headers.last { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value ?? "text/plain; charset=utf-8"
        var form = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"payload\"\r\nContent-Type: \(type)\r\n\r\n\(body)\r\n".utf8)
        form += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(file.name)\"\r\nContent-Type: \(file.type)\r\n\r\n".utf8)
        form += file.data
        form += Data("\r\n--\(boundary)--\r\n".utf8)
        return (form, "multipart/form-data; boundary=\(boundary)")
    }

    public var preview: String {
        (["\(method) \(url)"] + headers.map { "\($0.name): \($0.value)" } + ["", body] + (file.map { ["", "file: \($0.name) (\($0.type))"] } ?? [])).joined(separator: "\n")
    }

    public var curl: String {
        func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
        let shown = file == nil ? headers : headers.filter { $0.name.caseInsensitiveCompare("Content-Type") != .orderedSame }
        let content = file.map { ["--form-string \(quoted("payload=\(body)"))", "-F \(quoted("file=@\($0.name);type=\($0.type)"))"] } ?? ["--data-binary \(quoted(body))"]
        return (["curl -X \(method) \(quoted(url))"] + shown.map { "-H \(quoted("\($0.name): \($0.value)"))" } + content).joined(separator: " \\\n  ")
    }
}

/// Ready-made requests. Endpoints and limits as their documentation had them in December 2026.
public enum Preset: String, CaseIterable, Sendable {
    case webhook, slack, teams, telegram, zalo

    public var name: String {
        switch self {
        case .webhook: "Webhook"
        case .slack: "Slack"
        case .teams: "Microsoft Teams"
        case .telegram: "Telegram"
        case .zalo: "Zalo Bot"
        }
    }

    public var request: RequestTemplate {
        switch self {
        case .webhook:
            RequestTemplate(url: "https://")
        case .slack:
            RequestTemplate(url: "{{secret.url}}", body: "json", template: """
                {"text": "{{minutes.text|slack}}"}
                """, split: 3900)
        case .teams:
            // A Workflows webhook takes an Adaptive Card of at most 28 KB.
            RequestTemplate(url: "{{secret.url}}", body: "json", template: """
                {"type": "message", "attachments": [{"contentType": "application/vnd.microsoft.card.adaptive", "content": {
                  "$schema": "http://adaptivecards.io/schemas/adaptive-card.json", "type": "AdaptiveCard", "version": "1.4",
                  "body": [{"type": "TextBlock", "wrap": true, "text": "{{minutes.text}}"}]}}]}
                """, split: 7000)
        case .telegram:
            RequestTemplate(url: "https://api.telegram.org/bot{{secret.token}}/sendRichMessage", body: "json", template: """
                {"chat_id": "{{config.chat_id}}", "rich_message": {"markdown": "{{minutes.markdown}}"}}
                """, split: 32_000)
        case .zalo:
            RequestTemplate(url: "https://bot-api.zaloplatforms.com/bot{{secret.token}}/sendMessage", body: "json", template: """
                {"chat_id": "{{config.chat_id}}", "text": "{{minutes.markdown}}", "parse_mode": "markdown"}
                """, split: 2000)
        }
    }

    /// Chats get the minutes without the long parts.
    public var leftOut: Set<String> { self == .webhook ? [] : ["topics", "notes", "transcript"] }
}
