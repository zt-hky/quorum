import AppKit
import QuorumCore

/// The way from the browser extension to the app. The browser starts Quorum's own binary as a "native messaging host" and writes
/// to its standard input; that copy only repeats every message to the running app and ends with the tab.
enum MeetHost {
    static let name = "vn.io.kyng.quorum"
    static let extensionID = "penanhdcjhmljfhinjkjflpoidpoekof"

    /// One message on its way from the copy the browser started to the running app.
    struct Passed: Codable { var event: MeetEvent, browser: String }

    static func socket(in library: URL) -> String { library.appending(path: "browser.sock").path }

    static var isWanted: Bool { CommandLine.arguments.contains("chrome-extension://\(extensionID)/") }

    /// The version of the extension that came with this copy of the app.
    static var bundledVersion: String? {
        guard let url = Bundle.main.resourceURL?.appending(path: "MeetExtension/manifest.json"), let data = try? Data(contentsOf: url),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return manifest["version"] as? String
    }

    static func run() {
        // The extension reloads itself when the app brought a newer one.
        if let version = bundledVersion, let hello = try? JSONSerialization.data(withJSONObject: ["kind": "hello", "version": version]) {
            var size = UInt32(hello.count)
            try? FileHandle.standardOutput.write(contentsOf: Data(bytes: &size, count: 4) + hello)
        }
        let browser = NSRunningApplication(processIdentifier: getppid())?.bundleIdentifier ?? ""
        let input = FileHandle.standardInput
        var library = Library.standardRoot
        #if DEBUG
            if let own = ProcessInfo.processInfo.environment["QUORUM_ROOT"] { library = URL(filePath: own) }
        #endif
        let app = LocalSocket.Client(path: socket(in: library))
        func pass(_ event: MeetEvent) {
            guard let message = try? JSONEncoder().encode(Passed(event: event, browser: browser)) else { return }
            // The app was updated while this copy ran and does not know it any more. The browser starts the new one with the next event.
            if app.send(message) == .refused { exit(0) }
        }
        var room: String?
        while let head = try? input.read(upToCount: 4), head.count == 4 {
            let size = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard size < 1 << 20, let body = try? input.read(upToCount: size), body.count == size else { break }
            guard let event = try? JSONDecoder().decode(MeetEvent.self, from: body) else { continue }
            room = event.room ?? room
            pass(event)
        }
        // The browser or the tab is gone, perhaps without a word. A frame that never saw a call ends none.
        if let room { pass(MeetEvent(kind: .end, at: Date.now.timeIntervalSince1970, room: room, lost: true)) }
    }

    /// Where Chromium browsers look for hosts, below Application Support.
    private static let browsers = ["Google/Chrome", "Google/Chrome Beta", "Dia/User Data", "Arc/User Data", "Microsoft Edge", "BraveSoftware/Brave-Browser",
                                   "Chromium", "Vivaldi", "com.operasoftware.Opera", "Coccoc", "CocCoc/Browser", "Comet"]

    /// Tells every browser on this Mac where Quorum is now, and puts the extension where the user can pick it.
    static func install(extensionTo folder: URL) throws {
        let manifest = try JSONSerialization.data(withJSONObject: [
            "name": name, "description": "Quorum", "type": "stdio", "path": Bundle.main.executableURL!.path, "allowed_origins": ["chrome-extension://\(extensionID)/"],
        ] as [String: Any], options: [.prettyPrinted, .withoutEscapingSlashes])
        let files = FileManager.default
        for browser in browsers {
            let home = URL.applicationSupportDirectory.appending(path: browser)
            guard files.fileExists(atPath: home.path) else { continue }
            let hosts = home.appending(path: "NativeMessagingHosts")
            try files.createDirectory(at: hosts, withIntermediateDirectories: true)
            try manifest.write(to: hosts.appending(path: "\(name).json"), options: .atomic)
        }
        guard let source = Bundle.main.resourceURL?.appending(path: "MeetExtension") else { return }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // The manifest goes last: a browser that reads a newer version there finds all of it.
        let contents = try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
        for file in contents.filter({ $0.lastPathComponent != "manifest.json" }) + contents.filter({ $0.lastPathComponent == "manifest.json" }) {
            try Data(contentsOf: file).write(to: folder.appending(path: file.lastPathComponent), options: .atomic)
        }
    }
}

/// The web call in a browser tab, as the extension sees it.
@MainActor @Observable
final class MeetLink {
    private(set) var call: Call?
    private(set) var people: [String] = []
    private(set) var speaking: [String] = []
    /// What the extension could read of the last call since the app started.
    private(set) var health: CallHealth?
    /// True once the extension has spoken to this app.
    private(set) var isConnected = UserDefaults.quorum.bool(forKey: "meetConnected")
    /// The browser the last call was in.
    private(set) var browser = ""

    @ObservationIgnored private var room: String?
    /// The user's name in the call, as last seen.
    @ObservationIgnored private var me: String?
    @ObservationIgnored private var lastSeen = Date.distantPast
    @ObservationIgnored private var watchdog: Timer?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var log: VoiceLog?
    /// Seconds in the recording now; it stands still while the Mac sleeps, as the recording does.
    @ObservationIgnored private var logClock: () -> Double = { 0 }
    @ObservationIgnored private var onChange: () -> Void = {}
    @ObservationIgnored private let socket: String
    @ObservationIgnored private var server: LocalSocket?
    /// Why the extension cannot reach the app.
    private(set) var problem: String?

    init(library: URL) { socket = MeetHost.socket(in: library) }

    func start(onChange: @escaping () -> Void) {
        self.onChange = onChange
        let own = LocalSocket.program(getpid())
        do {
            // Names and who speaks when: only another copy of this very program may say it, and nobody else can listen.
            server = try LocalSocket(path: socket, accepts: { LocalSocket.program($0) == own }) { [weak self] message in
                guard let passed = try? JSONDecoder().decode(MeetHost.Passed.self, from: message) else { return }
                // Not a task: the order of the messages counts.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(passed.event, passed.browser) } }
            }
        } catch { problem = error.localizedDescription }
    }

    /// The user is the same in every call of a service, and its page does not always say who they are.
    private static func nameKey(_ service: String) -> String { service == "Google Meet" ? "meetName" : "meetName.\(service)" }

    func knowsName(in service: String) -> Bool { UserDefaults.quorum.string(forKey: Self.nameKey(service)) != nil }

    private func take(_ event: MeetEvent, _ browser: String) {
        if !isConnected {
            isConnected = true
            UserDefaults.quorum.set(true, forKey: "meetConnected")
        }
        if event.kind == .end {
            // A second tab that closes does not end this call.
            guard event.room == nil || event.room == room else { return }
            if event.lost == true { endSoon() } else { end() }
            return
        }
        // Teams and Zoom have no meeting code, so a reloaded extension comes back to the same call under a new room.
        let returns = leaving != nil && event.kind == .call && event.service == call?.service
        guard event.room != nil, room == nil || event.room == room || returns else { return }
        leaving?.cancel()
        leaving = nil
        lastSeen = .now
        room = event.room
        if event.kind == .call {
            let service = event.service ?? "Google Meet"
            people = event.people ?? []
            self.browser = CallApp.of(browser)?.name ?? browser
            if let name = event.me, !name.isEmpty {
                me = name
                UserDefaults.quorum.set(name, forKey: Self.nameKey(service))
            } else {
                // A name kept from another service counts only when somebody here goes by it.
                me = UserDefaults.quorum.string(forKey: Self.nameKey(service))
                    ?? UserDefaults.quorum.string(forKey: "meetName").flatMap { people.contains($0) ? $0 : nil }
            }
            for (old, new) in event.renamed ?? [:] { log?.rename(old, to: new) }
            log?.present(people, me: me)
            health = CallHealth(service: service, version: event.version, counts: event.health ?? [:], people: people.count)
            let title = event.title.flatMap { MeetingTab.title($0, service: service) }
            let now = Call(bundleID: CallApp.of(browser)?.prefix ?? "com.google.Chrome", service: service, title: title)
            if watchdog == nil {
                // The page reports every five seconds; silence means it crashed.
                watchdog = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { if let self, self.lastSeen.timeIntervalSinceNow < -20 { self.end() } }
                }
            }
            if now != call {
                call = now
                onChange()
            }
        } else {
            speaking = event.names ?? []
            log?.speaking(speaking, at: logClock() - (Date.now.timeIntervalSince1970 - event.at))
        }
    }

    /// A reload of the extension looks like a closed tab for a moment; the call goes on if it comes back.
    private func endSoon() {
        guard room != nil, leaving == nil else { return }
        speaking = []
        log?.speaking([], at: logClock())
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.end() }
        }
    }

    private func end() {
        guard room != nil else { return }
        leaving?.cancel()
        leaving = nil
        log?.speaking([], at: logClock())
        room = nil
        call = nil
        people = []
        speaking = []
        watchdog?.invalidate()
        watchdog = nil
        onChange()
    }

    // MARK: While recording

    func startLog(clock: @escaping () -> Double) {
        logClock = clock
        var fresh = VoiceLog()
        if room != nil { fresh.present(people, me: me) }
        fresh.speaking(speaking, at: 0)
        log = fresh
    }

    /// The name the page showed as speaking between two moments of the recording.
    func speaker(from t0: Double, to t1: Double) -> String? { log?.speaker(from: t0, to: t1) }

    /// Nil while no web call was seen during the recording.
    func logSoFar() -> VoiceLog? { log?.upTo(logClock()) }

    func finishLog() -> VoiceLog? {
        defer { log = nil }
        return logSoFar()
    }
}
