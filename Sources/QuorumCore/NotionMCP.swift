import Foundation

/// A page or database the minutes can go into.
public struct NotionPlace: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var isDatabase: Bool
    public init(id: String, title: String, isDatabase: Bool) {
        self.id = id
        self.title = title
        self.isDatabase = isDatabase
    }
}

/// Notion through its hosted MCP server, which signs people in without a server of ours. Tool names are read from the server, and
/// its replies are taken apart leniently: they are written for a model to read.
public struct NotionMCP: Sendable {
    public static let server = URL(string: "https://mcp.notion.com/mcp")!
    private static let version = "2026-07-28"

    let http: HTTP
    let endpoint: URL
    let token: @Sendable (_ rejected: String?) async throws -> String

    public init(http: HTTP = HTTP(), endpoint: URL = NotionMCP.server, token: @escaping @Sendable (String?) async throws -> String) {
        self.http = http
        self.endpoint = endpoint
        self.token = token
    }

    // MARK: Protocol

    private func rpc(_ method: String, _ params: [String: Any], name: String? = nil, carrying content: Ledger.Content = .lookup) async throws -> [String: Any] {
        var params = params
        params["_meta"] = ["io.modelcontextprotocol/protocolVersion": Self.version, "io.modelcontextprotocol/clientCapabilities": [String: Any](),
                           "io.modelcontextprotocol/clientInfo": ["name": "Quorum", "version": "1"]] as [String: Any]
        let body = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params] as [String: Any])
        var rejected: String?
        while true {
            let access = try await token(rejected)
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            for (field, value) in ["Authorization": "Bearer \(access)", "Content-Type": "application/json", "Accept": "application/json, text/event-stream",
                                   "MCP-Protocol-Version": Self.version, "Mcp-Method": method, "Mcp-Name": name] {
                request.setValue(value, forHTTPHeaderField: field)
            }
            do {
                let (data, response) = try await http.carrying(content).send(request, body: body)
                let isStream = response.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/event-stream") == true
                guard let reply = Self.reply(data, isStream: isStream) else { throw unreadable }
                if let error = reply["error"] as? [String: Any] { throw ServiceError("Notion: \(error["message"] as? String ?? "\(error)")") }
                guard let result = reply["result"] as? [String: Any] else { throw unreadable }
                return result
            } catch let error as ServiceError where rejected == nil && error.message.contains("401") {
                // The access token can end before its time; one new one is worth a try.
                rejected = access
            }
        }
    }

    private var unreadable: ServiceError { ServiceError(tr("\(endpoint.host() ?? "") returned data that could not be read.")) }

    /// The JSON-RPC answer, whether it came as JSON or as a stream of events.
    static func reply(_ data: Data, isStream: Bool) -> [String: Any]? {
        func object(_ d: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
        guard isStream else { return object(data) }
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        return text.components(separatedBy: "\n\n").lazy.compactMap { event -> [String: Any]? in
            let lines = event.split(separator: "\n").filter { $0.hasPrefix("data:") }.map { $0.dropFirst(5).drop { $0 == " " } }
            return object(Data(lines.joined(separator: "\n").utf8))
        }.first { $0["result"] != nil || $0["error"] != nil }
    }

    /// The server's own name for each tool this app uses.
    func tools() async throws -> [String: String] {
        var names: [String] = [], cursor: String?
        repeat {
            let result = try await rpc("tools/list", cursor.map { ["cursor": $0] } ?? [:])
            names += (result["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            cursor = result["nextCursor"] as? String
        } while cursor != nil
        return Dictionary(uniqueKeysWithValues: ["search", "fetch", "create-pages", "update-page"].compactMap { tool in
            (names.first { $0 == "notion-\(tool)" } ?? names.first { $0 == tool || $0.hasSuffix("-\(tool)") }).map { (tool, $0) }
        })
    }

    private func call(_ tool: String, _ tools: [String: String], _ arguments: [String: Any], carrying content: Ledger.Content = .lookup) async throws -> String {
        guard let name = tools[tool] else { throw ServiceError(tr("Notion no longer offers the tool “\(tool)”. Update Quorum or use a token.")) }
        let result = try await rpc("tools/call", ["name": name, "arguments": arguments], name: name, carrying: content)
        let text = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        if result["isError"] as? Bool == true { throw ServiceError("Notion: \(text.prefix(400))") }
        return text
    }

    // MARK: Replies

    private static func objects(in value: Any) -> [[String: Any]] {
        if let d = value as? [String: Any] { return [d] + d.values.flatMap { objects(in: $0) } }
        return (value as? [Any])?.flatMap { objects(in: $0) } ?? []
    }

    private static func parsed(_ text: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(text.utf8)) }

    static func places(_ text: String) -> [NotionPlace]? {
        guard let results = (parsed(text) as? [String: Any])?["results"] as? [[String: Any]] else { return nil }
        return results.compactMap { r in
            guard let id = r["id"] as? String, let type = r["type"] as? String, ["page", "database", "data_source"].contains(type) else { return nil }
            return NotionPlace(id: id, title: r["title"] as? String ?? id, isDatabase: type != "page")
        }
    }

    /// The first page a reply to `create-pages` names.
    static func created(_ text: String) -> (id: String, link: String)? {
        guard let value = parsed(text) else { return nil }
        return objects(in: value).lazy.compactMap { d -> (String, String)? in
            guard let id = d["id"] as? String else { return nil }
            return (id, d["url"] as? String ?? "https://www.notion.so/\(id.replacingOccurrences(of: "-", with: ""))")
        }.first
    }

    /// The data source of a database and the name of its title column, from what `fetch` shows.
    static func dataSource(_ text: String) -> (id: String, titleProperty: String)? {
        let shown = (parsed(text) as? [String: Any])?["text"] as? String ?? text
        guard let source = shown.firstMatch(of: #/collection://([0-9a-fA-F-]{32,36})/#) else { return nil }
        let title = shown.firstMatch(of: #/"name"\s*:\s*"([^"]+)"\s*,\s*"type"\s*:\s*"title"/#).map { String($0.1) }
            ?? shown.firstMatch(of: #/"([^"]+)"\s*:\s*\{[^{}]*"type"\s*:\s*"title"/#).map { String($0.1) }
        return (String(source.1), title ?? "title")
    }

    // MARK: Using it

    public func search(_ query: String) async throws -> [NotionPlace] {
        let text = try await call("search", try await tools(), ["query": query.isEmpty ? "meeting" : query])
        guard let places = Self.places(text) else { throw unreadable }
        return places
    }

    public struct Published: Sendable, Equatable {
        public var id: String
        public var link: String
        /// The transcript's own page, when it did not fit in one.
        public var transcriptPage: String?
    }

    /// Creates the page, or replaces the content of the one made before. `full` has everything; a transcript too large for one call
    /// goes into a page of its own below `short`.
    public func publish(title: String, full: String, short: String, transcript: String?, into place: NotionPlace,
                        updating previous: (id: String, transcriptPage: String?)?) async throws -> Published {
        let content = transcript == nil ? Ledger.Content.minutes : .meeting
        let tools = try await tools()
        var titleProperty = "title"
        var parent: [String: Any] = ["page_id": place.id]
        if place.isDatabase {
            guard let source = Self.dataSource(try await call("fetch", tools, ["id": place.id])) else {
                throw ServiceError(tr("This Notion database has no data source."))
            }
            titleProperty = source.titleProperty
            parent = ["data_source_id": source.id]
        }

        func create(_ parent: [String: Any], _ property: String, _ title: String, _ text: String) async throws -> (id: String, link: String) {
            let reply = try await call("create-pages", tools, ["parent": parent, "pages": [["properties": [property: title], "content": text] as [String: Any]]], carrying: content)
            guard let page = Self.created(reply) else { throw unreadable }
            return page
        }
        func replace(_ page: String, _ text: String) async throws {
            _ = try await call("update-page", tools, ["page_id": page, "command": "replace_content", "new_str": text], carrying: content)
        }
        func tooLarge(_ error: ServiceError) -> Bool { transcript != nil && error.message.contains("validation_error") }
        func child(of page: String) async throws -> String {
            try await create(["page_id": page], "title", tr("Transcript"), transcript ?? "").id
        }
        func link(_ id: String) -> String { "https://www.notion.so/\(id.replacingOccurrences(of: "-", with: ""))" }

        if let previous {
            do {
                var page = previous.transcriptPage
                if let old = page, let transcript {
                    // Replacing the content would delete the child page unless it is named again.
                    try await replace(previous.id, short + "\n<page url=\"\(link(old))\">\(tr("Transcript"))</page>")
                    try await replace(old, transcript)
                } else {
                    do { try await replace(previous.id, full) } catch let error as ServiceError where tooLarge(error) {
                        try await replace(previous.id, short)
                        page = try await child(of: previous.id)
                    }
                }
                _ = try await call("update-page", tools, ["page_id": previous.id, "command": "update_properties", "properties": [titleProperty: title]], carrying: content)
                return Published(id: previous.id, link: link(previous.id), transcriptPage: page)
            } catch let error as ServiceError where error.message.contains("object_not_found") || error.message.contains("Could not find") {
                // Deleted in Notion: made again below.
            }
        }
        do {
            let page = try await create(parent, titleProperty, title, full)
            return Published(id: page.id, link: page.link)
        } catch let error as ServiceError where tooLarge(error) {
            let page = try await create(parent, titleProperty, title, short)
            return Published(id: page.id, link: page.link, transcriptPage: try await child(of: page.id))
        }
    }
}
