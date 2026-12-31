import Foundation

/// What a `quorum://` link asks for. Shortcuts and scripts use them, but any app and any web page can open one as well.
public enum AppLink: Equatable, Sendable {
    case record, stop
    /// `last` or the ID of a meeting.
    case open(String)
    /// `engines` and `writers` replace the ones switched on in Settings.
    case process(String, engines: [String]?, writers: [String]?)

    public init?(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        func list(_ name: String) -> [String]? { value(name)?.split(separator: ",").map(String.init) }
        let id = value("id") ?? "last"
        switch url.host() {
        case "record": self = .record
        case "stop": self = .stop
        case "open": self = .open(id)
        case "process": self = .process(id, engines: list("engines"), writers: list("writers"))
        default: return nil
        }
    }
}

extension AppSettings {
    /// The online services among these that the user did not switch on for automatic use, by name. A link may not send a meeting
    /// to them without asking.
    public func unasked(engines: [String], writers: [String]) -> [String] {
        cloud.filter { engines.contains($0.id) && !$0.isLocal && !self.engines.contains($0.id) }.map(\.name)
            + providers.filter { writers.contains($0.id) && !$0.isLocal && !self.writers.contains($0.id) }.map(\.name)
    }
}
