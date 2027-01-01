import Foundation

/// A speech-to-text service on the network. On-device models are listed in `LocalModel`.
public struct CloudEngine: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case openAI, gemini }
    public var id: String
    public var name: String
    public var kind: Kind
    public var baseURL: String
    public var model: String

    public init(id: String = UUID().uuidString, name: String, kind: Kind, baseURL: String, model: String) {
        (self.id, self.name, self.kind, self.baseURL, self.model) = (id, name, kind, baseURL, model)
    }

    /// Where its API key goes.
    public var keyPlace: String { URL(string: baseURL)?.host()?.lowercased() ?? "" }
    /// The user's own server on this Mac: the audio stays here.
    public var isLocal: Bool { Gate.isThisMac(URL(string: baseURL)?.host()) }
    /// A server of the user's own is mostly set up without one.
    public var needsKey: Bool { !HTTPDelivery.isOwnNetwork(keyPlace) }
    public var isPreset: Bool { Self.presets.contains { $0.id == id } }

    /// Where the audio goes, whole as in the documentation of a service.
    public var endpoint: URL? {
        try? kind == .gemini ? HTTP.url(baseURL, "/v1beta/interactions") : HTTP.endpoint(baseURL, "/audio/transcriptions")
    }

    public static let presets: [CloudEngine] = [
        .init(id: "gemini-transcribe", name: "Gemini Transcribe 1", kind: .gemini,
              baseURL: "https://generativelanguage.googleapis.com", model: "gemini-transcribe-1"),
        .init(id: "openai-transcribe", name: "OpenAI gpt-transcribe", kind: .openAI, baseURL: "https://api.openai.com/v1", model: "gpt-transcribe"),
        .init(id: "groq-whisper", name: "Groq Whisper large-v3", kind: .openAI, baseURL: "https://api.groq.com/openai/v1", model: "whisper-large-v3"),
        .init(id: "cohere-cloud", name: "Cohere Transcribe 2 (API)", kind: .openAI, baseURL: "https://api.cohere.com/v2", model: "cohere-transcribe-2.0"),
    ]

    public var note: String {
        switch id {
        case "gemini-transcribe": tr("On the free tier Google may use the audio to improve its products")
        case "openai-transcribe": tr("Paid by the minute")
        case "groq-whisper": tr("Free tier with an hourly limit")
        case "cohere-cloud": tr("Trial key: 1,000 requests a month")
        default: isLocal ? tr("On this Mac") : keyPlace
        }
    }
}

public struct LLMProvider: Codable, Hashable, Identifiable, Sendable {
    /// The API it speaks, which says nothing about whose service it is: many speak the ones of OpenAI and Anthropic.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case openAI, responses, anthropic, gemini, ollama
        /// No API but the model of the system, on this device.
        case apple

        /// What can stand behind an address.
        public static let servers = allCases.filter { $0 != .apple }

        public var name: String {
            switch self {
            case .openAI: tr("OpenAI compatible (Chat Completions)")
            case .responses: tr("OpenAI compatible (Responses)")
            case .anthropic: tr("Anthropic compatible (Messages)")
            case .gemini: "Gemini"
            case .ollama: "Ollama"
            case .apple: "Apple Intelligence"
            }
        }

        /// What is usually the beginning of an address.
        public var example: String {
            switch self {
            case .openAI, .responses, .anthropic: "https://example.com/v1"
            case .gemini: "https://generativelanguage.googleapis.com/v1beta"
            case .ollama: "http://192.168.1.10:11434"
            case .apple: ""
            }
        }
    }
    public var id: String
    public var name: String
    public var kind: Kind
    public var baseURL: String
    public var model: String
    /// Tokens of transcript per request; longer meetings are written in parts and merged.
    public var budget: Int
    /// Reach `baseURL` from this SSH host instead of from the Mac.
    public var sshHost: String
    /// The model for which Ollama said that it runs at its hosting service.
    public var hostedModel: String?

    public init(id: String = UUID().uuidString, name: String, kind: Kind, baseURL: String, model: String, budget: Int = 100_000,
                sshHost: String = "") {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
        self.budget = budget
        self.sshHost = sshHost
    }

    /// Who the user is told wrote the minutes. Ollama only runs the models, and set-up never mentions it.
    public var writerName: String { kind == .ollama && !model.isEmpty ? model : name }

    /// The server is on this Mac. That alone does not say that the transcript stays here.
    public var isLocalAddress: Bool { sshHost.isEmpty && Gate.isThisMac(URL(string: baseURL)?.host()) }

    /// Where its API key goes: the host, and the machine it is reached from.
    public var keyPlace: String { (sshHost.isEmpty ? "" : "\(sshHost) → ") + (URL(string: baseURL)?.host()?.lowercased() ?? "") }

    /// Ollama and Apple's model have none.
    public var takesKey: Bool { kind != .ollama && kind != .apple }

    /// A server of the user's own is mostly set up without one.
    public var needsKey: Bool { takesKey && !HTTPDelivery.isOwnNetwork(URL(string: baseURL)?.host() ?? "") }

    /// Where the transcript goes, whole as in the documentation of a service.
    public var endpoint: URL? { try? endpoint(at: baseURL) }

    func endpoint(at base: String) throws -> URL {
        switch kind {
        case .openAI: try HTTP.endpoint(base, "/chat/completions")
        case .responses: try HTTP.endpoint(base, "/responses")
        case .anthropic: try HTTP.endpoint(base, "/messages")
        case .gemini: try HTTP.endpoint(base, "/models/\(RequestTemplate.encoded(model)):streamGenerateContent").appending(queryItems: [.init(name: "alt", value: "sse")])
        case .ollama: try HTTP.endpoint(base, "/api/chat")
        case .apple: throw ServiceError(tr("No valid address yet"))
        }
    }

    /// Ollama passes these names on to its hosting service, whatever its server says about them and whichever of its two APIs is used.
    var isCloudName: Bool { model.lowercased().hasSuffix("-cloud") || model.lowercased().hasSuffix(":cloud") }

    /// The transcript stays on this Mac. Ollama passes models with "cloud" in their tag on to its hosting service; `hostedModel` is what
    /// it said itself. Before a transcript is sent it is asked again (`LLMClient.host`).
    public var isLocal: Bool {
        if kind == .apple { return true }
        guard isLocalAddress else { return false }
        return model.isEmpty || !(model == hostedModel || isCloudName)
    }

    /// The way to a model on this Mac, which needs no key and no account.
    public static let local = LLMProvider(id: "ollama", name: "Ollama", kind: .ollama, baseURL: "http://127.0.0.1:11434", model: "", budget: 16_000)
    public static let apple = LLMProvider(id: "apple", name: "Apple Intelligence", kind: .apple, baseURL: "", model: "")
    private static let gemini = LLMProvider(id: "gemini", name: "Gemini", kind: .openAI,
                                            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", model: "")
    private static let openAI = LLMProvider(id: "openai", name: "OpenAI", kind: .openAI, baseURL: "https://api.openai.com/v1", model: "")
    private static let claude = LLMProvider(id: "anthropic", name: "Claude", kind: .anthropic, baseURL: "https://api.anthropic.com/v1", model: "")

    public static let presets = [local, gemini, openAI, claude]

    /// Services by name; the user brings the key and picks the model from the service's own list.
    public static let templates = [
        local, gemini, openAI, claude,
        .init(id: "groq", name: "Groq", kind: .openAI, baseURL: "https://api.groq.com/openai/v1", model: ""),
        .init(id: "openrouter", name: "OpenRouter", kind: .openAI, baseURL: "https://openrouter.ai/api/v1", model: ""),
        .init(id: "deepseek", name: "DeepSeek", kind: .openAI, baseURL: "https://api.deepseek.com/v1", model: ""),
        .init(id: "lmstudio", name: "LM Studio", kind: .openAI, baseURL: "http://127.0.0.1:1234/v1", model: "", budget: 16_000),
    ]
}

public struct AppSettings: Codable, Hashable, Sendable {
    public enum AutoProcess: String, Codable, CaseIterable, Sendable { case never, afterStop, onPower }

    /// Goes up when an older version would misread what this one saves.
    static let current = 5
    private var version = AppSettings.current

    /// Language of the app; empty follows macOS.
    public var appLanguage = ""
    /// Languages people speak in the meetings. Anything else an engine thinks it heard is a mistake.
    public var languages = AppSettings.likelyLanguages()
    public var keywords: [Keyword] = []
    /// Take suggested words into the keywords without asking. On for new users; whoever had the app before keeps it off.
    public var addsWords = true
    /// Name the voices of people the user named before.
    public var recogniseVoices = true
    /// Learn the user's own voice from the microphone in calls. Forgetting that voice turns it off.
    public var learnOwnVoice = true
    /// Show what is said while it is recorded.
    public var liveTranscript = false
    public var detectCalls = true
    /// Services, by name, whose calls are recorded or ignored without asking.
    public var callRules: [String: CallRule] = [:]
    /// The hide button leaves a tab at the edge of the screen; otherwise only the menu bar.
    public var hidesToTab = true
    /// Asks macOS to leave the floating panel out of shared screens; since macOS 15 ScreenCaptureKit ignores that.
    public var hidePanelFromSharing = true
    /// Name meetings after the calendar event, or the browser tab, that is on now.
    public var useCalendar = false
    public var readTabs = false
    /// Names from the browser extension.
    public var meetNames = false
    public var welcomed = false
    public var autoProcess = AutoProcess.afterStop
    public var quality = Quality.automatic
    /// Ticked engines; the first is the one an automatic run settles on.
    public var engines = ["cohere-2"]
    public var writers = ["ollama"]
    public var cloud = CloudEngine.presets
    public var providers = LLMProvider.presets
    /// ISO code; empty is the language of the app.
    public var minutesLanguage = ""
    public var minutesInstructions = ""
    /// Kind of minutes; nil lets the writer choose for each meeting.
    public var minutesKind: MinutesKind?
    /// The user's saved prompts.
    public var prompts: [MinutesPrompt] = []
    /// The one of `prompts` that is the default while `minutesKind` is `.own`.
    public var minutesPromptID: String?
    /// Starts and stops a recording from any app.
    public var shortcut = Shortcut.standard
    public var outputs: [Output] = []
    /// No request, tunnel or hand-over that ends anywhere but on this Mac. `Gate` keeps it.
    public var nothingLeaves = false
    /// The host each API key was saved for, by Keychain account; nil until the keys of 0.2 are counted.
    public var keyHosts: [String: String]?
    public init() {}

    /// Languages the default engine writes.
    public static let spokenLanguages = ["ar", "de", "el", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "vi", "zh"]

    /// What macOS is set to, what is spoken in the region, and English.
    static func likelyLanguages(preferred: [String] = Locale.preferredLanguages, region: String? = Locale.current.region?.identifier) -> [String] {
        let local = region.flatMap { Locale.Language(identifier: "und-\($0)").maximalIdentifier.split(separator: "-").first.map(String.init) }
        let all = [local].compactMap { $0 } + preferred.prefix(2).compactMap { Locale.Language(identifier: $0).languageCode?.identifier } + ["en"]
        return all.reduce(into: []) { if !$0.contains($1), spokenLanguages.contains($1) { $0.append($1) } }
    }

    /// What happens when a call of `service` begins; nil asks. "Always" switches on what it needs: calls are noticed, and for Google Meet,
    /// which is a tab among others, the browser's tabs are read.
    public mutating func setRule(_ rule: CallRule?, for service: String) {
        callRules[service] = rule
        guard rule == .always else { return }
        detectCalls = true
        if service == MeetingTab.googleMeet { readTabs = true }
    }

    /// Whether joining a Google Meet call records it: the rule, and a way to learn that the tab is one.
    public func recordsMeet(withExtension: Bool) -> Bool {
        detectCalls && callRules[MeetingTab.googleMeet] == .always && (readTabs || meetNames && withExtension)
    }

    /// Reads saved settings; anything a newer version added keeps its default.
    public static func load(_ data: Data?) -> AppSettings { read(data).settings }

    /// A value this version cannot read costs only itself, in a list only that item. `isWhole` is then false, and also for settings
    /// of a newer version: the next change would lose something, so the caller keeps a copy.
    public static func read(_ data: Data?) -> (settings: AppSettings, isWhole: Bool) {
        func object(_ d: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
        guard let data else { return (AppSettings(), true) }
        guard var saved = object(data).map(renewed), let base = (try? JSONEncoder().encode(AppSettings())).flatMap(object) else { return (AppSettings(), false) }
        func decoded(_ values: [String: Any]) -> AppSettings? {
            (try? JSONSerialization.data(withJSONObject: base.merging(values) { $1 })).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        }
        var isWhole = saved["version"] as? Int ?? 0 <= current
        if decoded(saved) == nil {
            isWhole = false
            func fits(_ key: String, _ value: Any) -> Bool { decoded([key: value]) != nil }
            for (key, value) in saved where !fits(key, value) {
                switch value {
                case let list as [Any]: saved[key] = list.filter { fits(key, [$0]) }
                case let entries as [String: Any]: saved[key] = entries.filter { fits(key, [$0.key: $0.value]) }
                default: saved[key] = nil
                }
                if let rest = saved[key], !fits(key, rest) { saved[key] = nil }
            }
            // What was dropped is not for a new user's default to decide.
            saved = renewed(saved)
        }
        guard var settings = decoded(saved) else { return (AppSettings(), false) }
        settings.version = current
        return (settings, isWhole)
    }

    /// Settings of earlier versions in the form of today.
    private static func renewed(_ old: [String: Any]) -> [String: Any] {
        var new = old
        if new["keywords"] == nil, let words = old["vocabulary"] as? [String] {
            new["keywords"] = words.map { ["id": UUID().uuidString, "text": $0, "heard": []] as [String: Any] }
        }
        // Nothing starts by itself, and no model is exchanged, because of an update.
        if new["autoProcess"] == nil { new["autoProcess"] = AutoProcess.never.rawValue }
        if new["quality"] == nil { new["quality"] = Quality.own.rawValue }
        if new["addsWords"] == nil { new["addsWords"] = false }
        if new["languages"] == nil, let one = old["language"] as? String, !one.isEmpty { new["languages"] = [one] }
        // Until 0.4.0 there was one prompt, without a name.
        if new["prompts"] == nil, let text = old["minutesPrompt"] as? String, !text.isEmpty {
            new["prompts"] = [["id": "own", "name": tr("My own prompt"), "text": text]]
            new["minutesPromptID"] = "own"
        }
        if let name = ["Tiếng Việt": "vi", "English": "en"][old["minutesLanguage"] as? String ?? ""] { new["minutesLanguage"] = name }
        // Until 0.3.0 Claude was asked through Anthropic's imitation of OpenAI's API.
        if old["version"] as? Int ?? 0 < 4, let providers = old["providers"] as? [[String: Any]] {
            new["providers"] = providers.map { p in
                URL(string: p["baseURL"] as? String ?? "")?.host() == "api.anthropic.com" && p["kind"] as? String == "openAI" ? p.merging(["kind": "anthropic"]) { $1 } : p
            }
        }
        if new["outputs"] == nil, let destinations = old["destinations"] as? [String: Any],
           let data = try? JSONEncoder().encode(Output.migrated(from: destinations)) {
            new["outputs"] = try? JSONSerialization.jsonObject(with: data)
        }
        return new
    }
}
