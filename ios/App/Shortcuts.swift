import AppIntents

/// For Siri, Spotlight, the Shortcuts app and the Action button, without any set-up.
struct Shortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRecording(), phrases: ["Record a meeting with \(.applicationName)", "Start recording with \(.applicationName)"],
                    shortTitle: "Record meeting", systemImageName: "waveform.badge.mic")
        AppShortcut(intent: MarkMoment(), phrases: ["Mark this moment in \(.applicationName)"], shortTitle: "Mark this moment", systemImageName: "star.fill")
        AppShortcut(intent: StopRecording(), phrases: ["Stop recording with \(.applicationName)"], shortTitle: "Stop and save", systemImageName: "stop.fill")
    }
}
