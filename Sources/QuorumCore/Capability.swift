import Foundation

/// What this Mac can carry, as far as the choice of models goes.
public struct Capability: Hashable, Sendable {
    /// In GB.
    public var memory: Int
    /// "Apple M4 Pro"
    public var chip: String
    public var onPower: Bool
    /// The user asked macOS to save energy.
    public var savesEnergy: Bool

    public init(memory: Int, chip: String, onPower: Bool = true, savesEnergy: Bool = false) {
        self.memory = memory
        self.chip = chip
        self.onPower = onPower
        self.savesEnergy = savesEnergy
    }

    /// `onPower` comes from the app, which watches the charger.
    public static func here(onPower: Bool) -> Capability {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0)
        return Capability(memory: Int((ProcessInfo.processInfo.physicalMemory + (1 << 29)) >> 30), chip: String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self),
                          onPower: onPower, savesEnergy: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// How fast models run here against the M4 they were measured on. Writing is held up by memory, so this follows the published
    /// bandwidth of the chips; good enough for "about 5 minutes", and never shown as anything else.
    public var speed: Double {
        let words = chip.split(separator: " ")
        let generation = words.lazy.compactMap { $0.first == "M" ? Int($0.dropFirst()) : nil }.first ?? 4
        let bases: [Int: Double] = [1: 0.57, 2: 0.83, 3: 0.83, 4: 1]
        let size: Double = words.contains("Ultra") ? 5 : words.contains("Max") ? 3.3 : words.contains("Pro") ? 1.8 : 1
        return bases[generation, default: 1.2] * size
    }
}

/// A model that writes minutes on this Mac, by its name in Ollama.
public struct LocalWriter: Hashable, Identifiable, Sendable {
    public var id: String
    /// Of the download, as Ollama fetches it on Apple Silicon.
    public var bytes: Int64
    /// Memory the Mac needs to run it beside everything else, in GB.
    public var memory: Int
    /// Minutes of work for an hour's meeting on an M4: from the measured speed of the 9b, the others by their size.
    var effort: Double

    public static let all = [
        LocalWriter(id: "qwen3.5:4b", bytes: 3_973_305_013, memory: 8, effort: 4),
        LocalWriter(id: "qwen3.5:9b", bytes: 7_639_445_063, memory: 16, effort: 8),
        LocalWriter(id: "qwen3.5:27b", bytes: 19_763_237_532, memory: 32, effort: 22),
    ]
}

/// The one choice most people make about models.
public enum Quality: String, Codable, CaseIterable, Sendable {
    case automatic, fast, balanced, best
    /// Models picked one by one under Advanced.
    case own

    /// What a later version may add reads as the default instead of losing all settings.
    public init(from decoder: Decoder) throws {
        self = (try? decoder.singleValueContainer().decode(String.self)).flatMap(Quality.init) ?? .automatic
    }

    public var name: String {
        switch self {
        case .automatic: tr("Automatic")
        case .fast: tr("Fast")
        case .balanced: tr("Balanced")
        case .best: tr("Best")
        case .own: tr("My own choice")
        }
    }
}

/// The models one level of quality means on one Mac.
public struct ModelChoice: Hashable, Sendable {
    /// ID of the speech model.
    public var engine: String
    public var writer: LocalWriter
    /// How long an hour's meeting takes, in minutes: the speech alone, and with the minutes written.
    public var hearing: Int
    public var wait: Int

    /// How many times faster than people talk each speech model is, measured on an M4 with 16 GB.
    public static let pace: [String: Double] = ["cohere-2": 26, "cohere-2-compact": 26, "cohere-2-nano": 65, "whisper-turbo": 7]

    /// `having` are the speech models that are downloaded already.
    public init(_ quality: Quality, on mac: Capability, having downloaded: Set<String> = []) {
        // On 480 clips the full model was no better than the compact one, and a gigabyte less matters next to a browser and the next call.
        // Whoever has the full one has nothing to gain from another download.
        let isFull = downloaded.contains("cohere-2") || quality != .balanced && mac.memory >= 24
        engine = quality == .fast ? "cohere-2-nano" : isFull ? "cohere-2" : "cohere-2-compact"
        let fitting = LocalWriter.all.filter { $0.memory <= mac.memory }
        writer = switch quality {
        case .fast: LocalWriter.all[0]
        case .balanced: fitting.last { $0.memory <= 16 } ?? LocalWriter.all[0]
        case .automatic, .best, .own: fitting.last ?? LocalWriter.all[0]
        }
        let heard = 60 / Self.pace[engine]!
        hearing = max(1, Int((heard / mac.speed).rounded()))
        wait = max(1, Int(((heard + writer.effort) / mac.speed).rounded()))
    }
}

extension ModelChoice {
    /// The levels to choose from. "Best" is left out where it would bring the same models as "Balanced".
    public static func levels(on mac: Capability, having downloaded: Set<String> = []) -> [Quality] {
        let isBetter = ModelChoice(.best, on: mac, having: downloaded) != ModelChoice(.balanced, on: mac, having: downloaded)
        return [.automatic, .fast, .balanced] + (isBetter ? [.best] : [])
    }

    /// What this choice means on this Mac, in a sentence or two. `writesHere` is false when somebody online writes the minutes.
    public func promise(for quality: Quality, on mac: Capability, having downloaded: Set<String> = [], writesHere: Bool = true) -> String {
        let same = [Quality.fast, .balanced, .best].first { ModelChoice($0, on: mac, having: downloaded) == self } ?? .best
        let what = switch quality {
        case .automatic: tr("Chosen for this Mac (\(mac.chip), \(mac.memory) GB): the same as \(same.name).")
        case .fast: tr("Light models that are quick and easy on the battery, with more mistakes where languages are mixed.")
        case .balanced: tr("The most accurate speech model, and a writer that leaves room for your other apps.")
        case .best, .own: tr("The most accurate speech model, and the best writer this Mac can carry.")
        }
        return "\(what) \(tr("An hour's meeting takes about \(writesHere ? wait : hearing) min."))"
    }
}

extension AppSettings {
    /// The model that writes on this Mac; empty when none was set up.
    public var localWriter: String {
        get { providers.first { $0.id == LLMProvider.local.id }?.model ?? "" }
        set {
            if let i = providers.firstIndex(where: { $0.id == LLMProvider.local.id }) { providers[i].model = newValue } else {
                var local = LLMProvider.local
                local.model = newValue
                providers.insert(local, at: 0)
            }
        }
    }

    /// Whether exactly the models of `choice` are in use.
    public func uses(_ choice: ModelChoice) -> Bool { engines == [choice.engine] && localWriter == choice.writer.id }

    /// The AI that writes by itself, or that was chosen to.
    public var writer: LLMProvider? { providers.first { writers.contains($0.id) } }

    /// Has one AI write from now on. Text that would leave the Mac by itself needs its own yes, so going online ends automatic minutes.
    public mutating func write(with id: String) {
        guard writers != [id], let provider = providers.first(where: { $0.id == id }) else { return }
        if !provider.isLocal, writer?.isLocal != false { autoProcess = .never }
        writers = [id]
    }
}
