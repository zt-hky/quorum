import CryptoKit
import Foundation
@testable import QuorumCore

/// Plays mcp.notion.com on this machine: discovery, registration, authorize, tokens that rotate, and the four tools the app uses.
/// What it answers follows Notion's documentation; no real account was behind it.
final class NotionStandIn: @unchecked Sendable {
    struct Page { var parent: [String: String], title: String, content: String }

    private let lock = NSLock()
    private var server: LoopbackServer?
    private var challenge = "", code = ""
    private var access = "", refresh = ""
    private var issued = 0
    private(set) var registrations = 0, refreshes = 0, revoked: [String] = [], calls: [String] = []
    private(set) var pages: [String: Page] = [:]
    /// Content longer than this is refused, as Notion refuses very large pages.
    var limit = 1_000_000

    var base: String { "http://127.0.0.1:\(server!.port)" }
    var resource: URL { URL(string: base + "/mcp")! }

    static func start() async throws -> NotionStandIn {
        let standIn = NotionStandIn()
        standIn.server = try await LoopbackServer(port: 0) { [unowned standIn] request in standIn.lock.withLock { standIn.answer(request) } }
        return standIn
    }

    func stop() { server?.stop() }

    /// The access token ends before its time.
    func expire() { lock.withLock { access = "gone" } }

    private func json(_ value: Any, _ status: Int = 200) -> LoopbackServer.Response {
        .init(status, headers: ["Content-Type": "application/json"], String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self))
    }

    private func tokens() -> [String: Any] {
        issued += 1
        (access, refresh) = ("access-\(issued)", "refresh-\(issued)")
        return ["access_token": access, "refresh_token": refresh, "expires_in": 3600, "token_type": "bearer"]
    }

    private func answer(_ request: LoopbackServer.Request) -> LoopbackServer.Response {
        let form = OAuth.pairs(URLComponents(string: "?" + String(decoding: request.body, as: UTF8.self))?.queryItems)
        switch request.path {
        case "/.well-known/oauth-protected-resource/mcp": return json(["resource": base + "/mcp", "authorization_servers": [base]])
        case "/.well-known/oauth-authorization-server":
            return json(["issuer": base, "authorization_endpoint": base + "/authorize", "token_endpoint": base + "/token",
                         "registration_endpoint": base + "/register", "revocation_endpoint": base + "/token", "code_challenge_methods_supported": ["S256"]])
        case "/register":
            registrations += 1
            return json(["client_id": "client-1"], 201)
        case "/authorize":
            let q = request.query
            guard q["client_id"] == "client-1", q["code_challenge_method"] == "S256", q["resource"] == base + "/mcp",
                  let redirect = q["redirect_uri"], redirect.hasPrefix("http://127.0.0.1:"), let state = q["state"] else { return .init(400) }
            (challenge, code) = (q["code_challenge"] ?? "", "code-1")
            var back = URLComponents(string: redirect)!
            back.queryItems = [.init(name: "code", value: code), .init(name: "state", value: state), .init(name: "iss", value: base)]
            return .init(302, headers: ["Location": back.string!])
        case "/token":
            if let token = form["token"] {
                revoked.append(token)
                return .init(200)
            }
            if form["grant_type"] == "authorization_code" {
                let proof = Data(SHA256.hash(data: Data((form["code_verifier"] ?? "").utf8))).base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
                guard form["code"] == code, proof == challenge else { return json(["error": "invalid_grant"], 400) }
                code = ""
                return json(tokens().merging(["workspace_name": "Acme"]) { a, _ in a })
            }
            guard form["refresh_token"] == refresh, form["client_id"] == "client-1" else { return json(["error": "invalid_grant"], 400) }
            refreshes += 1
            return json(tokens())
        case "/mcp":
            guard request.headers["authorization"] == "Bearer \(access)" else { return json(["error": "invalid_token"], 401) }
            let message = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
            let method = message["method"] as? String ?? "", params = message["params"] as? [String: Any] ?? [:]
            guard request.headers["mcp-method"] == method, request.headers["mcp-protocol-version"] == "2026-07-28" else { return .init(400) }
            if method == "tools/list" {
                return json(["jsonrpc": "2.0", "id": 1, "result": ["tools": ["notion-search", "notion-fetch", "notion-create-pages", "notion-update-page"]
                    .map { ["name": $0] }]])
            }
            let name = params["name"] as? String ?? ""
            guard request.headers["mcp-name"] == name else { return .init(400) }
            calls.append(name)
            let (text, isError) = tool(name, params["arguments"] as? [String: Any] ?? [:])
            let reply: [String: Any] = ["jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": text]], "isError": isError]]
            // Tool calls come back as a stream of events, as they may.
            let body = String(decoding: try! JSONSerialization.data(withJSONObject: reply), as: UTF8.self)
            return .init(200, headers: ["Content-Type": "text/event-stream"], "event: message\ndata: {\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\"}\n\nevent: message\ndata: \(body)\n\n")
        default: return .init(404)
        }
    }

    private func tool(_ name: String, _ arguments: [String: Any]) -> (String, Bool) {
        func text(_ value: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self) }
        switch name {
        case "notion-search":
            return (text(["results": [["id": "p1", "title": "Biên bản", "type": "page"], ["id": "d1", "title": "Meetings", "type": "database"],
                                      ["id": "u1", "title": "Lan", "type": "user"]]]), false)
        case "notion-fetch":
            return (text(["title": "Meetings", "text": #"<database><data-source url="collection://0123456789abcdef0123456789abcdef"><data-source-state>{"schema":{"Ngày":{"name":"Ngày","type":"date"},"Tên":{"name":"Tên","type":"title"}}}</data-source-state></data-source></database>"#]), false)
        case "notion-create-pages":
            let page = (arguments["pages"] as! [[String: Any]])[0]
            let content = page["content"] as? String ?? ""
            guard content.count <= limit else { return ("{\"code\":\"validation_error\",\"message\":\"content too large\"}", true) }
            let id = "page-\(pages.count + 1)"
            let title = (page["properties"] as? [String: String] ?? [:]).map { "\($0.key)=\($0.value)" }.joined()
            pages[id] = Page(parent: arguments["parent"] as? [String: String] ?? [:], title: title, content: content)
            return (text(["pages": [["id": id, "url": "https://notion.test/\(id)"]]]), false)
        case "notion-update-page":
            guard let id = arguments["page_id"] as? String, pages[id] != nil else { return ("{\"code\":\"object_not_found\"}", true) }
            if arguments["command"] as? String == "replace_content" {
                let content = arguments["new_str"] as? String ?? ""
                guard content.count <= limit else { return ("{\"code\":\"validation_error\"}", true) }
                pages[id]!.content = content
            } else {
                pages[id]!.title = (arguments["properties"] as? [String: String] ?? [:]).map { "\($0.key)=\($0.value)" }.joined()
            }
            return (text(["page_id": id]), false)
        default: return ("unknown tool", true)
        }
    }
}
