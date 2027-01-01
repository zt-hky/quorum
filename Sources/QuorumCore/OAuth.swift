import CryptoKit
import Foundation
import Network

/// Just enough HTTP on 127.0.0.1 to receive the browser coming back from a sign-in.
public final class LoopbackServer: @unchecked Sendable {
    public struct Request: Sendable {
        public var method: String
        public var path: String
        public var query: [String: String]
        public var headers: [String: String]
        public var body: Data
    }

    public struct Response: Sendable {
        public var status: Int
        public var headers: [String: String]
        public var body: String
        public init(_ status: Int = 200, headers: [String: String] = [:], _ body: String = "") {
            self.status = status
            self.headers = headers
            self.body = body
        }
    }

    public private(set) var port: UInt16 = 0
    private let listener: NWListener
    private let queue = DispatchQueue(label: "quorum.loopback")

    /// Port 0 takes any free port.
    public init(port: UInt16, handler: @escaping @Sendable (Request) -> Response) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            Self.read(connection, Data(), handler)
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: done.resume()
                case .failed(let error):
                    listener.cancel()
                    done.resume(throwing: error)
                default: return
                }
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: queue)
        }
        self.port = listener.port?.rawValue ?? port
    }

    public func stop() { listener.cancel() }

    private static func read(_ connection: NWConnection, _ received: Data, _ handler: @escaping @Sendable (Request) -> Response) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, finished, error in
            let received = received + (data ?? Data())
            if let request = parse(received) {
                let response = handler(request)
                var head = "HTTP/1.1 \(response.status) \(response.status < 400 ? "OK" : "Error")\r\nConnection: close\r\nContent-Length: \(response.body.utf8.count)\r\n"
                head += response.headers.map { "\($0.key): \($0.value)\r\n" }.joined()
                connection.send(content: Data((head + "\r\n" + response.body).utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if finished || error != nil || received.count > 4_000_000 {
                connection.cancel()
            } else {
                read(connection, received, handler)
            }
        }
    }

    /// Nil until the whole request is here.
    static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        var lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3, let url = URLComponents(string: String(first[1])) else { return nil }
        let headers = Dictionary(lines.compactMap { line -> (String, String)? in
            line.firstIndex(of: ":").map { (line[..<$0].lowercased(), line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces)) }
        }) { a, _ in a }
        let body = data[end.upperBound...], length = headers["content-length"].flatMap(Int.init) ?? 0
        // A negative length would trap below.
        guard length >= 0, body.count >= length else { return nil }
        return Request(method: String(first[0]), path: url.path, query: OAuth.pairs(url.queryItems), headers: headers, body: Data(body.prefix(length)))
    }
}

/// What a sign-in leaves in the Keychain.
public struct OAuthGrant: Codable, Equatable, Sendable {
    public var clientID: String
    public var access: String
    public var refresh: String?
    public var expiry: Date
    /// The name of the account, to show what the app is connected to.
    public var workspace: String?
    public var resource: String
    public var tokenEndpoint: String
    public var revocationEndpoint: String?
}

/// OAuth 2.1 for an app without a server: PKCE, a client that registers itself, and a loopback address to come back to.
public struct OAuth: Sendable {
    public static let ports: [UInt16] = [53682, 0]

    let http: HTTP
    public init(http: HTTP = HTTP()) { self.http = http.carrying(.signIn) }

    struct Server: Sendable {
        var authorization: String, token: String, registration: String?, revocation: String?, issuer: String
    }

    static func pairs(_ items: [URLQueryItem]?) -> [String: String] {
        Dictionary((items ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
    }

    static func form(_ fields: [(String, String)]) -> Data {
        Data(fields.map { "\($0.0)=\(RequestTemplate.encoded($0.1))" }.joined(separator: "&").utf8)
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func challenge(_ verifier: String) -> String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return base64url(Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    /// Asks the resource which server signs people in for it, and that server where its doors are.
    func discover(_ resource: URL) async throws -> Server {
        var parts = URLComponents(url: resource, resolvingAgainstBaseURL: false)!
        parts.path = "/.well-known/oauth-protected-resource" + resource.path
        let protected = try await http.json("GET", parts.url!)
        guard protected["resource"] as? String == resource.absoluteString, let issuer = (protected["authorization_servers"] as? [String])?.first else {
            throw ServiceError(tr("\(resource.host() ?? "") does not describe how to sign in."))
        }
        let found = try await http.json("GET", HTTP.url(issuer, "/.well-known/oauth-authorization-server"))
        guard found["issuer"] as? String == issuer, (found["code_challenge_methods_supported"] as? [String])?.contains("S256") == true,
              let authorization = found["authorization_endpoint"] as? String, let token = found["token_endpoint"] as? String else {
            throw ServiceError(tr("\(resource.host() ?? "") does not describe how to sign in."))
        }
        return Server(authorization: authorization, token: token, registration: found["registration_endpoint"] as? String,
                      revocation: found["revocation_endpoint"] as? String, issuer: issuer)
    }

    /// Registers this install once; the ID is kept and used again.
    private func register(_ server: Server, name: String, redirect: String) async throws -> String {
        guard let endpoint = server.registration.flatMap(URL.init) else { throw ServiceError(tr("This service does not let apps register themselves.")) }
        let reply = try await http.json("POST", endpoint, ["client_name": name, "redirect_uris": [redirect], "grant_types": ["authorization_code", "refresh_token"],
                                                           "response_types": ["code"], "token_endpoint_auth_method": "none"])
        guard let id = reply["client_id"] as? String else { throw ServiceError(tr("This service does not let apps register themselves.")) }
        return id
    }

    /// Opens the browser with `open` and waits until it comes back. `clientID` is the one of an earlier sign-in.
    public func signIn(to resource: URL, name: String, clientID: String?, ports: [UInt16] = OAuth.ports, timeout: Duration = .seconds(300),
                       open: @escaping @Sendable (URL) -> Void) async throws -> OAuthGrant {
        let server = try await discover(resource)
        let state = Self.random(), verifier = Self.random()
        let (answers, answer) = AsyncStream.makeStream(of: [String: String].self)
        // The iPhone app closes the page by itself.
        #if os(macOS)
            let done = tr("Signed in. You can close this tab and go back to Quorum.")
        #else
            let done = tr("Signed in. Going back to Quorum…")
        #endif
        let handler: @Sendable (LoopbackServer.Request) -> LoopbackServer.Response = { request in
            guard request.path == "/callback", request.query["state"] == state else { return .init(404) }
            answer.yield(request.query)
            return .init(headers: ["Content-Type": "text/html; charset=utf-8"],
                         "<!doctype html><meta charset=utf-8><title>Quorum</title><body style=\"font:16px -apple-system;margin:4em\">\(NotesHTML.escape(done))")
        }
        var listener: LoopbackServer?
        for port in ports where listener == nil { listener = try? await LoopbackServer(port: port, handler: handler) }
        guard let listener else { throw ServiceError(tr("No free port is left for the sign-in.")) }
        defer { listener.stop() }
        let redirect = "http://127.0.0.1:\(listener.port)/callback"
        // A new client registers the fixed address; a loopback port may differ afterwards (RFC 8252).
        let client: String = if let clientID { clientID } else {
            try await register(server, name: name, redirect: "http://127.0.0.1:\(Self.ports[0])/callback")
        }

        guard var parts = URLComponents(string: server.authorization) else { throw ServiceError(tr("This address is not valid: \(server.authorization)")) }
        parts.percentEncodedQuery = String(decoding: Self.form([("response_type", "code"), ("client_id", client), ("redirect_uri", redirect),
                                                                ("code_challenge", Self.challenge(verifier)), ("code_challenge_method", "S256"),
                                                                ("state", state), ("resource", resource.absoluteString)]), as: UTF8.self)
        open(parts.url!)

        let reply = try await withThrowingTaskGroup(of: [String: String]?.self) { group in
            group.addTask {
                for await query in answers { return query }
                return nil
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next() ?? nil
        }
        try Task.checkCancellation()
        guard let reply else { throw ServiceError(tr("The sign-in did not come back from the browser. Try again.")) }
        if let error = reply["error"] { throw ServiceError(tr("The sign-in was refused: \(reply["error_description"] ?? error)")) }
        // A reply that names another server is an answer to someone else's question (RFC 9207).
        guard reply["iss"] == nil || reply["iss"] == server.issuer, let code = reply["code"] else {
            throw ServiceError(tr("The sign-in did not come back from the browser. Try again."))
        }
        let tokens = try await token(server.token, [("grant_type", "authorization_code"), ("code", code), ("client_id", client),
                                                    ("redirect_uri", redirect), ("code_verifier", verifier), ("resource", resource.absoluteString)])
        return OAuthGrant(clientID: client, access: tokens.access, refresh: tokens.refresh, expiry: tokens.expiry, workspace: tokens.workspace,
                          resource: resource.absoluteString, tokenEndpoint: server.token, revocationEndpoint: server.revocation)
    }

    func token(_ endpoint: String, _ fields: [(String, String)]) async throws -> (access: String, refresh: String?, expiry: Date, workspace: String?) {
        var request = URLRequest(url: try HTTP.url(endpoint, ""))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await http.send(request, body: Self.form(fields))
        guard let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let access = reply["access_token"] as? String else {
            throw ServiceError(tr("\(request.url?.host() ?? "") returned data that could not be read."))
        }
        return (access, reply["refresh_token"] as? String, .now.addingTimeInterval(reply["expires_in"] as? Double ?? 3600), reply["workspace_name"] as? String)
    }
}

/// The tokens of one sign-in. Refresh tokens rotate, so only one refresh runs at a time and the new pair is saved before it is used.
public actor OAuthSession {
    private let http: HTTP
    private let load: @Sendable () -> OAuthGrant?
    private let save: @Sendable (OAuthGrant?) throws -> Void
    private var refreshing: Task<String, Error>?

    public init(http: HTTP = HTTP(), load: @escaping @Sendable () -> OAuthGrant?, save: @escaping @Sendable (OAuthGrant?) throws -> Void) {
        self.http = http.carrying(.signIn)
        self.load = load
        self.save = save
    }

    private var signInAgain: ServiceError {
        #if os(macOS)
            ServiceError(tr("The sign-in has ended. Sign in again in Settings → Share."))
        #else
            ServiceError(tr("The sign-in has ended. Open the output and sign in again."))
        #endif
    }

    /// `rejected` is a token the service just refused.
    public func token(rejected: String? = nil) async throws -> String {
        if let refreshing { return try await refreshing.value }
        guard let grant = load() else { throw signInAgain }
        if grant.access != rejected, grant.expiry > .now.addingTimeInterval(60) { return grant.access }
        let task = Task { try await refresh(grant) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func refresh(_ grant: OAuthGrant) async throws -> String {
        guard let refresh = grant.refresh else { throw signInAgain }
        do {
            let tokens = try await OAuth(http: http).token(grant.tokenEndpoint, [("grant_type", "refresh_token"), ("refresh_token", refresh),
                                                                                 ("client_id", grant.clientID), ("resource", grant.resource)])
            var new = grant
            new.access = tokens.access
            new.refresh = tokens.refresh ?? refresh
            new.expiry = tokens.expiry
            try save(new)
            return new.access
        } catch let error as ServiceError where error.message.contains("invalid_grant") {
            // Ended for good: after 180 days, or revoked in the service.
            try save(nil)
            throw signInAgain
        }
    }

    /// Forgets the grant and takes it back at the service. Forgetting works without the service too; then this throws, because
    /// the access stays until the user ends it there.
    public func disconnect() async throws {
        guard let grant = load() else { return try save(nil) }
        var isRevoked = false
        if let url = grant.revocationEndpoint.flatMap(URL.init), let refresh = grant.refresh {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            isRevoked = (try? await http.send(request, body: OAuth.form([("token", refresh), ("client_id", grant.clientID)]))) != nil
        }
        try save(nil)
        if !isRevoked { throw ServiceError(tr("Quorum forgot the sign-in, but Notion was not told. Remove Quorum under Connections in Notion’s settings.")) }
    }
}
