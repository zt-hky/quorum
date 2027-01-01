import AppIntents

/// What can be done to a recording from outside of the app. iOS runs these in the app, which it starts in the background when it has to.
@MainActor
protocol RecordingDeeds: AnyObject {
    /// Whether a recording runs now. Without permission or without a Live Activity it can only begin in the open app.
    func beginOutside() async -> Bool
    func record()
    func mark()
    func askToStop(_ asks: Bool)
    func stop()
}

@MainActor
enum Deeds {
    static weak var phone: RecordingDeeds?
}

struct StartRecording: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Record meeting"
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor func perform() async throws -> some IntentResult {
        if await Deeds.phone?.beginOutside() != true {
            try await continueInForeground(alwaysConfirm: false)
            Deeds.phone?.record()
        }
        return .result()
    }
}

struct MarkMoment: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark this moment"

    @MainActor func perform() async throws -> some IntentResult {
        Deeds.phone?.mark()
        return .result()
    }
}

struct StopRecording: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop and save"

    @MainActor func perform() async throws -> some IntentResult {
        Deeds.phone?.stop()
        return .result()
    }
}

/// The first press of the stop button, and the way back: a pocket presses buttons too.
struct AskToStop: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop"
    static let isDiscoverable = false
    @Parameter(title: "Stop") var asks: Bool

    init() {}
    init(_ asks: Bool) { self.asks = asks }

    @MainActor func perform() async throws -> some IntentResult {
        Deeds.phone?.askToStop(asks)
        return .result()
    }
}
