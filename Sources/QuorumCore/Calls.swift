import Foundation

/// A call in some app or browser on this Mac.
public struct Call: Equatable, Sendable {
    public var bundleID: String
    /// "Microsoft Teams", or "Google Meet" once the browser tab is known.
    public var service: String
    /// What the meeting is called, from the calendar or the browser tab.
    public var title: String?

    public init(bundleID: String, service: String, title: String? = nil) {
        self.bundleID = bundleID
        self.service = service
        self.title = title
    }
}

public struct CallApp: Equatable, Sendable {
    public enum Browser: Sendable { case chromium, safari, other }
    /// Start of the bundle ID; the microphone is often held by a helper such as `com.google.Chrome.helper`.
    public var prefix: String
    public var name: String
    /// Nil for apps that make calls themselves.
    public var browser: Browser?

    /// The app to ask for its tabs. Safari takes the microphone through WebKit, which answers to nobody.
    public var scriptID: String { browser == .safari ? "com.apple.Safari" : prefix }

    /// The services a call can be on, besides Google Meet, by the names rules are kept under.
    public static let services: [String] = all.filter { $0.browser == nil }.map(\.name).reduce(into: ["Microsoft Teams", "Zoom", "Slack"]) {
        if !$0.contains($1) { $0.append($1) }
    } + ["Jitsi Meet"]

    init(_ prefix: String, _ name: String, _ browser: Browser? = nil) {
        self.prefix = prefix
        self.name = name
        self.browser = browser
    }

    /// Dictation and assistants use the microphone too; only these mean a call. Longer prefixes come first.
    public static let all: [CallApp] = [
        .init("com.microsoft.teams", "Microsoft Teams"), .init("us.zoom.", "Zoom"), .init("com.tinyspeck.slackmacgap", "Slack"),
        .init("com.cisco.webex", "Webex"), .init("Cisco-Systems.Spark", "Webex"), .init("com.apple.FaceTime", "FaceTime"),
        .init("com.apple.avconferenced", "FaceTime"), .init("com.hnc.Discord", "Discord"), .init("com.vng.zalo", "Zalo"),
        .init("ru.keepcoder.Telegram", "Telegram"), .init("org.telegram.desktop", "Telegram"), .init("net.whatsapp.WhatsApp", "WhatsApp"),
        .init("com.skype.skype", "Skype"), .init("com.electron.lark", "Lark"), .init("com.larksuite", "Lark"), .init("com.bytedance.ee", "Lark"),
        .init("com.google.Chrome", "Google Chrome", .chromium), .init("com.microsoft.edgemac", "Microsoft Edge", .chromium),
        .init("com.brave.Browser", "Brave", .chromium), .init("company.thebrowser.Browser", "Arc", .chromium),
        .init("company.thebrowser.dia", "Dia", .chromium), .init("com.coccoc.Coccoc", "Cốc Cốc", .chromium),
        .init("com.vivaldi.Vivaldi", "Vivaldi", .chromium), .init("com.operasoftware.Opera", "Opera", .chromium),
        .init("ai.perplexity.comet", "Comet", .chromium), .init("com.openai.atlas", "ChatGPT Atlas", .chromium),
        .init("org.chromium.Chromium", "Chromium", .chromium),
        .init("com.apple.Safari", "Safari", .safari), .init("com.apple.WebKit", "Safari", .safari),
        .init("org.mozilla.", "Firefox", .other), .init("app.zen-browser", "Zen", .other),
    ]

    public static func of(_ bundleID: String) -> CallApp? {
        let id = bundleID.lowercased()
        return all.first { id.hasPrefix($0.prefix.lowercased()) }
    }
}

/// Decides from the audio activity of every process whether a call is on.
public struct CallTracker: Sendable {
    public private(set) var app: CallApp?
    public init() {}

    /// `inputs` and `outputs` are the bundle IDs of the processes that now record and play. A call starts with the microphone.
    /// It lasts while the same app still plays: Meet lets go of the microphone when the user mutes.
    public mutating func update(inputs: [String], outputs: [String]) -> CallApp? {
        let recording = inputs.compactMap(CallApp.of)
        if let app, recording.contains(app) || outputs.contains(where: { CallApp.of($0) == app }) {
            // A real call app wins over a browser that only kept playing.
            if !recording.contains(app), let other = recording.first { self.app = other }
        } else {
            // An app made for calls says more than a browser that happens to record as well.
            app = recording.first { $0.browser == nil } ?? recording.first
        }
        return app
    }
}

/// Finds the meeting among the open tabs of a browser.
public enum MeetingTab {
    public static let googleMeet = "Google Meet"

    /// A tab whose address is that of one meeting says more than a chat app left open all day, wherever the two are in the list.
    public static func find(_ tabs: [(url: String, title: String)]) -> (service: String, title: String?)? {
        var open: (service: String, title: String?)?
        for tab in tabs {
            guard let url = URL(string: tab.url), let host = url.host()?.lowercased() else { continue }
            let path = url.path().lowercased()
            if host == "meet.google.com", path.wholeMatch(of: #/\/[a-z]{3}-[a-z]{4}-[a-z]{3}.*/#) != nil {
                return (googleMeet, title(tab.title, service: googleMeet))
            }
            if host.hasSuffix("zoom.us") || host.hasSuffix("zoom.com"), path.hasPrefix("/wc") || path.hasPrefix("/j/") {
                return ("Zoom", title(tab.title, service: "Zoom"))
            }
            if host == "app.slack.com", tab.title.localizedCaseInsensitiveContains("huddle") { return ("Slack", nil) }
            if host == "meet.jit.si", path.count > 1 { return ("Jitsi Meet", nil) }
            if open != nil { continue }
            if host.hasPrefix("teams."), host.hasSuffix("microsoft.com") || host.hasSuffix("live.com") || host.hasSuffix("cloud.microsoft") {
                open = ("Microsoft Teams", title(tab.title, service: "Microsoft Teams"))
            }
            if host.hasSuffix("webex.com"), path.contains("meet") { open = ("Webex", nil) }
        }
        return open
    }

    /// What each service puts in a tab title that says nothing about the meeting.
    private static let ownWords = [
        "Google Meet": ["Meet", "Google Meet"],
        "Microsoft Teams": ["Microsoft Teams", "Teams", "Meeting", "Calendar", "Chat", "Cuộc họp", "Lịch", "Trò chuyện"],
        "Zoom": ["Zoom", "Zoom Meeting", "Zoom Web Client", "Launch Meeting"],
    ]

    /// "Meet – Weekly sync" → "Weekly sync"; nil when only the service or a room code is left.
    public static func title(_ title: String, service: String) -> String? {
        let drop = ownWords[service] ?? []
        let parts = title.replacing(#/^\(\d+\)\s*/#, with: "").split(separator: #/\s+[-–—]\s+|\s*\|\s*/#)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.first { part in
            let known = drop.contains { $0.caseInsensitiveCompare(part) == .orderedSame }
            return !part.isEmpty && !known && part.wholeMatch(of: #/[a-z]{3}-[a-z]{4}-[a-z]{3}/#) == nil
        }
    }
}
