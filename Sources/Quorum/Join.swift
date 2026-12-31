import AppKit
import QuorumCore
import SwiftUI
import UniformTypeIdentifiers

/// The user's last word before recordings are joined.
struct JoinRequest: Equatable {
    var ids: [String]
    /// The meeting the others are added to; nil for a merge.
    var into: String?
    /// Asked by the app about a continuation it did not join.
    var isOffer = false
}

enum JoinSheet: Identifiable, Equatable {
    /// Which meetings to merge with this one.
    case pick(String)
    case confirm(JoinRequest)

    var id: String {
        switch self {
        case .pick(let id): "pick \(id)"
        case .confirm(let request): "confirm \(request.ids.joined(separator: " "))"
        }
    }
}

extension AppModel {
    /// Sound or video that becomes the end of a meeting.
    func chooseAudio(for id: String) {
        guard let meeting = meeting(id) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = true
        panel.message = tr("The sound is added to the end of “\(meeting.title)”. The recording as it is now moves to the Trash.")
        panel.prompt = tr("Add")
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task {
            var parts: [String] = []
            for url in urls {
                importing.insert(url)
                do {
                    var part = try await library.importRecording(url)
                    // Kept with it, so that it is offered again should the app close before the two are joined.
                    part.continues = id
                    try library.save(part)
                    add(part)
                    parts.append(part.id)
                } catch { alert = tr("“\(url.lastPathComponent)” could not be imported: \(error.localizedDescription)") }
                importing.remove(url)
            }
            if !parts.isEmpty { add(parts, to: id) }
        }
    }
}

/// What can be added to one meeting: in its context menu, the File menu and the toolbar.
struct AddToMeetingItems: View {
    let model: AppModel
    let meeting: Meeting?

    var body: some View {
        let isBusy = meeting.map { model.isBusy($0.id) } ?? true
        // The new part waits for work that runs on the meeting.
        Button(tr("Continue recording"), systemImage: "record.circle") { meeting.map { model.startRecording(continuing: $0.id) } }
            .disabled(meeting == nil || model.isRecording)
        Button(tr("Add an audio file…"), systemImage: "waveform.badge.plus") { meeting.map { model.chooseAudio(for: $0.id) } }
            .disabled(isBusy)
        Button(tr("Merge with…"), systemImage: "arrow.triangle.merge") { meeting.map { model.joinSheet = .pick($0.id) } }
            .disabled(isBusy || model.meetings.count < 2)
    }
}

struct AddToMeetingMenu: View {
    let model: AppModel
    let meeting: Meeting

    var body: some View {
        Menu {
            AddToMeetingItems(model: model, meeting: meeting)
        } label: {
            Label(tr("Add to recording"), systemImage: "waveform.badge.plus")
        }
        .help(tr("Record more, add an audio file, or merge with other recordings"))
    }
}

struct MergePickedButton: View {
    let model: AppModel
    let ids: Set<String>

    var body: some View {
        Button(tr("Merge \(ids.count) recordings…"), systemImage: "arrow.triangle.merge") { model.joinSheet = .confirm(JoinRequest(ids: Array(ids))) }
            .disabled(ids.contains(where: model.isBusy))
    }
}

struct JoinSheetView: View {
    let model: AppModel
    let sheet: JoinSheet

    var body: some View {
        switch sheet {
        case .pick(let id): PickRecordings(model: model, first: id)
        case .confirm(let request): ConfirmJoin(model: model, request: request)
        }
    }
}

/// The other meetings, to choose which to merge with one.
private struct PickRecordings: View {
    let model: AppModel
    let first: String
    @State private var search = ""
    @State private var picked: Set<String> = []

    var body: some View {
        let others = model.meetings.filter { $0.id != first && !model.isBusy($0.id) }
        let shown = search.isEmpty ? others : others.filter { $0.title.localizedStandardContains(search) }
        VStack(alignment: .leading, spacing: Space.m) {
            Text(tr("Merge with “\(model.meeting(first)?.title ?? "")”")).font(.strong).lineLimit(2).accessibilityAddTraits(.isHeader)
            TextField(tr("Search"), text: $search).textFieldStyle(.roundedBorder)
            List(shown) { meeting in
                Toggle(isOn: Binding(get: { picked.contains(meeting.id) }, set: { on in
                    if on { picked.insert(meeting.id) } else { picked.remove(meeting.id) }
                })) {
                    JoinRow(meeting: meeting)
                }
                .toggleStyle(.checkbox)
            }
            .frame(height: 260)
            HStack {
                Spacer()
                Button(tr("Cancel"), role: .cancel) { model.joinSheet = nil }.keyboardShortcut(.cancelAction)
                Button(tr("Continue")) { model.joinSheet = .confirm(JoinRequest(ids: [first] + picked)) }
                    .keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
            }
        }
        .padding(Space.xl).frame(width: 420)
    }
}

/// Says in which order, how long it becomes, and what happens to the originals.
private struct ConfirmJoin: View {
    let model: AppModel
    let request: JoinRequest

    var body: some View {
        let parts = Library.joinOrder(request.ids.compactMap(model.meeting), into: request.into)
        VStack(alignment: .leading, spacing: Space.m) {
            Text(title(parts)).font(.strong).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { n, meeting in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text("\(n + 1).").monospacedDigit().foregroundStyle(Ink.quiet)
                        JoinRow(meeting: meeting)
                    }
                }
            }
            Text(tr("In this order, \(length(inWords: parts.reduce(0) { $0 + $1.duration })) in total. The originals move to the Trash."))
                .font(.detail).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(request.isOffer ? tr("Keep separate") : tr("Cancel"), role: .cancel) {
                    model.joinSheet = nil
                    if request.isOffer { model.keepSeparate(request) }
                }
                .keyboardShortcut(.cancelAction)
                Button(request.isOffer ? tr("Join") : tr("Merge")) {
                    model.joinSheet = nil
                    model.join(request.ids, into: request.into)
                }
                .keyboardShortcut(.defaultAction).disabled(parts.count < 2)
            }
        }
        .padding(Space.xl).frame(width: 420)
    }

    private func title(_ parts: [Meeting]) -> String {
        request.isOffer ? tr("Join the new part to “\(parts.first?.title ?? "")”?") : tr("Merge \(parts.count) recordings?")
    }
}

private struct JoinRow: View {
    let meeting: Meeting

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(meeting.title).lineLimit(1)
            Text("\(meeting.startedAt.long) · \(length(inWords: meeting.duration))").font(.small).foregroundStyle(Ink.quiet)
        }
    }
}

/// Over the window while recordings are joined.
struct JoinProgress: View {
    let model: AppModel

    var body: some View {
        if let joining = model.joining {
            HStack(spacing: 10) {
                ProgressView(value: joining.fraction).progressViewStyle(.circular).controlSize(.small)
                Text(tr("Joining \(joining.ids.count) recordings")).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Button(tr("Cancel")) { model.cancelJoin() }.buttonStyle(TextButton())
            }
            .padding(.horizontal, 18).frame(height: 40).glass(in: .capsule).padding(12)
        }
    }
}
