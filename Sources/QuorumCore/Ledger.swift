import Foundation
import os

/// What left this Mac: when, what kind, how much, where to and from which meeting. Never the content itself.
public struct Ledger: Codable, Equatable, Sendable {
    public enum Content: String, Codable, CaseIterable, Sendable {
        case audio, transcript, minutes
        /// Minutes together with the transcript.
        case meeting
        /// Title, time and notes, before there is a transcript.
        case details
        case signIn
        /// A question to a service with nothing from a meeting in it: which models it has, which pages.
        case lookup

        public var title: String {
            switch self {
            case .audio: tr("Audio")
            case .transcript: tr("Transcript")
            case .minutes: tr("Minutes")
            case .meeting: tr("Minutes and transcript")
            case .details: tr("Title, time and notes")
            case .signIn: tr("Sign-in")
            case .lookup: tr("Look-up, nothing from a meeting")
            }
        }
    }

    public struct Entry: Codable, Hashable, Identifiable, Sendable {
        public var id = UUID()
        public var at: Date
        public var content: Content
        public var bytes: Int
        /// A host name, or the name of the output for what is not a web address.
        public var place: String
        public var meeting: String?
    }

    /// Oldest first.
    public private(set) var entries: [Entry] = []
    public static let limit = 500

    public init() {}

    public init(from decoder: Decoder) throws {
        entries = try decoder.container(keyedBy: CodingKeys.self).decode([Lossy<Entry>].self, forKey: .entries).compactMap(\.value)
    }

    /// A long recording goes out in many requests: those of ten minutes with the same content and goal are one line.
    mutating func add(_ content: Content, bytes: Int, to place: String, meeting: String?, at: Date = .now) -> UUID {
        if let i = entries.lastIndex(where: { $0.content == content && $0.place == place && $0.meeting == meeting && at.timeIntervalSince($0.at) < 600 }) {
            entries[i].bytes += bytes
            return entries[i].id
        }
        let entry = Entry(at: at, content: content, bytes: bytes, place: place, meeting: meeting)
        entries = (entries + [entry]).suffix(Self.limit)
        return entry.id
    }

    /// Takes back what did not get out after all.
    mutating func remove(_ bytes: Int, from id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].bytes -= bytes
        if entries[i].bytes <= 0 { entries.remove(at: i) }
    }
}

extension Library {
    public func ledger() -> Ledger { (try? Self.read(Ledger.self, root.appending(path: "ledger.json"))) ?? Ledger() }
    public func save(_ ledger: Ledger) throws { try Self.write(ledger, root.appending(path: "ledger.json")) }
}

/// The one way out of this Mac. Every request, tunnel and hand-over asks here at the moment it is made, whichever screen, link or
/// retry began it, so "Nothing leaves this Mac" holds even where a button was forgotten.
public final class Gate: Sendable {
    public static let shared = Gate()

    private struct State {
        var isClosed = false
        var ledger = Ledger()
        var changed: (@Sendable (Ledger) -> Void)?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(nothingLeaves: Bool = false) { state.withLock { $0.isClosed = nothingLeaves } }

    public var nothingLeaves: Bool {
        get { state.withLock { $0.isClosed } }
        set { state.withLock { $0.isClosed = newValue } }
    }

    public var ledger: Ledger { state.withLock { $0.ledger } }

    /// Forgets what left; the switch and what comes next are not touched.
    public func clearLedger() {
        state.withLock { s in
            s.ledger = Ledger()
            s.changed?(s.ledger)
        }
    }

    /// Goes on with the ledger of earlier runs. `changed` gets every new state, in order and on any thread.
    public func keep(_ ledger: Ledger, changed: @escaping @Sendable (Ledger) -> Void) {
        state.withLock { ($0.ledger, $0.changed) = (ledger, changed) }
    }

    /// Only this very Mac. Another machine in the same network is not.
    public static func isThisMac(_ host: String?) -> Bool {
        guard let host = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return host == "localhost" || host == "::1" || parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    public func check(_ place: String) throws {
        if nothingLeaves { throw Self.refusal(place) }
    }

    private static func refusal(_ place: String) -> ServiceError { ServiceError(tr("“Nothing leaves this Mac” is on, so nothing went to \(place).")) }

    /// Written down before it goes: a crash on the way must not hide it.
    public struct Exit: Sendable { let entry: UUID, bytes: Int }

    @discardableResult
    public func leave(for place: String, _ content: Ledger.Content, bytes: Int, meeting: String?) throws -> Exit {
        try state.withLock { s in
            guard !s.isClosed else { throw Self.refusal(place) }
            // An empty question left too.
            let bytes = max(bytes, 1)
            let entry = s.ledger.add(content, bytes: bytes, to: place, meeting: meeting)
            s.changed?(s.ledger)
            return Exit(entry: entry, bytes: bytes)
        }
    }

    /// There was no connection, so nothing went out.
    func undo(_ exit: Exit) {
        state.withLock { s in
            s.ledger.remove(exit.bytes, from: exit.entry)
            s.changed?(s.ledger)
        }
    }
}

/// An item of a list that a newer version wrote in a way this one cannot read costs only itself.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
