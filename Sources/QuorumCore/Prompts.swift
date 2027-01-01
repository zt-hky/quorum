import Foundation

/// Instructions for the minutes that the user saved by name.
public struct MinutesPrompt: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var text: String

    public init(id: String = UUID().uuidString, name: String, text: String) {
        (self.id, self.name, self.text) = (id, name, text)
    }

    /// What it is called in lists; one may be saved without a name.
    public var title: String { name.isEmpty ? tr("My own prompt") : name }
}

/// Prompts to start from, in the language of the app. Short, so that a small model holds them beside the talk.
public enum PromptStarter: CaseIterable, Sendable {
    case standard, management, technical, customer

    public var name: String {
        switch self {
        case .standard: tr("Standard minutes")
        case .management: tr("For management")
        case .technical: tr("Technical")
        case .customer: tr("Customer meeting")
        }
    }

    public var text: String {
        switch self {
        case .standard:
            tr("Write formal minutes (MoM).\n- Summary: why we met, who was there, the main outcome, and the next meeting if one was set.\n- Topics: one per item, with what was discussed and how it ended.\n- Decisions: each one with who made it.\n- Actions: every task, each with its owner and deadline.\n- Open questions: risks and everything still open.")
        case .management:
            tr("Write for management, who read this in two minutes.\n- Summary: the outcome and what needs their attention, three sentences at most.\n- Topics: three at most, only what changes a plan, a date, cost or risk, one or two short points each.\n- Decisions: what was decided.\n- Actions: only the important ones, with owner and deadline.\n- Open questions: what management has to decide or unblock.\nLeave out background and back-and-forth.")
        case .technical:
            tr("Write technical minutes.\n- Summary: the problem and what was chosen.\n- Topics: one per problem or design, with the options compared, the reasons for and against, and versions, numbers, errors and ticket IDs exactly as said.\n- Decisions: the choice and why.\n- Actions: with owner, deadline and ticket.\n- Open questions: what is still unknown or has to be tested.")
        case .customer:
            tr("Write minutes of a meeting with a customer.\n- Summary: who the customer is, what they want and where things stand.\n- Topics: their needs, their objections with our answers, and what we promised. Quote them where the wording matters.\n- Decisions: what both sides agreed.\n- Actions: the next step first, then what we and they will do, with owner and deadline.\n- Open questions: what is still unclear to them or to us.")
        }
    }
}

/// How the minutes are to be written, as the user picks it: as the writer sees fit, as one kind of meeting, or after a saved prompt.
public enum MinutesChoice: Hashable, Sendable {
    case open
    case kind(MinutesKind)
    case prompt(MinutesPrompt)

    public var name: String {
        switch self {
        case .open: tr("The AI chooses")
        case .kind(let kind): kind.name
        case .prompt(let prompt): prompt.title
        }
    }
}

extension Meeting {
    /// What the user picks for this meeting alone.
    public mutating func choose(_ choice: MinutesChoice) {
        (kind, prompt, writerChooses) = switch choice {
        case .open: (nil, nil, true)
        case .kind(let kind): (kind, nil, nil)
        case .prompt(let prompt): (.own, prompt, nil)
        }
    }

    /// Keeps the copy in step with the prompt the minutes were just written after.
    public mutating func took(_ used: MinutesPrompt?) {
        if let used, prompt?.id == used.id { prompt = used }
    }
}

extension AppSettings {
    /// How minutes are written when a meeting says nothing else.
    public var defaultChoice: MinutesChoice {
        get {
            guard minutesKind == .own else { return minutesKind.map(MinutesChoice.kind) ?? .open }
            return (prompts.first { $0.id == minutesPromptID } ?? prompts.first).map(MinutesChoice.prompt) ?? .open
        }
        set {
            (minutesKind, minutesPromptID) = switch newValue {
            case .open: (nil, nil)
            case .kind(let kind): (kind, nil)
            case .prompt(let prompt): (.own, prompt.id)
            }
        }
    }

    /// How the minutes of `meeting` are written. A saved prompt counts as it reads now; the meeting's copy stands in where it is not saved.
    public func choice(for meeting: Meeting) -> MinutesChoice {
        switch meeting.kind {
        case .own?:
            if let copy = meeting.prompt { return .prompt(prompts.first { $0.id == copy.id } ?? copy) }
            // A meeting from before prompts had names.
            if case .prompt = defaultChoice { return defaultChoice }
            return prompts.first.map(MinutesChoice.prompt) ?? .open
        case let kind?: return .kind(kind)
        case nil: return meeting.writerChooses == true ? .open : defaultChoice
        }
    }

    /// The prompts to pick from for `meeting`: the saved ones, and its own when that one is not among them.
    public func prompts(for meeting: Meeting) -> [MinutesPrompt] {
        guard meeting.kind == .own, let copy = meeting.prompt, !prompts.contains(where: { $0.id == copy.id }) else { return prompts }
        return prompts + [copy]
    }

    /// Keeps `prompt` in place of the saved one it was, or as a new one at the end.
    public mutating func save(_ prompt: MinutesPrompt) {
        if let i = prompts.firstIndex(where: { $0.id == prompt.id }) { prompts[i] = prompt } else { prompts.append(prompt) }
    }

    /// Without the default prompt the writer chooses.
    public mutating func deletePrompt(_ id: String) {
        prompts.removeAll { $0.id == id }
        if minutesPromptID == id { defaultChoice = .open }
    }

    /// What the writer of `meeting`'s minutes is told.
    public func brief(for meeting: Meeting, keywords: [Keyword]) -> MinutesWriter.Brief {
        var brief = MinutesWriter.Brief(language: minutesLanguage, instructions: minutesInstructions, keywords: keywords, request: meeting.request ?? "")
        switch choice(for: meeting) {
        case .open: break
        case .kind(let kind): brief.kind = kind
        // One that says nothing yet asks for nothing.
        case .prompt(let prompt): if !prompt.text.isEmpty { (brief.kind, brief.prompt) = (.own, prompt) }
        }
        return brief
    }
}
