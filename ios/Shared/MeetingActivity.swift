import ActivityKit
import Foundation

/// What the Dynamic Island and the Lock Screen know of a meeting, from the start of its recording until its words are written down.
struct MeetingActivity: ActivityAttributes {
    enum Phase: String, Codable {
        case recording
        /// The sound is saved and the words are being written down.
        case working
        /// iOS gave no more time: the rest is done once the app is opened.
        case waiting
    }

    struct ContentState: Codable, Hashable {
        var phase = Phase.recording
        /// The clock counts from here by itself.
        var start: Date
        /// Loudness of the last seconds from 0 to 100, newest last.
        var levels: [UInt8] = []
        /// What was said last.
        var words = ""
        var warning: String?
        var stars = 0
        /// The stop button was pressed once.
        var asks = false
        var stage = ""
        var fraction: Double?
    }

    let meeting: String
    /// The language of the app, which may not be that of the phone.
    let language: String
    var url: URL { Self.link(meeting) }

    static func link(_ meeting: String) -> URL { URL(string: "quorum://meeting/\(meeting)")! }
    /// The meeting a link leads to. A link never starts a recording: any page on the internet could hold one.
    static func meeting(in url: URL) -> String? { url.scheme == "quorum" && url.host() == "meeting" ? url.lastPathComponent : nil }
}
