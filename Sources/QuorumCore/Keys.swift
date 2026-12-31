/// An API key goes only to the host it was saved for: an address that is half typed, or changed to another service, gets nothing.
extension AppSettings {
    /// One account at a service covers speech and minutes; a key saved for one serves the other.
    private static let shared = ["gemini-transcribe": "gemini", "openai-transcribe": "openai", "groq-whisper": "groq"]

    /// The Keychain accounts whose key serves `id`, its own first.
    public static func keyAccounts(_ id: String) -> [String] { [id] + shared.filter { $0.key == id || $0.value == id }.map { $0.key == id ? $0.value : $0.key } }

    private var keyPlaces: [(id: String, place: String)] {
        cloud.map { ($0.id, $0.keyPlace) } + (providers + LLMProvider.templates).map { ($0.id, $0.keyPlace) }
    }

    /// Keys that 0.2 saved count for the addresses in use now. Only the first time.
    public mutating func adoptKeys(saved: (String) -> Bool) {
        guard keyHosts == nil else { return }
        keyHosts = keyPlaces.reduce(into: [String: String]()) { if $0[$1.id] == nil, saved($1.id) { $0[$1.id] = $1.place } }
    }

    /// The key of `account` was entered, for the address set now, or deleted. Accounts that are no AI and no speech service have none.
    public mutating func keyChanged(_ account: String, saved: Bool) {
        if !saved { return Self.keyAccounts(account).forEach { keyHosts?[$0] = nil } }
        guard let place = keyPlaces.first(where: { $0.id == account })?.place else { return }
        keyHosts = (keyHosts ?? [:]).merging([account: place]) { $1 }
    }

    /// The account whose key serves `id` at `place`; nil when no key is saved. Throws when the key was saved for another host.
    public func keyAccount(_ id: String, at place: String, saved: (String) -> Bool) throws -> String? {
        guard let account = Self.keyAccounts(id).first(where: saved) else { return nil }
        guard keyHosts?[account] == place else { throw ServiceError(tr("The API key was not saved for \(place). Enter it again.")) }
        return account
    }
}
