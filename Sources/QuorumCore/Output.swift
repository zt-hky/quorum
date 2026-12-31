import Foundation

/// One place the minutes can go, as the user set it up.
public struct Output: Codable, Hashable, Identifiable, Sendable {
    /// Parts of a meeting that can be left out of what is sent.
    public enum Part: String, Codable, CaseIterable, Sendable { case summary, decisions, actions, topics, questions, notes, transcript }

    /// A step of a meeting at which an output is called by itself. The names are part of the payload that others read.
    public enum Event: String, Codable, CaseIterable, Sendable {
        case recorded = "recording.finished"
        case transcribed = "transcript.ready"
        case written = "minutes.ready"
    }

    /// Outputs that came from version 0.2 keep the IDs "notion", "folder", "webhook", "command" and "hub".
    public var id: String
    /// Not an enum: a kind from a newer version must not fail decoding.
    public var kind: String
    public var name: String
    public var isOn = true
    /// When it is sent to by itself. Only requests and commands know more than `written`.
    public var events: Set<Event> = []
    /// Settings of the kind: folder, list, page, chat ID. Never a secret.
    public var config: [String: String] = [:]
    public var leftOut: Set<String> = []
    /// Kind "http" only.
    public var request: RequestTemplate?

    public init(id: String = UUID().uuidString, kind: String, name: String, isOn: Bool = true, events: Set<Event> = [],
                config: [String: String] = [:], leftOut: Set<String> = [], request: RequestTemplate? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.isOn = isOn
        self.events = events
        self.config = config
        self.leftOut = leftOut
        self.request = request
    }

    public var isAuto: Bool { !events.isEmpty }
    /// Requests and commands feed other programs, which may want the earlier steps too.
    public var knowsSteps: Bool { kind == "http" || kind == "command" }

    /// How versions up to 0.3.0 said it.
    private enum Old: CodingKey { case isAuto }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? kind
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? false
        if let names = try c.decodeIfPresent([String].self, forKey: .events) {
            events = Set(names.compactMap(Event.init))
        } else if try decoder.container(keyedBy: Old.self).decodeIfPresent(Bool.self, forKey: .isAuto) == true {
            events = [.written]
        }
        config = try c.decodeIfPresent([String: String].self, forKey: .config) ?? [:]
        leftOut = try c.decodeIfPresent(Set<String>.self, forKey: .leftOut) ?? []
        request = try c.decodeIfPresent(RequestTemplate.self, forKey: .request)
    }

    /// Keychain account of one of its secrets. The Notion token of version 0.2 stays where it was.
    public func account(_ secret: String) -> String { id == "notion" && secret == "token" ? "notion" : "output.\(id).\(secret)" }

    public func sends(_ part: Part) -> Bool { !leftOut.contains(part.rawValue) }

    /// The meeting with only what this output sends. Called because a transcript is ready, it gets the transcript.
    public func pick(_ meeting: Meeting, _ minutes: Minutes?, _ transcript: Transcript?, at event: Event = .written) -> (Meeting, Minutes?, Transcript?) {
        var meeting = meeting, minutes = minutes
        if !sends(.notes) { meeting.notes = "" }
        if !sends(.summary) { minutes?.summary = "" }
        if !sends(.decisions) { minutes?.decisions = [] }
        if !sends(.actions) { minutes?.actions = [] }
        if !sends(.topics) { minutes?.topics = [] }
        if !sends(.questions) { minutes?.questions = [] }
        minutes?.leaveOut(Set(Part.allCases.filter { !sends($0) }))
        return (meeting, minutes, sends(.transcript) || event == .transcribed ? transcript : nil)
    }

    /// The outputs that version 0.2 described with one pair of switches each.
    static func migrated(from old: [String: Any]) -> [Output] {
        func flag(_ key: String) -> Bool { old[key] as? Bool ?? false }
        func text(_ key: String) -> String { old[key] as? String ?? "" }
        func output(_ id: String, _ kind: String, _ name: String, _ config: [String: String] = [:], _ request: RequestTemplate? = nil) -> Output {
            Output(id: id, kind: kind, name: name, isOn: flag("\(id)On"), events: flag("\(id)Auto") ? [.written] : [], config: config, request: request)
        }
        var list: [Output] = []
        if flag("notionOn") || !text("notionParent").isEmpty { list.append(output("notion", "notion", "Notion", ["parent": text("notionParent")])) }
        if !text("hubName").isEmpty { list.append(output("hub", "hub", text("hubName"))) }
        if flag("folderOn") || !text("folder").isEmpty { list.append(output("folder", "folder", tr("Markdown folder"), ["folder": text("folder")])) }
        if flag("webhookOn") || !text("webhook").isEmpty {
            var request = Preset.webhook.request
            request.url = text("webhook")
            request.sign = false
            list.append(output("webhook", "http", "Webhook", [:], request))
        }
        if flag("commandOn") || !text("command").isEmpty { list.append(output("command", "command", tr("Shell command"), ["command": text("command")])) }
        return list
    }
}
