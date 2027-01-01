import QuorumCore
import SwiftUI
import TipKit

// What the app says at the moment a thing is first useful. Each has the moment it waits for, which the page that sees it happen
// reports. The page invalidates it when the user does what it says.

extension Tips {
    /// At the start of the app. At most one tip a day, or they would be in the way.
    static func begin() {
        // It fails only when called a second time.
        try? Tips.configure([.displayFrequency(.daily)])
    }
}

/// Under the times of the minutes.
struct TimeTip: Tip {
    static let moment = Tips.Event(id: "minutesShown")
    static func minutesShown() { Task { await moment.donate() } }

    var title: Text { Text(tr("Tap a time to hear it")) }
    var message: Text? { Text(tr("It plays the moment a line comes from.")) }
    var image: Image? { Image(systemName: "play.circle") }
    var rules: [Rule] { #Rule(Self.moment) { $0.donations.count >= 1 } }
    var options: [any TipOption] { Tips.MaxDisplayCount(3) }
}

/// At the names of a transcript that has more than one speaker.
struct NameTip: Tip {
    static let moment = Tips.Event(id: "speakersShown")
    static func speakersShown() { Task { await moment.donate() } }

    var title: Text { Text(tr("Tap a name to say who it is")) }
    var message: Text? { Text(tr("The name then stands everywhere in this meeting.")) }
    var image: Image? { Image(systemName: "person.crop.circle") }
    var rules: [Rule] { #Rule(Self.moment) { $0.donations.count >= 1 } }
    var options: [any TipOption] { Tips.MaxDisplayCount(3) }
}

/// On the list of meetings, once the user has been in a few.
struct SwipeTip: Tip {
    static let moment = Tips.Event(id: "meetingOpened")
    static func meetingOpened() { Task { await moment.donate() } }

    var title: Text { Text(tr("Swipe a meeting")) }
    var message: Text? { Text(tr("Delete it or send it from the list.")) }
    var image: Image? { Image(systemName: "hand.draw") }
    var rules: [Rule] { #Rule(Self.moment) { $0.donations.count >= 3 } }
    var options: [any TipOption] { Tips.MaxDisplayCount(3) }
}

/// At the star of a running recording.
struct StarTip: Tip {
    static let moment = Tips.Event(id: "recordingShown")
    static func recordingShown() { Task { await moment.donate() } }

    var title: Text { Text(tr("Mark what matters")) }
    var message: Text? { Text(tr("The star notes the moment, so you find it again.")) }
    var image: Image? { Image(systemName: "star") }
    var rules: [Rule] { #Rule(Self.moment) { $0.donations.count >= 1 } }
    var options: [any TipOption] { Tips.MaxDisplayCount(3) }
}

/// On the page of a recording, from the second one on.
struct IslandTip: Tip {
    static let moment = Tips.Event(id: "recordingEnded")
    static func recordingEnded() { Task { await moment.donate() } }

    var title: Text { Text(tr("Stop from anywhere")) }
    var message: Text? { Text(tr("The Dynamic Island and the Lock Screen have the stop button.")) }
    var image: Image? { Image(systemName: "stop.circle") }
    var rules: [Rule] { #Rule(Self.moment) { $0.donations.count >= 1 } }
    var options: [any TipOption] { Tips.MaxDisplayCount(2) }
}

/// On the list of meetings, once sync is on.
struct PullTip: Tip {
    static let moment = Tips.Event(id: "synced")
    static func synced() { Task { await moment.donate() } }

    var title: Text { Text(tr("Pull down to sync")) }
    var message: Text? { Text(tr("It asks iCloud Drive for what is new.")) }
    var image: Image? { Image(systemName: "arrow.clockwise") }
    var rules: [Rule] { #Rule(Self.moment) { $0.donations.count >= 1 } }
    var options: [any TipOption] { Tips.MaxDisplayCount(2) }
}
