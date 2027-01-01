import QuorumCore
import SwiftUI

// How both apps name, add and change outputs.

extension Output {
    var symbol: String {
        switch kind {
        case "notion": "doc.richtext"
        case "notes": "note.text"
        case "reminders": "checklist"
        case "folder": "folder"
        case "command": "terminal"
        case "hub": "tray.and.arrow.up"
        default: "paperplane"
        }
    }

    // A new output of each kind, as it is added.
    static var appleNotes: Output { Output(kind: "notes", name: tr("Apple Notes"), config: ["folder": "Quorum"]) }
    static var appleReminders: Output { Output(kind: "reminders", name: tr("Apple Reminders"), config: ["list": "Quorum"]) }
    static var markdownFolder: Output { Output(kind: "folder", name: tr("Markdown folder")) }
    static var notion: Output { Output(kind: "notion", name: "Notion") }
    static func http(_ preset: Preset) -> Output { Output(kind: "http", name: preset.name, leftOut: preset.leftOut, request: preset.request) }

    /// What a value of a custom request is called where it is asked for.
    static func label(_ name: String) -> String {
        switch name {
        case "url": tr("Webhook URL")
        case "token": tr("Bot token")
        case "chat_id": tr("Chat ID")
        case "signing": tr("Signing secret")
        default: name
        }
    }

    mutating func connectNotion(_ workspace: String?) {
        config["auth"] = "oauth"
        config["workspace"] = workspace
    }

    mutating func disconnectNotion() {
        for key in ["auth", "workspace", "place", "placeName", "database"] { config[key] = nil }
    }

    mutating func choose(_ place: NotionPlace) {
        config["place"] = place.id
        config["placeName"] = place.title
        config["database"] = place.isDatabase ? "true" : nil
    }

    /// What the pasted token and link reach, said for the user.
    func checkNotionToken() async throws -> String {
        let (parent, name) = try await NotionClient().resolve(config["parent"] ?? "", token: Keychain.get(account("token")))
        if case .page = parent { return tr("Connected. Minutes become pages inside “\(name)”.") }
        return tr("Connected. Minutes become rows in “\(name)”.")
    }

    /// The requests for a made-up meeting, cut down like a real one at that step.
    func samples(secrets: [String: String], masked: Bool = false, at step: Event) throws -> [Outgoing] {
        let all = Handover.sample, template = request ?? RequestTemplate()
        let (meeting, minutes, transcript) = pick(all.meeting, step == .written ? all.minutes : nil, step == .recorded ? nil : all.transcript, at: step)
        var requests = try template.requests(Handover(meeting, minutes, transcript, event: step), config: config, secrets: secrets, masked: masked)
        if step == .recorded, template.attachesAudio, !requests.isEmpty { requests[0].file = .sample }
        return requests
    }
}

extension Output.Part {
    var title: String {
        switch self {
        case .summary: tr("Summary")
        case .decisions: tr("Decisions")
        case .actions: tr("To do")
        case .topics: tr("Topics")
        case .questions: tr("Open questions")
        case .notes: tr("Notes")
        case .transcript: tr("Transcript")
        }
    }
}

extension Binding where Value == Output {
    /// Whether it is called by itself at this step.
    func on(_ event: Output.Event) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.events.contains(event) },
                      set: { if $0 { wrappedValue.events.insert(event) } else { wrappedValue.events.remove(event) } })
    }

    func sends(_ part: Output.Part) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.sends(part) },
                      set: { if $0 { wrappedValue.leftOut.remove(part.rawValue) } else { wrappedValue.leftOut.insert(part.rawValue) } })
    }

    func text(_ key: String) -> Binding<String> {
        Binding<String>(get: { wrappedValue.config[key] ?? "" }, set: { wrappedValue.config[key] = $0 })
    }

    func flag(_ key: String) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.config[key] == "true" }, set: { wrappedValue.config[key] = $0 ? "true" : nil })
    }
}
