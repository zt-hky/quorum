import AppKit
import QuorumCore
import SwiftUI
import TranscribeCpp

@main
enum Main {
    static func main() {
        #if DEBUG
            if let job = SpeechBench.job { SpeechBench.run(job) }
        #endif
        if MeetHost.isWanted { MeetHost.run() } else { QuorumApp.main() }
    }
}

struct QuorumApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Quorum", id: "main") {
            MainView(model: delegate.model)
                .frame(minWidth: 820, minHeight: 520)
                .background(WindowOpener(model: delegate.model))
        }
        .defaultSize(width: 1140, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            // Read here, so that the menus change with the language.
            let _ = delegate.model.settings.appLanguage
            CommandGroup(replacing: .newItem) {
                Button(delegate.model.isRecording ? tr("Stop recording") : tr("Record meeting")) { delegate.model.toggleRecording() }.keyboardShortcut("r")
            }
            // The first page has no row in the list, so the menu leads there.
            CommandGroup(before: .sidebar) {
                Button(tr("Home")) {
                    delegate.model.selection = nil
                    delegate.model.showMainWindow()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                Divider()
            }
            MeetingFileCommands(model: delegate.model)
            FormatCommands(model: delegate.model)
            CommandGroup(after: .appSettings) { Button(tr("Set up Quorum…")) { delegate.model.openSetup() } }
            CommandMenu(tr("Playback")) {
                Button(delegate.model.player.isPlaying ? tr("Pause") : tr("Play")) { delegate.model.player.toggle() }.keyboardShortcut(.space, modifiers: [])
                Button(tr("Back 5 seconds")) { delegate.model.player.seek(delegate.model.player.time - 5) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button(tr("Forward 5 seconds")) { delegate.model.player.seek(delegate.model.player.time + 5) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            }
        }

        MenuBarExtra {
            MenuBarPanel(model: delegate.model, panel: delegate.model.panel)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)

        Settings { SettingsView(model: delegate.model) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    private var panel: FloatingPanel?

    override init() {
        Transcribe.disableLogging()
        do {
            #if DEBUG
                let root = ProcessInfo.processInfo.environment["QUORUM_ROOT"].map { URL(filePath: $0) }
                model = try AppModel(library: root.map { try Library(root: $0) } ?? Library.standard())
            #else
                model = try AppModel(library: Library.standard())
            #endif
        } catch {
            fatalError("Quorum cannot create its data folder: \(error)")
        }
        super.init()
    }

    func applicationDidFinishLaunching(_: Notification) {
        #if DEBUG
            if Snapshots.runIfAsked(model) { return }
        #endif
        panel = FloatingPanel(model: model)
        HotKey.start(model.settings.shortcut) { [model] in model.pressedShortcut() }
        model.startWatching()
    }

    func application(_: NSApplication, open urls: [URL]) { urls.forEach(model.open) }

    /// Closing the window leaves the app in the menu bar, ready for the next call.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply { model.mayQuit() ? .terminateNow : .terminateCancel }

    func applicationWillTerminate(_: Notification) {
        model.stopRecording()
        model.saveNow()
        model.releaseModels()
    }
}

/// Lets code outside SwiftUI bring the main window back after it was closed.
private struct WindowOpener: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.onAppear {
            model.showMainWindow = {
                openWindow(id: "main")
                NSApp.activate()
            }
        }
    }
}
