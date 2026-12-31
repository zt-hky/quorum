import CryptoKit
import Foundation

/// What was sent and what still has to go, in `deliveries.json` of the library.
public struct Deliveries: Codable, Equatable, Sendable {
    public struct Attempt: Codable, Hashable, Sendable {
        public var at: Date
        public var output: String
        public var meeting: String
        public var error: String?
        /// The step before the minutes it was about.
        public var step: Output.Event?
        public init(at: Date = .now, output: String, meeting: String, error: String? = nil, step: Output.Event? = nil) {
            self.at = at
            self.output = output
            self.meeting = meeting
            self.step = step
            self.error = error
        }
    }

    /// A custom request that did not get through.
    public struct Pending: Codable, Hashable, Sendable {
        /// Part of `webhook-id`, the same on every retry.
        public var id: String
        public var output: String
        public var meeting: String
        public var attempts: Int
        /// Requests of this delivery that did arrive.
        public var done: Int
        /// When to try again by itself; nil waits for the user.
        public var due: Date?
        /// The step before the minutes it is about.
        public var step: Output.Event?
        /// What the requests said when they were last sent.
        var digest: String?
        public init(id: String, output: String, meeting: String, attempts: Int = 0, done: Int = 0, due: Date? = nil, step: Output.Event? = nil) {
            self.id = id
            self.output = output
            self.meeting = meeting
            self.attempts = attempts
            self.done = done
            self.due = due
            self.step = step
        }

        /// Parts go on where they stopped only when they are the same parts. After an edit the cuts have moved, so everything is sent
        /// again, under an ID the receiver has not seen.
        public mutating func prepare(for requests: [Outgoing]) {
            var hash = SHA256()
            for request in requests { hash.update(data: Data("\(request.method) \(request.url)\n\(request.body)\u{0}".utf8)) }
            let new = hash.finalize().map { String(format: "%02x", $0) }.joined()
            if let digest, digest != new { (id, done) = (UUID().uuidString.lowercased(), 0) }
            digest = new
        }
    }

    public var log: [Attempt] = []
    public var queue: [Pending] = []
    public init() {}

    public mutating func record(_ attempt: Attempt) { log = Array((log + [attempt]).suffix(50)) }

    public func pending(_ output: String, _ meeting: String, step: Output.Event? = nil) -> Pending? {
        queue.first { $0.output == output && $0.meeting == meeting && $0.step == step }
    }

    public func last(_ output: String, _ meeting: String) -> Attempt? { log.last { $0.output == output && $0.meeting == meeting } }

    /// Replaces what was waiting for this output, meeting and step; nil clears it.
    public mutating func wait(_ pending: Pending?, output: String, meeting: String, step: Output.Event? = nil) {
        queue.removeAll { $0.output == output && $0.meeting == meeting && $0.step == step }
        if let pending { queue.append(pending) }
    }

    /// Of a meeting that was deleted nothing is kept: an error of a service may repeat what it was sent.
    public mutating func forget(_ meeting: String) {
        log.removeAll { $0.meeting == meeting }
        queue.removeAll { $0.meeting == meeting }
    }

    /// Seconds until the next try by itself, nil when it is the user's turn.
    public static func delay(afterAttempt attempt: Int, retryAfter: TimeInterval? = nil) -> TimeInterval? {
        let delays: [TimeInterval] = [5, 30, 120]
        guard attempt >= 1, attempt <= delays.count else { return nil }
        return max(delays[attempt - 1], min(retryAfter ?? 0, 3600))
    }
}

extension Library {
    public func deliveries() -> Deliveries { readOrSetAside(Deliveries.self, "deliveries.json") ?? Deliveries() }
    public func save(_ deliveries: Deliveries) throws { try Self.write(deliveries, root.appending(path: "deliveries.json")) }
}

/// Signing as in https://www.standardwebhooks.com, with a shared secret.
public enum StandardWebhooks {
    public static func signature(id: String, timestamp: Int, body: Data, secret: String) throws -> String {
        let encoded = secret.hasPrefix("whsec_") ? String(secret.dropFirst(6)) : secret
        guard let key = Data(base64Encoded: encoded), !key.isEmpty else { throw ServiceError(tr("The signing secret is not base64. It usually begins with whsec_.")) }
        let code = HMAC<SHA256>.authenticationCode(for: Data("\(id).\(timestamp).".utf8) + body, using: SymmetricKey(data: key))
        return "v1,\(Data(code).base64EncodedString())"
    }
}

/// Sends the rendered requests of a custom output.
public struct HTTPDelivery: Sendable {
    public struct Result: Sendable {
        /// Requests that arrived, counting the ones of earlier attempts.
        public var done: Int
        /// A "url" or "link" the last reply named.
        public var link: String?
        public var reply = ""
        public var error: String?
        /// Worth trying again by itself.
        public var retryable = false
        public var retryAfter: TimeInterval?
    }

    let http: HTTP
    public init(http: HTTP = HTTP()) { self.http = http }

    /// This Mac, or a machine beside it, by its number or by a name that no public server can have.
    static func isOwnNetwork(_ host: String) -> Bool {
        let parts = host.split(separator: "."), numbers = parts.compactMap { Int($0) }
        return Gate.isThisMac(host) || host.hasSuffix(".local") || !host.isEmpty && !host.contains(".") && !host.contains(":")
            || numbers.count == 4 && parts.count == 4
                && (numbers[0] == 10 || numbers[0] == 127 || numbers[0] == 192 && numbers[1] == 168
                    || numbers[0] == 172 && (16...31).contains(numbers[1]) || numbers[0] == 100 && (64...127).contains(numbers[1]))
    }

    /// HTTPS, or plain HTTP to a machine on the user's own network.
    public static func address(_ text: String) throws -> URL {
        guard let url = URL(string: text), let host = url.host(), !host.isEmpty, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            // The address may hold a secret, so it is not repeated.
            throw ServiceError(tr("The address of the request is not valid."))
        }
        if scheme == "http" {
            guard isOwnNetwork(host) else { throw ServiceError(tr("Use https:// for \(host). Plain http:// is only for this Mac and your own network.")) }
        }
        return url
    }

    /// `secrets` are removed from whatever comes back before it is shown or logged.
    public func send(_ requests: [Outgoing], from done: Int = 0, id: String, signing: String? = nil, secrets: [String] = [],
                     content: Ledger.Content = .meeting, now: Date = .now) async -> Result {
        let http = http.carrying(content)
        var result = Result(done: min(done, requests.count))
        func mask(_ s: String) -> String { secrets.filter { !$0.isEmpty }.reduce(s) { $0.replacingOccurrences(of: $1, with: "•••") } }
        for (i, outgoing) in requests.enumerated().dropFirst(result.done) {
            do {
                var request = URLRequest(url: try Self.address(outgoing.url))
                request.httpMethod = outgoing.method
                outgoing.headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.name) }
                let (body, type) = outgoing.sent(), messageID = "msg_\(id)_\(i)"
                if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
                request.setValue(messageID, forHTTPHeaderField: "Idempotency-Key")
                if let signing {
                    // Signed anew on every attempt: receivers refuse old timestamps.
                    let time = Int(now.timeIntervalSince1970)
                    request.setValue(messageID, forHTTPHeaderField: "webhook-id")
                    request.setValue("\(time)", forHTTPHeaderField: "webhook-timestamp")
                    request.setValue(try StandardWebhooks.signature(id: messageID, timestamp: time, body: body, secret: signing), forHTTPHeaderField: "webhook-signature")
                }
                // Headers and body carry secrets, so a redirect to another host is not followed.
                let (data, response) = try await http.load(request, body: body, sameHost: true)
                let status = response.statusCode
                let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                result.reply = mask(String(decoding: data.prefix(2048), as: UTF8.self))
                // Telegram, Zalo and GraphQL say "no" with a status that says "yes".
                let refused = object?["ok"] as? Bool == false || (object?["errors"] as? [Any])?.isEmpty == false
                guard (200..<300).contains(status), !refused else {
                    let detail = mask((object?["description"] as? String) ?? HTTP.errorText(data))
                    result.error = tr("\(request.url?.host() ?? "") returned error \(status). \(detail)")
                    result.retryable = status == 408 || status == 429 || status >= 500
                    result.retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
                    return result
                }
                result.done = i + 1
                result.link = [object?["url"], object?["link"]].lazy.compactMap { $0 as? String }.first { $0.hasPrefix("http") } ?? result.link
            } catch let error as URLError {
                result.error = mask(tr("No connection to \(URL(string: outgoing.url)?.host() ?? ""): \(error.localizedDescription)"))
                result.retryable = error.code != .cancelled
                return result
            } catch {
                result.error = mask(error.localizedDescription)
                return result
            }
        }
        return result
    }

    /// Nor down to plain HTTP on the same one.
    static func staysOnHost(_ from: URL?, _ to: URL?) -> Bool {
        from?.host() == to?.host() && (from?.scheme == to?.scheme || to?.scheme == "https")
    }
}
