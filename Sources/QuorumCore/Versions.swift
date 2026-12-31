import Foundation

/// What an AI made and the user may have edited. The newest result of an AI has the AI's own ID; an edited one it replaced goes on
/// as "cohere-2@1".
protocol Versioned: Codable {
    var maker: String { get }
    var version: Int? { get set }
    /// Work of the user that must not be lost.
    var isEdited: Bool { get }
}

public enum VersionID {
    static func make(_ maker: String, _ version: Int?) -> String { version.map { "\(maker)@\($0)" } ?? maker }

    /// "cohere-2@1" was made by "cohere-2".
    public static func maker(of id: String) -> String {
        guard let at = id.lastIndex(of: "@"), Int(id[id.index(after: at)...]) != nil else { return id }
        return String(id[..<at])
    }
}

extension Transcript: Versioned {
    var maker: String { engineID }
    public var isEdited: Bool { edited }
    public var id: String { VersionID.make(engineID, version) }
    /// The name of the AI, and whether this is an earlier version the user edited.
    public var title: String { version == nil ? engineName : tr("\(engineName), your earlier version") }
}

extension MinutesRun: Versioned {
    var maker: String { providerID }
    public var isEdited: Bool { edited != false }
    public var id: String { VersionID.make(providerID, version) }
    public var title: String { version == nil ? name : tr("\(name), your earlier version") }

    /// Tasks ticked before stay ticked when the new minutes have them too.
    func keepingTicks(of old: MinutesRun) -> MinutesRun {
        func key(_ task: String) -> [String] { task.split(whereSeparator: \.isWhitespace).map(Align.key).filter { !$0.isEmpty } }
        let done = Set(old.minutes.actions.filter(\.done).map { key($0.task) })
        var new = self
        for i in new.minutes.actions.indices where done.contains(key(new.minutes.actions[i].task)) { new.minutes.actions[i].done = true }
        return new
    }
}

extension Meeting {
    /// Whether what is in use was made by this AI, now or in an earlier version.
    public func uses(transcriptBy maker: String) -> Bool { transcriptID.map(VersionID.maker) == maker }
    public func uses(minutesBy maker: String) -> Bool { minutesID.map(VersionID.maker) == maker }

    /// Settles on a new result, unless the user picked another one. `kept` is the version their edits went on as. With `keepingEdits`
    /// what is in use was edited and nobody asked to replace it, so it stays in use.
    public mutating func use(transcript id: String, kept: String?, keepingEdits: Bool) {
        transcriptID = Self.settle(transcriptID, id, kept, transcriptPicked, keepingEdits)
    }

    public mutating func use(minutes id: String, kept: String?, keepingEdits: Bool) {
        minutesID = Self.settle(minutesID, id, kept, minutesPicked, keepingEdits)
    }

    private static func settle(_ current: String?, _ new: String, _ kept: String?, _ isPicked: Bool, _ keepingEdits: Bool) -> String {
        guard let current else { return new }
        // The same AI again, whichever of its versions is in use.
        if VersionID.maker(of: current) == new { return keepingEdits ? (current == new ? kept ?? new : current) : new }
        return isPicked || keepingEdits ? current : new
    }

    /// Waits for the power supply, with "When plugged in". A run the user stopped does not start again by itself.
    public var waitsForPower: Bool { state == .recorded && problems.isEmpty && !stopped }
}
