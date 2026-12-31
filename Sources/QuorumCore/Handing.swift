import Foundation

extension Output {
    /// Whether it gets this meeting by itself now. Each output gets a meeting once, and not before the minutes that were asked for
    /// exist. One that got only a transcript gets the minutes when they are there.
    public func isDue(_ meeting: Meeting, hasMinutes: Bool, askedForMinutes: Bool) -> Bool {
        // One that is told of transcripts has this one already.
        guard isOn, events.contains(.written), hasMinutes || !askedForMinutes && !events.contains(.transcribed) else { return false }
        guard let sent = meeting.sent.first(where: { $0.destination == id }) else { return true }
        return hasMinutes && sent.withoutMinutes == true
    }

    /// Whether it is told of a step before the minutes. Once for each meeting, too.
    public func isDue(_ meeting: Meeting, at step: Event) -> Bool { isOn && events.contains(step) && !meeting.told.contains(mark(step)) }

    /// How `Meeting.told` remembers a step.
    public func mark(_ step: Event) -> String { "\(id) \(step.rawValue)" }

    /// Whether what it gets may go on to another machine: Notes and Reminders sync with iCloud, a command can do anything, and
    /// some folders belong to a cloud drive.
    public var mayLeaveThisMac: Bool {
        switch kind {
        case "http": !Gate.isThisMac(URL(string: request?.url ?? "")?.host())
        case "folder": config["folder"].map(Self.isSynced) ?? false
        default: true
        }
    }

    /// A folder of a cloud drive, or on a volume of another machine.
    public static func isSynced(_ folder: String) -> Bool {
        let url = URL(filePath: folder).resolvingSymlinksInPath()
        let library = URL.homeDirectory.appending(path: "Library")
        return ["CloudStorage", "Mobile Documents"].contains { url.path.hasPrefix(library.appending(path: $0).path + "/") }
            // By their beginning: "Dropbox (Acme)", "OneDrive - Acme".
            || url.pathComponents.contains { name in ["Dropbox", "OneDrive", "Google Drive", "My Drive", "iCloud Drive"].contains { name.hasPrefix($0) } }
            || FileManager.default.isUbiquitousItem(at: url)
            || isOnNetworkVolume(url)
    }

    /// Asked of the nearest folder that exists.
    private static func isOnNetworkVolume(_ url: URL) -> Bool {
        var folder = url
        while folder.path != "/", !FileManager.default.fileExists(atPath: folder.path) { folder.deleteLastPathComponent() }
        return (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == false
    }
}

extension Handover {
    /// What it is called in the ledger.
    public var content: Ledger.Content {
        switch (minutes, transcript) {
        case (nil, nil): .details
        case (_, nil): .minutes
        case (nil, _): .transcript
        default: .meeting
        }
    }
}

public enum MarkdownFolder {
    /// Where the file of a meeting goes. One made before keeps its place, so that links to it go on working; the file of another
    /// meeting with the same day and title is never replaced.
    public static func file(for meeting: Meeting, in folder: URL, previous: Meeting.Sent?) -> URL {
        let files = FileManager.default
        // Version 0.2 kept the link only.
        let old = previous.flatMap { sent in sent.externalID.map { URL(filePath: $0) } ?? sent.link.flatMap(URL.init) }
        if let old, old.isFileURL, old.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path, files.fileExists(atPath: old.path) { return old }
        func stamp(_ format: Date.FormatString) -> String {
            meeting.startedAt.formatted(.verbatim(format, timeZone: .current, calendar: .init(identifier: .gregorian)))
        }
        let day = stamp("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)")
        let time = stamp("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)")
        let title = String(String(meeting.title.map { "/:\\\n".contains($0) ? "-" : $0 }).prefix(100))
        let names = ["\(day) \(title)", "\(day) \(time) \(title)", "\(day) \(time) \(title) \(meeting.id.suffix(4))"]
        let free = names.lazy.map { folder.appending(path: "\($0).md") }.first { !files.fileExists(atPath: $0.path) }
        return free ?? folder.appending(path: "\(day) \(meeting.id).md")
    }
}
