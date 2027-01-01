import Foundation
import FoundationModels

/// Apple's own model on this device: no key, no download, no internet. It holds little at once, so a meeting goes to it in parts.
public enum AppleWriter {
    /// Why it cannot write in `language` (empty is the language of the app), in words for the user; nil when it can.
    public static func problem(language: String = "") -> String? {
        guard #available(macOS 26, iOS 26, *) else { return tr("This device has no Apple Intelligence.") }
        let code = language.isEmpty ? L10n.language : language
        return switch SystemLanguageModel.default.availability {
        case .available: SystemLanguageModel.default.supportsLocale(Locale(identifier: code)) ? nil : tr("Apple Intelligence does not write \(L10n.name(of: code)) yet.")
        case .unavailable(.deviceNotEligible): tr("This device has no Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled): tr("Apple Intelligence is off. Switch it on in the system's settings.")
        default: tr("Apple Intelligence is not ready yet. The system fetches its model by itself, which can take a while.")
        }
    }

    static func answer(_ system: String, _ user: String) async throws -> String {
        guard #available(macOS 26, iOS 26, *) else { throw ServiceError(tr("This device has no Apple Intelligence.")) }
        if let problem = problem() { throw ServiceError(problem) }
        return try await LanguageModelSession(instructions: system).respond(to: user).content
    }

    static func minutes(_ lines: [String], _ meeting: Meeting, _ brief: MinutesWriter.Brief) async throws -> Minutes {
        guard #available(macOS 26, iOS 26, *) else { throw ServiceError(tr("This device has no Apple Intelligence.")) }
        if let problem = problem(language: brief.language) { throw ServiceError(problem) }
        var brief = brief
        (brief.asksTerms, brief.asksTables) = (false, false)
        let budget = try budget(brief)
        let drafts = try await inParts(lines, budget) { part in
            let draft = MinutesWriter.grounded(try await write(MinutesWriter.user(lines: part, meeting: meeting), meeting, brief), in: part)
            // The first part decides for the others.
            brief.kind = brief.kind ?? draft.kind ?? .general
            return draft
        }
        guard drafts.count > 1 else { return drafts[0] }
        // A small model that is given all drafts to merge drops half of what they say. Only the name and the summary are written anew.
        var whole = MinutesWriter.joined(drafts), heads = drafts.map { "\($0.title): \($0.summary)" }
        whole.kind = brief.kind
        while heads.count > 1 {
            let fewer = try await inParts(heads, budget) { try await summarise($0, brief) }
            guard fewer.count < heads.count else { break }
            if fewer.count == 1 { (whole.title, whole.summary) = (fewer[0].title, fewer[0].summary) }
            heads = fewer.map { "\($0.title): \($0.summary)" }
        }
        return whole
    }

    /// Tokens of transcript in one part: about five minutes of talk. Given more it still fits, but the model leaves out most tasks; measured
    /// on an iPhone 17 Pro Max. What the user asks shares the little the model holds, and a long prompt leaves less for the talk.
    static func budget(_ brief: MinutesWriter.Brief) throws -> Int {
        let asked = [brief.request, brief.instructions, brief.prompt?.text ?? ""].reduce(0) { $0 + MinutesWriter.tokens($1) }
        let left = min(1_500, 2_000 - asked)
        guard left >= 500 else {
            throw ServiceError(tr("What you ask of the minutes is too long for Apple Intelligence. Shorten it, or let another AI write them."))
        }
        return left
    }

    /// Each part that turns out too long is halved.
    @available(macOS 26, iOS 26, *)
    private static func inParts(_ lines: [String], _ budget: Int, _ work: (ArraySlice<String>) async throws -> Minutes) async throws -> [Minutes] {
        var waiting = Array(MinutesWriter.parts(lines, budget: budget).reversed()), out: [Minutes] = []
        while let part = waiting.popLast() {
            try Task.checkCancellation()
            do { out.append(try await work(part)) } catch where trouble(error) == .tooLong && part.count > 1 {
                let middle = part.startIndex + part.count / 2
                waiting += [part[middle...], part[..<middle]]
            }
        }
        return out
    }

    @available(macOS 26, iOS 26, *)
    private static func write(_ user: String, _ meeting: Meeting, _ brief: MinutesWriter.Brief) async throws -> Minutes {
        func parsed(_ text: String) throws -> Minutes { try MinutesWriter.parse(text, duration: meeting.duration) }
        do {
            return try parsed(try await ask(MinutesWriter.smallSystem(brief), user, schema(brief), brief))
        } catch where trouble(error) == .refused {
            // Talk about illness, a dismissal or a quarrel can pass for harmful. Apple allows rewriting such text, though only as plain text.
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            return try parsed(try await patiently { try await LanguageModelSession(model: model, instructions: locale(brief) + MinutesWriter.system(brief)).respond(to: user, options: options).content })
        }
    }

    @available(macOS 26, iOS 26, *)
    private static func summarise(_ parts: ArraySlice<String>, _ brief: MinutesWriter.Brief) async throws -> Minutes {
        let text = DynamicGenerationSchema(type: String.self)
        let schema = try GenerationSchema(root: .init(name: "Head", properties: [
            .init(name: "title", description: "name of the whole meeting, 3-10 words, its main subject", schema: text),
            .init(name: "summary", description: "2-4 sentences about the whole meeting: what it was about, what was settled, what is still in the way", schema: text),
        ]), dependencies: [])
        let asked = brief.request.isEmpty ? "" : " The user asks of these minutes: \(brief.request)"
        let system = "You are given short summaries of the consecutive parts of one meeting. Write one title and one summary of the whole meeting, in \(brief.languageName). Only what the summaries say.\(asked)"
        return try MinutesWriter.parse(try await ask(system, parts.joined(separator: "\n"), schema, brief), duration: 0)
    }

    @available(macOS 26, iOS 26, *)
    private static func ask(_ system: String, _ user: String, _ schema: GenerationSchema, _ brief: MinutesWriter.Brief) async throws -> String {
        try await patiently { try await LanguageModelSession(instructions: locale(brief) + system).respond(to: user, schema: schema, options: options).content.jsonString }
    }

    @available(macOS 26, iOS 26, *)
    private static var options: GenerationOptions { GenerationOptions(temperature: 0.2) }

    /// Apple trained the model on these very words.
    private static func locale(_ brief: MinutesWriter.Brief) -> String {
        let code = brief.language.isEmpty ? L10n.language : brief.language
        return code == "en" ? "" : "The person's locale is \(code == "vi" ? "vi_VN" : code). You MUST respond in \(brief.languageName).\n\n"
    }

    /// An app in the background gets the model only now and then, so a refusal for that reason is waited out, for an hour at most.
    private static func patiently<T>(_ work: () async throws -> T) async throws -> T {
        for _ in 0..<120 {
            do { return try await work() } catch where trouble(error) == .busy { try await Task.sleep(for: .seconds(30)) }
        }
        return try await work()
    }

    private enum Trouble { case tooLong, refused, busy, other }

    private static func trouble(_ error: any Error) -> Trouble {
        // The SDK of macOS 26, with which the Mac app can be built too, does not know these.
        #if canImport(FoundationModels, _version: 2)
            if #available(macOS 27, iOS 27, *), let error = error as? LanguageModelError {
                return switch error {
                case .contextSizeExceeded: .tooLong
                case .guardrailViolation, .refusal: .refused
                case .rateLimited: .busy
                default: .other
                }
            }
        #endif
        if #available(macOS 26, iOS 26, *), let error = error as? LanguageModelSession.GenerationError {
            return switch error {
            case .exceededContextWindowSize: .tooLong
            case .guardrailViolation, .refusal: .refused
            case .rateLimited: .busy
            default: .other
            }
        }
        return .other
    }

    /// The form of `MinutesWriter.shape`, which the model cannot leave.
    @available(macOS 26, iOS 26, *)
    private static func schema(_ brief: MinutesWriter.Brief) throws -> GenerationSchema {
        typealias Schema = DynamicGenerationSchema
        let text = Schema(type: String.self)
        func field(_ name: String, _ description: String, _ schema: Schema? = nil, optional: Bool = false) -> Schema.Property {
            .init(name: name, description: description, schema: schema ?? text, isOptional: optional)
        }
        let time = field("t", "mm:ss at the start of the line that says it", optional: true)
        func points(_ name: String, _ description: String) -> Schema { Schema(arrayOf: Schema(name: name, properties: [field("text", description), time]), maximumElements: 8) }
        let topic = Schema(name: "Topic", properties: [field("title", "subject"), field("points", "what was said about it", points("Point", "main point, one full sentence"))])
        let action = Schema(name: "Action", properties: [
            field("task", "what to do, starting with a verb, with what it is about"), field("owner", "name of the speaker who said they will do it, or who was asked to", optional: true),
            field("due", "deadline in the very words of the talk, such as “thứ sáu này” or “by Friday”; left out when nobody named one", optional: true),
            field("dueDate", "only with due: that deadline as YYYY-MM-DD", optional: true), time,
        ])
        let isLecture = brief.kind == .lecture
        var fields = [
            field("title", "name of the meeting, 3-10 words, its main subject"),
            field("summary", "2-4 sentences: what it was about, what was settled, what is still in the way"),
            field("topics", "the 1-4 subjects of this talk, in their order, each with its reasons, numbers and names", Schema(arrayOf: topic, maximumElements: 4)),
            field("decisions", "what everybody settled on", points("Decision", "what was decided")),
            field("actions", "every task: each time a speaker says that they will do, send, check, ask or prepare something, or is asked to", Schema(arrayOf: action, maximumElements: 12)),
            field("questions", isLecture ? "questions to review the lecture" : "what was asked and nobody answered, or was put off", points("Question", isLecture ? "a question to review the lecture" : "what is still open")),
        ]
        if brief.kind == nil { fields.insert(field("kind", "kind of meeting", Schema(name: "Kind", anyOf: MinutesKind.guessed.map(\.rawValue))), at: 0) }
        return try GenerationSchema(root: Schema(name: "Minutes", properties: fields), dependencies: [])
    }
}
