import AppKit
import QuorumCore
import SwiftUI
import UniformTypeIdentifiers

extension AppModel {
    func chooseImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = true
        panel.prompt = tr("Import")
        NSApp.activate()
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    /// False when none of them is sound or video, so a drop of something else is refused.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Bool {
        let media = urls.filter { $0.isFileURL && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .audiovisualContent) == true }
        guard !media.isEmpty else { return false }
        Task {
            for url in media {
                importing.insert(url)
                do {
                    let meeting = try await library.importRecording(url)
                    add(meeting)
                    selection = meeting.id
                    arrived(meeting.id)
                } catch { alert = tr("“\(url.lastPathComponent)” could not be imported: \(error.localizedDescription)") }
                importing.remove(url)
            }
        }
        return true
    }
}

/// Over the window while files are read.
struct ImportProgress: View {
    let model: AppModel

    var body: some View {
        if let url = model.importing.first {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(tr("Importing “\(url.lastPathComponent)”")).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 18).frame(height: 40).glassEffect(.regular, in: .capsule).padding(12)
        }
    }
}
