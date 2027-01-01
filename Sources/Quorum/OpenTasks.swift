import QuorumCore
import SwiftUI

/// What is still to be done from the meetings of the last weeks, read away from the main thread.
@MainActor @Observable
final class OpenTasks {
    struct Item: Identifiable, Equatable, Sendable {
        var meeting: String, title: String, run: String, index: Int, action: Minutes.Action
        var id: String { "\(meeting) \(run) \(index)" }
    }

    private(set) var items: [Item] = []
    /// The first sentence of the minutes, by meeting.
    private(set) var summaries: [String: String] = [:]
    private(set) var loaded = false

    /// Meetings looked at; what is older than that is hardly still open.
    private static let most = 40

    func load(_ meetings: [Meeting], from library: Library) async {
        let recent = Array(meetings.prefix(Self.most))
        let read = await Task.detached { () -> ([Item], [String: String]) in
            var items: [Item] = [], summaries: [String: String] = [:]
            for meeting in recent {
                guard let run = library.chosenMinutes(meeting) else { continue }
                summaries[meeting.id] = run.minutes.summary
                for (i, action) in run.minutes.actions.enumerated() where !action.done && !action.task.isEmpty {
                    items.append(Item(meeting: meeting.id, title: meeting.title, run: run.id, index: i, action: action))
                }
            }
            // Those with a day come first, the earliest on top.
            return (items.enumerated().sorted { ($0.element.action.dueDate ?? "9999", $0.offset) < ($1.element.action.dueDate ?? "9999", $1.offset) }.map(\.element), summaries)
        }.value
        guard !Task.isCancelled else { return }
        (items, summaries, loaded) = (read.0, read.1, true)
    }

    /// Ticks it in the minutes it stands in.
    func finish(_ item: Item, in library: Library) throws {
        guard var run = library.minutes(item.meeting).first(where: { $0.id == item.run }), run.minutes.actions.indices.contains(item.index),
              run.minutes.actions[item.index].task == item.action.task else { return items.removeAll { $0.id == item.id } }
        run.minutes.finish(item.index)
        try library.save(run, in: item.meeting)
        items.removeAll { $0.id == item.id }
    }
}
