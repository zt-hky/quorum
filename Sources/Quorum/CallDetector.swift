import AppKit
import CoreAudio
import EventKit
import QuorumCore

/// Tells when an app or a browser tab starts and ends a call, by watching which process uses the microphone. It never opens the
/// microphone itself and needs no permission; the calendar and the browser tabs only add the name of the meeting. A web call
/// in a tab with Quorum's extension says it exactly, even when the user joins muted.
@MainActor
final class CallDetector {
    private(set) var call: Call?
    private let onChange: (Call?) -> Void
    private let meet: MeetLink
    private let lookUp: () -> (calendar: Bool, tabs: Bool)
    private var tracker = CallTracker()
    private var app: CallApp?
    private var watched: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var pending: Task<Void, Never>?

    init(meet: MeetLink, lookUp: @escaping () -> (calendar: Bool, tabs: Bool), onChange: @escaping (Call?) -> Void) {
        self.meet = meet
        self.lookUp = lookUp
        self.onChange = onChange
        var address = AudioProcess.address(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(AudioProcess.system, &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.watch() }
        }
        meet.start { [weak self] in self?.meetChanged() }
        watch()
    }

    private func meetChanged() {
        pending?.cancel()
        if var now = meet.call {
            if lookUp().calendar, let title = Agenda.current() { now.title = title }
            app = CallApp.of(now.bundleID)
            set(now)
        } else {
            // The browser may play on after the call; only a new use of the microphone counts now.
            tracker = CallTracker()
            app = nil
            set(nil)
        }
    }

    private func set(_ now: Call?) {
        guard now != call else { return }
        call = now
        onChange(now)
    }

    private func watch() {
        let current = Set(AudioProcess.all())
        for gone in watched.keys where !current.contains(gone) { watched[gone] = nil }
        for object in current where watched[object] == nil {
            // A process that just started may not have its bundle ID yet.
            let id = AudioProcess.bundleID(object)
            guard id.isEmpty || CallApp.of(id) != nil else { continue }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } }
            for selector in [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput] {
                var address = AudioProcess.address(selector)
                AudioObjectAddPropertyListenerBlock(object, &address, .main, block)
            }
            watched[object] = block
        }
        changed()
    }

    private func current() -> CallApp? {
        let all = AudioProcess.all()
        func using(_ selector: AudioObjectPropertySelector) -> [String] {
            all.filter { AudioProcess.flag($0, selector) }.map(AudioProcess.bundleID)
        }
        return tracker.update(inputs: using(kAudioProcessPropertyIsRunningInput), outputs: using(kAudioProcessPropertyIsRunningOutput))
    }

    /// Apps open the microphone briefly to list devices and reopen it when it changes, so a change must last to count.
    private func changed() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(app == nil ? 1.2 : 4))
            guard !Task.isCancelled, meet.call == nil else { return }
            let now = current()
            guard now != app else { return }
            var found: Call?
            if let now {
                found = Call(bundleID: now.prefix, service: now.name)
                let ask = lookUp()
                if ask.tabs, now.browser != nil, let tab = await BrowserTabs.meeting(in: now) {
                    found?.service = tab.service
                    found?.title = tab.title
                }
                if ask.calendar, let title = Agenda.current() { found?.title = title }
                guard !Task.isCancelled, meet.call == nil else { return }
            }
            // Only now: a change during the look-up starts over, and must still find this call new.
            app = now
            set(found)
        }
    }
}

/// Asks a browser for its open tabs. macOS asks the user once per browser.
enum BrowserTabs {
    static func meeting(in app: CallApp) async -> (service: String, title: String?)? {
        let property = app.browser == .safari ? "name" : "title"
        guard app.browser == .chromium || app.browser == .safari else { return nil }
        let script = """
        tell application id "\(app.scriptID)"
          -- "tab" in here is the browser's kind of page, not the character.
          set gap to character id 9
          set out to ""
          repeat with w in windows
            repeat with t in tabs of w
              set out to out & (URL of t) & gap & (\(property) of t) & linefeed
            end repeat
          end repeat
          return out
        end tell
        """
        // A separate process: macOS holds the caller while it asks the user, and AppleScript inside the app must run on the main thread.
        let output = await Task.detached { () -> String? in
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
        }.value
        guard let output else { return nil }
        return MeetingTab.find(output.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(parts[0]), parts.count > 1 ? String(parts[1]) : "")
        })
    }
}

/// The calendar of this Mac.
@MainActor
enum Agenda {
    private static let store = EKEventStore()

    static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static func ask() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    /// The meeting on now, or starting within ten minutes. One with other people wins over a block of focus time.
    static func current(_ now: Date = .now) -> String? { event(now)?.title.flatMap { $0.isEmpty ? nil : $0 } }

    /// Who is invited to it, rooms left out.
    static func guests(_ now: Date = .now) -> [String] {
        (event(now)?.attendees ?? []).filter { $0.participantType == .person || $0.participantType == .unknown }.compactMap(\.name)
    }

    private static func event(_ now: Date) -> EKEvent? {
        guard isAllowed else { return nil }
        let events = store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-60), end: now.addingTimeInterval(600), calendars: nil))
            .filter { !$0.isAllDay && $0.status != .canceled && $0.endDate > now }
        return events.min { a, b in
            let people = (a.hasAttendees, b.hasAttendees)
            if people.0 != people.1 { return people.0 }
            return abs(a.startDate.timeIntervalSince(now)) < abs(b.startDate.timeIntervalSince(now))
        }
    }
}
