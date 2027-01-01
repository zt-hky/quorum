/// The stronger speech models on an iPhone. The chosen one hears what was said after a recording, on the graphics chip, which iOS gives only to an app
/// in front; the small model of the live transcript does the rest on the Neural Engine.
public enum StrongSpeech {
    /// By the ID in `LocalModel`, with the memory an iPhone must have. Compact's weights of 1.4 GB and its buffers fit below what iOS lets
    /// one app use on iPhones with 8 GB, which report somewhat less than that, and not on those with 6 GB.
    public static let models: [String: UInt64] = ["cohere-2-compact": 7_000_000_000]

    public static func fits(_ model: String, _ memory: UInt64) -> Bool { models[model].map { memory >= $0 } ?? false }
}

/// Which of the two hears each phrase of one recording.
public struct PhraseTurns: Sendable {
    public enum Ear: Sendable { case strong, small }

    /// How the app stands at one moment.
    public struct Front: Sendable {
        /// The graphics chip may be given work: the app is in front, and memory is not short.
        public var allows: Bool
        /// How often the app has left the front so far.
        public var departures: Int

        public init(allows: Bool, departures: Int) {
            self.allows = allows
            self.departures = departures
        }
    }

    /// Who has heard something.
    public private(set) var used: Set<Ear> = []
    /// The strong model failed with the app in front all along, so it is not asked again.
    private var isGivenUp = false

    public init() {}

    /// `strong` returns nil when it did not get to the end of the phrase, which `small` then hears.
    public mutating func hear<T>(_ front: () -> Front, strong: () -> T?, small: () throws -> T) rethrows -> T {
        if !isGivenUp {
            let before = front()
            if before.allows {
                if let heard = strong() {
                    used.insert(.strong)
                    return heard
                }
                // Cut off because the app left is to be expected, also when it is back by now.
                isGivenUp = front().departures == before.departures
            }
        }
        let heard = try small()
        used.insert(.small)
        return heard
    }

    /// What the transcript says made it.
    public func name(strong: String, small: String) -> String {
        guard used.contains(.strong) else { return small }
        return used.contains(.small) ? "\(strong) + \(small)" : strong
    }
}
