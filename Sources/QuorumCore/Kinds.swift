import Foundation

/// What sort of meeting it was, which decides what its minutes dwell on. All kinds share one structure, so every output can carry them.
public enum MinutesKind: String, Codable, CaseIterable, Sendable {
    case general, oneOnOne, standup, interview, lecture
    /// Written after the user's own prompt.
    case own

    /// A kind of a later version reads as general minutes; the text itself is worth more than its label.
    public init(from decoder: Decoder) throws {
        self = (try? decoder.singleValueContainer().decode(String.self)).flatMap(MinutesKind.init) ?? .general
    }

    /// The ones a writer may choose from the transcript.
    public static let guessed: [MinutesKind] = [.general, .oneOnOne, .standup, .interview, .lecture]

    public var name: String {
        switch self {
        case .general: tr("General")
        case .oneOnOne: tr("1:1")
        case .standup: tr("Stand-up")
        case .interview: tr("Interview")
        case .lecture: tr("Lecture")
        case .own: tr("My own prompt")
        }
    }

    /// Heading of the list of open questions; a class has questions to learn from instead.
    public var questions: String { self == .lecture ? tr("Questions to review") : tr("Open questions") }

    /// How the writer recognises it.
    var sign: String {
        switch self {
        case .general: "any other meeting: planning, a decision, a customer, a review"
        case .oneOnOne: "two people who know each other, one often the other's manager: how they are, feedback, growth, agreements between the two"
        case .standup: "a short round in which each person says what they did, what they do next and what is in the way"
        case .interview: "one side asks and the other answers about themselves: a job interview, a user interview, a journalist"
        case .lecture: "one person teaches or presents, the others listen and ask: a class, a talk, a training"
        case .own: ""
        }
    }

    /// What to put where.
    var guide: String {
        switch self {
        case .general: """
            - topics: one per subject, in the order of the meeting, with the reasons and numbers that were given.
            """
        case .oneOnOne: """
            - topics: one per theme (how they are, feedback given in both directions, growth, workload, requests). Say who said what about whom, kindly and without judging.
            - decisions: what the two agreed. A promise with a condition is written with its condition.
            """
        case .standup: """
            - topics: one per person, with the person's name as "title"; points say what was done, what is next, and what is in the way, in this order.
            - summary: what is in the way of the team now, in 1-2 sentences.
            """
        case .interview: """
            - topics: one per theme the questions were about, with what the person answered: facts, examples, numbers, and a short quote in "…" where the words matter.
            - summary: who was interviewed, for what, and the main impression that was said aloud. Do not add a judgement of your own.
            - decisions: only what was settled about the next steps.
            """
        case .lecture: """
            - topics: the outline of the lecture, one per section; points explain each idea so that somebody who was absent can learn it: definitions, steps in order, formulas, worked examples with their numbers.
            - decisions: [].
            - actions: homework and deadlines. "owner" is null when it is for the whole class.
            - questions: 3-6 questions to check that the lecture was understood, answered by the lecture. This is the one place where you write something that was not said.
            """
        case .own: ""
        }
    }
}
