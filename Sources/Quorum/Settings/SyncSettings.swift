import AppKit
import QuorumCore
import SwiftUI

/// The folder that keeps the meetings of the Mac and the iPhone the same.
struct SyncSection: View {
    let model: AppModel
    /// Why the picked folder could not be kept.
    @State private var refusal: String?

    private static var cloud: URL { URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs") }

    var body: some View {
        let sync = model.sync, hasCloud = FileManager.default.fileExists(atPath: Self.cloud.path)
        Section {
            if let place = sync.place {
                LabeledContent(tr("Folder"), value: place)
                LabeledContent(tr("Last synced"), value: sync.lastRun?.long ?? tr("Not yet"))
                if sync.waiting > 0 { LabeledContent(tr("Meetings waiting for iCloud"), value: "\(sync.waiting)") }
            }
            if case .problem(let problem) = sync.state { Verdict(isGood: false, text: problem) }
            if let refusal { Verdict(isGood: false, text: refusal) }
            if !hasCloud { Text(tr("iCloud Drive is off on this Mac. Switch it on in System Settings, under your name and iCloud.")).foregroundStyle(.secondary) }
            HStack {
                Button(sync.place == nil ? tr("Choose folder…") : tr("Choose another folder…"), action: choose)
                if sync.place != nil {
                    Button(tr("Stop syncing")) { withMotion { sync.stop() } }.help(tr("Stopping deletes nothing."))
                    Spacer()
                    if sync.state == .working {
                        ProgressView().controlSize(.small).accessibilityLabel(tr("Syncing…"))
                    } else {
                        if case .problem = sync.state { Button(tr("Try again")) { Task { await sync.now() } } } else {
                            Button(tr("Sync now")) { Task { await sync.now() } }
                        }
                    }
                }
            }
        } header: { Text(tr("Sync")) } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Pick the same folder here and on your iPhone, and your meetings are on both."))
                if sync.place == nil {
                    Text(tr("1. Here, choose iCloud Drive.\n2. On the iPhone, open Settings → Sync with the Mac.\n3. Choose iCloud Drive there too."))
                }
                ForEach(SyncModel.facts, id: \.self) { Text($0) }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if FileManager.default.fileExists(atPath: Self.cloud.path) { panel.directoryURL = Self.cloud }
        panel.prompt = tr("Choose")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.sync.start(url)
            refusal = nil
        } catch { refusal = error.localizedDescription }
    }
}
