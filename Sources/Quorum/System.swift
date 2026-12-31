import AVFoundation
import AppKit
import Carbon.HIToolbox
import IOKit.ps
import QuorumCore
import Security

extension UserDefaults {
    /// A debug run with a library of its own keeps its settings out of the real ones.
    @MainActor static let quorum: UserDefaults = {
        #if DEBUG
            if ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil { return UserDefaults(suiteName: "vn.io.kyng.quorum.debug")! }
        #endif
        return .standard
    }()
}

/// API keys and tokens, in the login keychain.
enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "vn.io.kyng.quorum", kSecAttrAccount: account]
    }

    static let changed = Notification.Name("vn.io.kyng.quorum.keys")

    private static func accounts(_ id: String) -> [String] { AppSettings.keyAccounts(id) }

    /// Asks for the entry only, not its secret, so macOS shows no prompt.
    static func has(_ id: String) -> Bool { accounts(id).contains(where: exists) }

    /// This very account, not one that shares its key.
    static func exists(_ account: String) -> Bool { SecItemCopyMatching(query(account) as CFDictionary, nil) == errSecSuccess }

    /// The API key for `id`, only for the place it was saved for. Empty when none is saved.
    static func key(_ id: String, at place: String, _ settings: AppSettings) throws -> String {
        try settings.keyAccount(id, at: place, saved: exists).map(get) ?? ""
    }

    static func get(_ id: String) -> String {
        for account in accounts(id) {
            var item: CFTypeRef?
            let q = query(account).merging([kSecReturnData: true]) { a, _ in a }
            if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data { return String(decoding: data, as: UTF8.self) }
        }
        return ""
    }

    /// Empty deletes the key.
    static func set(_ value: String, for id: String) throws {
        // Views listen on the main thread; a sign-in saves its new tokens from elsewhere.
        defer { DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) } }
        guard !value.isEmpty else { return accounts(id).forEach { SecItemDelete(query($0) as CFDictionary) } }
        // An update in place: deleting first would lose a rotated token if the new one could not be added.
        var status = SecItemUpdate(query(id) as CFDictionary, [kSecValueData: Data(value.utf8)] as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(id).merging([kSecValueData: Data(value.utf8), kSecAttrLabel: "Quorum"]) { a, _ in a } as CFDictionary, nil)
        }
        if status != errSecSuccess { throw ServiceError(tr("Keychain did not save the entry (code \(status)).")) }
    }
}

/// Which keys are saved. Views ask at every redraw, so the answer is kept; and they redraw when a key is saved or deleted.
@MainActor @Observable
final class KeyRing {
    /// Goes up when a key is saved, replaced or deleted.
    private(set) var changes = 0
    @ObservationIgnored private var known: [String: Bool] = [:]

    init() {
        NotificationCenter.default.addObserver(forName: Keychain.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.known = [:]
                self?.changes += 1
            }
        }
    }

    func has(_ id: String) -> Bool {
        _ = changes
        if let answer = known[id] { return answer }
        let answer = Keychain.has(id)
        known[id] = answer
        return answer
    }
}

/// `ssh -L` for the length of one task.
final class Tunnel {
    let baseURL: String
    private let process = Process()

    init(to base: String, via host: String) async throws {
        try Gate.shared.check(host)
        guard var parts = URLComponents(string: base), let target = parts.host else { throw ServiceError(tr("This address is not valid: \(base)")) }
        let remotePort = parts.port ?? (parts.scheme == "https" ? 443 : 80)
        let port = try Self.freePort()
        parts.host = "127.0.0.1"
        parts.port = port
        baseURL = parts.string!

        let errors = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        // A shared master connection would keep the forward open after this process ends.
        process.arguments = ["-N", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "ExitOnForwardFailure=yes",
                             "-o", "ControlMaster=no", "-o", "ControlPath=none",
                             "-L", "127.0.0.1:\(port):\(target):\(remotePort)", "--", host]
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        for _ in 0..<150 {
            if Self.accepts(port) { return }
            if !process.isRunning {
                let text = String(decoding: errors.fileHandleForReading.availableData, as: UTF8.self)
                throw ServiceError(tr("SSH to \(host) did not open. \(text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200))"))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        process.terminate()
        throw ServiceError(tr("SSH to \(host) did not answer within 15 seconds."))
    }

    deinit { if process.isRunning { process.terminate() } }

    private static func socket<T>(_ port: Int, _ body: (Int32, UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    static func accepts(_ port: Int) -> Bool { socket(port) { connect($0, $1, $2) == 0 } }

    private static func freePort() throws -> Int {
        let port = socket(0) { fd, address, size -> Int in
            guard bind(fd, address, size) == 0 else { return 0 }
            var bound = sockaddr_in(), length = size
            _ = withUnsafeMutablePointer(to: &bound) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            return Int(UInt16(bigEndian: bound.sin_port))
        }
        guard port > 0 else { throw ServiceError(tr("No free port is left for SSH.")) }
        return port
    }
}

/// Ollama for the length of one task, unless it is already running: nothing stays in memory between meetings.
final class OllamaServer {
    private let process = Process()

    /// The user's own Ollama first, then the engine Quorum fetched.
    static var binary: String? {
        ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama",
         NSHomeDirectory() + "/Applications/Ollama.app/Contents/Resources/ollama", OllamaEngine.binary].first(where: FileManager.default.isExecutableFile)
    }

    /// Returns nil when the server at `base` already answers or is not on this Mac.
    static func start(for provider: LLMProvider) async throws -> OllamaServer? {
        let port = URL(string: provider.baseURL)?.port ?? 11434
        guard provider.isLocalAddress, !Tunnel.accepts(port) else { return nil }
        guard let binary else {
            throw ServiceError(tr("Ollama is not installed on this Mac. Get it in Settings → Minutes."))
        }
        let server = OllamaServer()
        server.process.executableURL = URL(filePath: binary)
        server.process.arguments = ["serve"]
        server.process.environment = ProcessInfo.processInfo.environment.merging(["OLLAMA_HOST": "127.0.0.1:\(port)"]) { _, new in new }
        server.process.standardOutput = FileHandle.nullDevice
        server.process.standardError = FileHandle.nullDevice
        try server.process.run()
        for _ in 0..<200 where server.process.isRunning {
            if Tunnel.accepts(port) { return server }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ServiceError(tr("Ollama did not start. Open Terminal and run ollama serve to see why."))
    }

    deinit { if process.isRunning { process.terminate() } }
}

/// One key combination that works in every app.
@MainActor
enum HotKey {
    private static var reference: EventHotKeyRef?
    private static var action: () -> Void = {}
    private static var current = Shortcut.standard
    /// Another app keeps the shortcut to itself, so it does nothing here.
    private(set) static var isTaken = false

    static func start(_ shortcut: Shortcut, _ action: @escaping () -> Void) {
        self.action = action
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.action() }
            return noErr
        }, 1, &kind, nil, nil)
        current = shortcut
        isTaken = !register(shortcut)
    }

    /// False when macOS or another app has it; the old one then stays.
    static func use(_ shortcut: Shortcut) -> Bool {
        pause()
        guard !isSystems(shortcut), register(shortcut) else {
            resume()
            return false
        }
        current = shortcut
        isTaken = false
        return true
    }

    /// While a new one is being typed, the old one must reach the field and not the recorder.
    static func pause() {
        reference.map { _ = UnregisterEventHotKey($0) }
        reference = nil
    }

    static func resume() { if reference == nil { isTaken = !register(current) } }

    private static func carbon(_ modifiers: Shortcut.Modifiers) -> UInt32 {
        [(Shortcut.Modifiers.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
            .reduce(0) { modifiers.contains($1.0) ? $0 | UInt32($1.1) : $0 }
    }

    /// Not exclusively: that would take the keys away from an app that has them already, without a word to the user.
    private static func register(_ shortcut: Shortcut) -> Bool {
        RegisterEventHotKey(UInt32(shortcut.code), carbon(shortcut.modifiers), EventHotKeyID(signature: 0x51_52_4D_31, id: 1), GetApplicationEventTarget(), 0,
                            &reference) == noErr
    }

    /// Spotlight, screenshots and the others of System Settings → Keyboard.
    private static func isSystems(_ shortcut: Shortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true && $0[kHISymbolicHotKeyCode as String] as? Int == shortcut.code
                && $0[kHISymbolicHotKeyModifiers as String] as? Int == Int(carbon(shortcut.modifiers))
        }
    }
}

@MainActor
enum Power {
    static var onAC: Bool {
        IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo().takeRetainedValue())?.takeUnretainedValue() as String? == kIOPSACPowerValue
    }

    private static var changed: () -> Void = {}

    static func observe(_ action: @escaping () -> Void) {
        changed = action
        let source = IOPSNotificationCreateRunLoopSource({ _ in MainActor.assumeIsolated { Power.changed() } }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }
}

/// Plays both tracks of a meeting together.
@MainActor @Observable
final class Player {
    private(set) var meetingID: String?
    private(set) var time = 0.0
    private(set) var isPlaying = false
    /// Counts the jumps, so that whatever follows the sound can tell one from the ticks of playing.
    private(set) var seeks = 0
    /// The waveform is being dragged: what follows the sound then keeps up at once.
    @ObservationIgnored var isScrubbing = false
    /// The stretch of the meeting the transcript page shows, for the timeline to mark.
    var shown: ClosedRange<Double>?
    var rate: Float = 1 { didSet { players.forEach { $0.rate = rate } } }
    private var players: [AVAudioPlayer] = []
    private var timer: Timer?

    func open(_ meeting: Meeting, library: Library) {
        guard meetingID != meeting.id else { return }
        close()
        meetingID = meeting.id
        players = ["mic", "system"].compactMap { try? AVAudioPlayer(contentsOf: library.audio(meeting.id, $0)) }
        for p in players {
            p.enableRate = true
            p.rate = rate
            p.prepareToPlay()
        }
    }

    /// The sound of the meeting changed on disk, as after a join: `open` alone would keep playing the old files.
    func reload(_ meeting: Meeting, library: Library) {
        guard meetingID == meeting.id else { return }
        close()
        open(meeting, library: library)
    }

    func close() {
        pause()
        players = []
        meetingID = nil
        time = 0
    }

    func toggle() { isPlaying ? pause() : play() }

    func play(from start: Double? = nil) {
        guard let first = players.first else { return }
        if let start { seek(start) } else if time >= first.duration - 0.1 { seek(0) }
        let at = first.deviceCurrentTime + 0.05
        players.forEach { $0.play(atTime: at) }
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let first = self.players.first else { return }
                if first.isPlaying { self.time = first.currentTime } else { self.pause() }
            }
        }
    }

    func pause() {
        players.forEach { $0.pause() }
        timer?.invalidate()
        isPlaying = false
    }

    func seek(_ t: Double) {
        let wasPlaying = isPlaying
        pause()
        time = min(max(t, 0), players.first?.duration ?? 0)
        players.forEach { $0.currentTime = time }
        seeks += 1
        if wasPlaying { play() }
    }
}
