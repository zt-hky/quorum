import QuorumCore
import SwiftUI

/// The speech models that are on the phone.
struct ModelsPage: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        Form {
            if !model.hasModels { ModelCard().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            if StrongSpeech.fits(ProcessInfo.processInfo.physicalMemory) { StrongModelRow() }
            // All that take up room, also when another one is missing.
            let here = LocalModel.all.filter { $0.id != StrongSpeech.model && model.models.isReady($0.id) }
            if !here.isEmpty {
                Section {
                    ForEach(here) { one in
                        LabeledContent { Text(one.bytes.formatted(.byteCount(style: .file).locale(L10n.locale))) } label: {
                            HStack(spacing: 12) {
                                AITile(id: one.id)
                                Text(one.name)
                            }
                        }
                        .swipeActions(allowsFullSwipe: false) { Button(tr("Delete"), role: .destructive) { model.models.delete(one) } }
                    }
                } footer: { Text(tr("They turn speech into words and tell speakers apart without the internet. Swipe to delete one.")) }
            }
        }
        .navigationTitle(tr("Models on this iPhone"))
    }
}

/// The stronger model for the words after a recording: off until the user switches it on, which fetches it.
private struct StrongModelRow: View {
    @Environment(PhoneModel.self) private var model
    @State private var asksDelete = false

    var body: some View {
        let one = LocalModel.with(StrongSpeech.model), status = model.models.status[one.id] ?? .missing
        let isOn = switch status {
        case .ready, .downloading: true
        case .missing, .failed: false
        }
        let isWrong = model.models.verdict(one) == false
        Section {
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                withMotion {
                    if on { model.models.download(one) } else if status == .ready { asksDelete = true } else { model.models.cancel(one) }
                }
            })) {
                HStack(spacing: 12) {
                    AITile(id: one.id)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Fewer wrong words"))
                        Text(one.bytes.formatted(.byteCount(style: .file).locale(L10n.locale))).font(.subheadline).foregroundStyle(Ink.quiet)
                    }
                }
            }
            // Fetching again would not make this chip get it right.
            .disabled(isWrong && !isOn)
            .confirmationDialog(tr("Delete the stronger model?"), isPresented: $asksDelete, titleVisibility: .visible) {
                Button(tr("Delete"), role: .destructive) { withMotion { model.models.delete(one) } }
            }
            if case .downloading(let done) = status {
                HStack {
                    ProgressView(value: done)
                    Text(done.formatted(.percent.precision(.fractionLength(0)))).font(.subheadline).monospacedDigit().foregroundStyle(Ink.quiet)
                    Button(tr("Cancel")) { withMotion { model.models.cancel(one) } }.buttonStyle(.borderless)
                }
            }
            if case .failed(let why) = status { trouble(why) }
            if isWrong {
                trouble(tr("This iPhone gets it wrong, so the small model writes."))
            } else if model.models.isBroken(one) {
                trouble(tr("It did not load. Quorum tries again at its next start."))
            } else if model.models.isProving(one) {
                Text(tr("Being prepared for this iPhone…")).font(.subheadline).foregroundStyle(Ink.quiet)
            }
        } footer: { Text(tr("Writes the words after a recording, while Quorum is in front.")) }
    }

    private func trouble(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.quiet)
    }
}
