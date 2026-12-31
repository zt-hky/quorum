import QuorumCore
import SwiftUI

extension MinutesKind {
    var symbol: String {
        switch self {
        case .general: "doc.text"
        case .oneOnOne: "person.2"
        case .standup: "figure.stand"
        case .interview: "questionmark.bubble"
        case .lecture: "graduationcap"
        case .own: "text.quote"
        }
    }
}

/// The kind the minutes were written as and the AI that wrote them, in one quiet line. Another kind is one click, and the minutes
/// are written again.
struct KindMenu: View {
    let model: AppModel
    let meeting: Meeting
    let run: MinutesRun
    @Environment(\.openSettings) private var openSettings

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
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            if let writer {
                Menu {
                    Section(tr("Write the minutes again as")) {
                        ForEach(MinutesKind.allCases.filter { $0 != .own || !model.settings.minutesPrompt.isEmpty }, id: \.self) { other in
                            Toggle(isOn: Binding(get: { other == kind }, set: { _ in if other != kind { model.rewrite(meeting.id, as: other, by: writer) } })) {
                                Label(other.name, systemImage: other.symbol)
                            }
                        }
                    }
                    Button(tr("Edit my own prompt…")) {
                        if model.settings.minutesPrompt.isEmpty { model.settings.minutesKind = .own }
                        model.settingsPage = .minutes
                        openSettings()
                    }
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: (kind ?? .general).symbol).foregroundStyle(Ink.mine)
                        Text(kind?.name ?? tr("Kind of minutes"))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(.primary).frame(minHeight: 24).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().disabled(model.jobs[meeting.id] != nil)
                .accessibilityLabel(tr("Kind of minutes")).accessibilityValue(kind?.name ?? "")
            } else if let kind {
                Label(kind.name, systemImage: kind.symbol).labelGap(Space.xs)
            }
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.done).accessibilityHidden(true)
                Text(writtenBy).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.detail).foregroundStyle(Ink.quiet)
    }
}
