import QuorumCore
import SwiftUI

/// The window: meetings on the left, one meeting on the right. `Sidebar.swift` and `MeetingView.swift` hold the two sides.
struct MainView: View {
    @Bindable var model: AppModel
    /// Shown instead of the selected meeting, and typed into the search; only the snapshots use them.
    var preview: AnyView?
    var search = ""
    @State private var deleting: Meeting?

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model, deleting: $deleting, search: search).navigationSplitViewColumnWidth(min: 210, ideal: 250, max: 360)
        } detail: {
            if let preview {
                preview
            } else if let meeting = model.meeting(model.selection) {
                MeetingView(model: model, meeting: meeting).id(meeting.id)
            } else if model.meetings.isEmpty {
                EmptyLibrary(model: model)
            } else {
                Home(model: model)
            }
        }
        .id(model.settings.appLanguage)
        .tint(Ink.fill)
        .dropDestination(for: URL.self) { urls, _ in model.importFiles(urls) }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                ImportProgress(model: model)
                JoinProgress(model: model)
            }
        }
        .sheet(item: preview == nil ? $model.joinSheet : .constant(nil)) { JoinSheetView(model: model, sheet: $0) }
        .sheet(isPresented: preview == nil ? $model.showsSetup : .constant(false)) { SetupSheet(model: model) }
        .clearToolbar()
        .background(ClearTitlebar())
        .alert("Quorum", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button(tr("Close")) {}
        } message: { Text(model.alert ?? "") }
        .alert(tr("Send this meeting?"), isPresented: Binding(get: { model.linkRequest != nil }, set: { if !$0 { model.linkRequest = nil } }), presenting: model.linkRequest) { request in
            Button(tr("Send")) { model.follow(request) }
            Button(tr("Don't send"), role: .cancel) {}
        } message: { request in
            Text(tr("A link wants to send “\(model.meeting(request.id)?.title ?? "")” to \(request.services.joined(separator: ", ")). You did not switch that on in Settings."))
        }
        .confirmationDialog(tr("Delete “\(deleting?.title ?? "")”?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(tr("Delete meeting"), role: .destructive) { deleting.map { model.delete($0.id) } }
        } message: { Text(tr("The audio, transcripts and minutes move to the Trash.")) }
        // Somebody who does not see the red dot hears that it is on, and that it went off.
        .onChange(of: model.isRecording) {
            AccessibilityNotification.Announcement(model.isRecording ? tr("Recording started") : tr("Recording stopped")).post()
        }
    }
}

/// The columns go up to the top of the window, without a band or a line of the bar over them.
private struct ClearTitlebar: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { Marker() }
    func updateNSView(_: NSView, context _: Context) {}

    private final class Marker: NSView {
        override func viewWillMove(toWindow new: NSWindow?) {
            super.viewWillMove(toWindow: new)
            guard let new else { return }
            // Before macOS 26 nothing fades below the bar, so there it keeps its ground.
            if #available(macOS 26, *) { new.titlebarAppearsTransparent = true }
            new.titlebarSeparatorStyle = .none
        }
    }
}
