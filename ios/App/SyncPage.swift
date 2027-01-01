import QuorumCore
import SwiftUI
import UniformTypeIdentifiers

/// The folder that keeps the meetings of the iPhone and the Mac the same.
struct SyncPage: View {
    @Environment(PhoneModel.self) private var model
    @State private var picks = false
    /// Why the picked folder could not be kept.
    @State private var refusal: String?

    var body: some View {
        let sync = model.sync
        Form {
            Section {
                Text(tr("Pick the same folder here and on your Mac, and your meetings are on both."))
                if sync.place == nil {
                    // A folder that could not be opened again.
                    if case .problem(let problem) = sync.state { warning(problem) }
                    Button(tr("Choose folder"), systemImage: "folder") { picks = true }
                }
                if let refusal { warning(refusal) }
            }
            if sync.place == nil { steps } else { state(sync) }
            Section(tr("Good to know")) {
                ForEach(SyncModel.facts, id: \.self) { Text($0).font(.subheadline) }
            }
        }
        .navigationTitle(tr("Sync with the Mac")).navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picks, allowedContentTypes: [.folder]) { result in
            do {
                try sync.start(result.get())
                refusal = nil
            } catch { refusal = error.localizedDescription }
        }
    }

    private var steps: some View {
        Section(tr("With iCloud Drive")) {
            step(1, tr("On the Mac, open Settings → Share → Sync and choose iCloud Drive."))
            step(2, tr("Here, tap “Choose folder”."))
            step(3, tr("Pick iCloud Drive, the same place as on the Mac."))
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Label { Text(text) } icon: { Image(systemName: "\(number).circle.fill").foregroundStyle(Ink.mine) }
            .accessibilityElement(children: .combine)
    }

    private func state(_ sync: SyncModel) -> some View {
        Section {
            LabeledContent(tr("Folder"), value: sync.place ?? "")
            LabeledContent(tr("Last synced"), value: sync.lastRun.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.locale)) } ?? tr("Not yet"))
            if sync.waiting > 0 { LabeledContent(tr("Meetings waiting for iCloud"), value: "\(sync.waiting)") }
            if case .problem(let problem) = sync.state {
                warning(problem)
                Button(tr("Try again")) { Task { await sync.now() } }
            }
            if sync.state == .working {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(tr("Syncing…")).foregroundStyle(Ink.quiet)
                }
                .accessibilityElement(children: .combine)
            } else {
                Button(tr("Sync now"), systemImage: "arrow.triangle.2.circlepath") { Task { await sync.now() } }
            }
            Button(tr("Choose another folder"), systemImage: "folder") { picks = true }
            Button(tr("Stop syncing"), systemImage: "xmark.circle") { withMotion { sync.stop() } }
        } footer: { Text(tr("Stopping deletes nothing.")) }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning)
    }
}
