import QuorumCore
import SwiftUI

/// The kind or prompt the minutes were written after and the AI that wrote them, in one quiet line. Another one is one click, and the
/// minutes are written again.
struct KindMenu: View {
    let model: AppModel
    let meeting: Meeting
    let run: MinutesRun
    @Environment(\.openSettings) private var openSettings
    @State private var asking = false

    /// The AI that wrote these minutes, or the one of the settings when that one is gone.
    private var writer: String? {
        let ready = model.settings.providers.filter(model.isReady(writer:))
        return (ready.first { $0.id == run.providerID } ?? ready.first { model.settings.writers.contains($0.id) })?.id
    }

    private var writtenBy: String {
        switch model.settings.providers.first(where: { $0.id == run.providerID })?.isLocal {
        case true?: tr("Written by \(run.name) on this Mac")
        case false?: tr("Written by \(run.name), online")
        case nil: tr("Written by \(run.name)")
        }
    }

    var body: some View {
        // Minutes of version 0.2 have no kind.
        let kind = run.minutes.kind
        let name = run.minutes.prompt ?? kind?.name
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            if let writer {
                Menu {
                    Section(tr("Write the minutes again as")) {
                        ForEach(MinutesKind.guessed, id: \.self) { other in
                            item(.kind(other), isOn: other == kind, by: writer)
                        }
                    }
                    let prompts = model.settings.prompts(for: meeting)
                    if !prompts.isEmpty {
                        Section(tr("Saved prompts")) {
                            ForEach(prompts) { item(.prompt($0), isOn: kind == .own && $0.title == run.minutes.prompt, by: writer) }
                        }
                    }
                    Divider()
                    Button(tr("Prompt for this meeting…")) { asking = true }
                    Button(tr("Manage prompts…")) {
                        model.settingsPage = .minutes
                        openSettings()
                    }
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: (kind ?? .general).symbol).foregroundStyle(Ink.mine)
                        // The menu is as wide as its words; a long name must not push the rest of the line away.
                        Text(name.map { $0.count > 40 ? "\($0.prefix(39))…" : $0 } ?? tr("Kind of minutes"))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(.primary).frame(minHeight: 24).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(model.jobs[meeting.id] != nil)
                .accessibilityLabel(tr("Kind of minutes")).accessibilityValue(name ?? "")
                .popover(isPresented: $asking, arrowEdge: .bottom) {
                    MeetingPromptForm(model: model, meeting: meeting, writer: writer) { asking = false }
                }
            } else if let kind, let name {
                Label(name, systemImage: kind.symbol).labelGap(Space.xs)
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.done).accessibilityHidden(true)
                Text(writtenBy).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.detail).foregroundStyle(Ink.quiet)
    }

    private func item(_ choice: MinutesChoice, isOn: Bool, by writer: String) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in if !isOn { model.rewrite(meeting.id, as: choice, by: writer) } })) {
            Label(choice.name, systemImage: choice.symbol)
        }
    }
}
