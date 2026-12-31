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

/// The kind the minutes were written as. Another one is one click, and the minutes are written again.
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

    var body: some View {
        // Minutes of version 0.2 have no kind.
        let kind = run.minutes.kind
        if let writer {
            HStack(spacing: Space.s) {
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
                } label: { Label(kind?.name ?? tr("Kind of minutes"), systemImage: (kind ?? .general).symbol) }
                    .menuStyle(.button).buttonStyle(.borderless).fixedSize().padding(.leading, -4).disabled(model.jobs[meeting.id] != nil)
                    .accessibilityLabel(tr("Kind of minutes")).accessibilityValue(kind?.name ?? "")
                if kind != nil, meeting.kind == nil, model.settings.minutesKind == nil {
                    Text(tr("chosen by the AI"))
                }
            }
            .font(.detail).foregroundStyle(Ink.quiet)
        } else if let kind {
            Label(kind.name, systemImage: kind.symbol).font(.detail).foregroundStyle(Ink.quiet)
        }
    }
}
