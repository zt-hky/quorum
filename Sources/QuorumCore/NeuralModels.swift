import Foundation

/// Work for which there is a model on the Neural Engine, and models on Metal for chips that get the first one wrong.
public struct ModelJob: Hashable, Sendable {
    public let neural: String
    /// The best first, which is the only one still fetched.
    public let metal: [String]

    /// The words while they are said.
    public static let live = ModelJob(neural: "cohere-2-nano-ane", metal: ["cohere-2-nano"])
    /// Who speaks when.
    public static let speakers = ModelJob(neural: "nemotron-3-ane", metal: ["nemotron-3", "sortformer"])
    public static let all = [live, speakers]
}

/// Which model does a job on this Mac. Some chips have given nonsense for models that are right on others, so a model for the Neural Engine
/// has to pass `SelfCheck` once before it is used.
public struct NeuralModels: Equatable, Sendable {
    public var downloaded: Set<String> = []
    /// What this chip made of the self-check: right or wrong. Kept for good.
    public var verdicts: [String: Bool] = [:]
    /// Loaded since the app started. macOS translates a model for the chip at its first load, which takes half a minute, and again after an
    /// update or when it cleaned up its caches; from then on a load takes a second.
    public var warm: Set<String> = []
    /// Could not be loaded since the app started, which says nothing about the next start.
    public var broken: Set<String> = []

    public init() {}

    /// The model to use. With `now` nobody can wait for a first load, so Metal goes on until the other one is warm.
    public func serving(_ job: ModelJob, now: Bool = false) -> String? {
        let metal = job.metal.first(where: downloaded.contains)
        let works = downloaded.contains(job.neural) && verdicts[job.neural] == true && !broken.contains(job.neural)
        return works && (!now || warm.contains(job.neural) || metal == nil) ? job.neural : metal
    }

    /// The model to have.
    public func wanted(_ job: ModelJob) -> String { verdicts[job.neural] == false || broken.contains(job.neural) ? job.metal[0] : job.neural }

    /// The model to fetch, nil when there is nothing to gain: a model that only did not load this time is not worth a download while
    /// another one works.
    public func missing(_ job: ModelJob) -> String? {
        let wanted = wanted(job)
        return downloaded.contains(wanted) || broken.contains(job.neural) && serving(job) != nil ? nil : wanted
    }

    /// Whether loading the model for the Neural Engine now would tell something or save time later.
    public func needsCheck(_ job: ModelJob) -> Bool {
        downloaded.contains(job.neural) && verdicts[job.neural] != false && !warm.contains(job.neural) && !broken.contains(job.neural)
    }
}

/// Six seconds of one voice, then eight of another (two clips of the FLEURS data set, CC BY 4.0). A model that hears them right works on
/// this chip; a chip that gets it wrong gives nonsense, so there is no need to be strict.
public enum SelfCheck {
    static let words = "ông gọi những tin đồn này là cuộc tán gẫu về chính trị và sự điên rồ"
        + " mạng internet kết hợp những yếu tố của cả giao tiếp cộng đồng và giao tiếp cá nhân"
    /// Seconds at which the second voice begins.
    static let change = 6.5

    public static func hears(_ text: String) -> Bool {
        func keys(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(Align.key).filter { !$0.isEmpty } }
        let said = keys(words), heard = keys(text)
        let right = Align.pairs(said, heard).count { a, b in a.flatMap { a in b.map { said[a] == heard[$0] } } ?? false }
        return right * 4 >= said.count * 3 && heard.count < said.count * 2
    }

    public static func tellsApart(_ spans: [SpeakerSpan]) -> Bool {
        func seconds(_ speaker: Int, _ from: Double, _ to: Double) -> Double {
            spans.filter { $0.speaker == speaker }.reduce(0) { $0 + max(0, min($1.t1, to) - max($1.t0, from)) }
        }
        let speakers = Set(spans.map(\.speaker))
        guard speakers.count == 2, let first = speakers.max(by: { seconds($0, 0, change) < seconds($1, 0, change) }),
              let second = speakers.first(where: { $0 != first }) else { return false }
        return seconds(first, 0, change) > 2 && seconds(second, change, .infinity) > 2
            && seconds(first, change, .infinity) < 1 && seconds(second, 0, change) < 1
    }
}
