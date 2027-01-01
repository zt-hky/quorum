import Foundation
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

    /// What is saved with a key. On an iPhone it can be read while the phone is locked, which it is when the minutes are written.
    private static func entry(_ value: String) -> [CFString: Any] {
        #if os(iOS)
            [kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        #else
            [kSecValueData: Data(value.utf8)]
        #endif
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
        var status = SecItemUpdate(query(id) as CFDictionary, entry(value) as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(id).merging(entry(value)) { a, _ in a }.merging([kSecAttrLabel: "Quorum"]) { a, _ in a } as CFDictionary, nil)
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
