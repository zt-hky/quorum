import QuorumCore
import SwiftUI

/// The models that work on the phone, to fetch, choose and delete. Each says how much it gets wrong, so that one can be held against another.
struct ModelsPage: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let small = model.models.wanted(.live), chosen = model.strongSpeech ?? small
        List {
            Section {
                ForEach(model.speechModels) { one in
                    ModelRow(one: one, use: StrongSpeech.models[one.id] == nil ? tr("Live transcript, and the words while Quorum is not in front") : tr("The words after a recording, while Quorum is in front"),
                             isChosen: one == chosen) { model.settings.engines = [one.id] }
                }
            } header: { Text(tr("Speech to words")) } footer: { Text(tr("Fewer wrong words are better. Measured on a Mac with 240 clips of Vietnamese.")) }
            Section {
                ForEach(model.speakerModels) { ModelRow(one: $0, use: tr("Who speaks when, up to 8 people"), isChosen: $0 == model.models.serving(.speakers)) }
            } header: { Text(tr("Telling speakers apart")) } footer: {
                Text(tr("The share of the time given to the wrong person, or to nobody. Less is better. Measured by the makers with 16 meetings in English."))
            }
            Section {} footer: { Text(tr("They work without the internet. Swipe to delete one.")) }
        }
        .navigationTitle(tr("Models on this iPhone"))
    }
}

private struct ModelRow: View {
    @Environment(PhoneModel.self) private var model
    let one: LocalModel, use: String, isChosen: Bool
    /// Nil where there is nothing to choose between.
    var choose: (() -> Void)?

    var body: some View {
        let store = model.models, status = store.status[one.id] ?? .missing
        HStack(spacing: 12) {
            AITile(id: one.id)
            VStack(alignment: .leading, spacing: 3) {
                Text(one.name).font(.body.weight(.medium))
                Text([one.score, one.bytes.formatted(.byteCount(style: .file).locale(L10n.locale))].compactMap(\.self).joined(separator: " · ")).font(.subheadline)
                Text(use).font(.footnote).foregroundStyle(Ink.quiet)
                if let trouble = trouble(status) { Label(trouble, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Ink.warning) } else if store.isProving(one) {
                    Text(tr("Being prepared for this iPhone…")).font(.footnote).foregroundStyle(Ink.quiet)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            button(status)
        }
        .padding(.vertical, 4)
        // Without the role for deleting, for which iOS takes the row away: it stays, to fetch the model again.
        .swipeActions(allowsFullSwipe: false) { if status == .ready { Button(tr("Delete")) { withMotion { store.delete(one) } }.tint(Ink.recordFill) } }
    }

    @ViewBuilder private func button(_ status: ModelStore.Status) -> some View {
        switch status {
        case .missing, .failed:
            act(tr("Download \(one.name)"), "arrow.down.circle", Ink.mine) {
                choose?()
                withMotion { model.models.download(one) }
            }
            // Fetching it again would not make this chip get it right.
            .disabled(model.models.verdict(one) == false)
        case .downloading(let done):
            Button { withMotion { model.models.cancel(one) } } label: {
                ZStack {
                    Circle().stroke(Ink.mine.opacity(0.2), lineWidth: 3)
                    Circle().trim(from: 0, to: done).stroke(Ink.mine, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: "stop.fill").font(.system(size: 9)).foregroundStyle(Ink.mine)
                }
                .frame(width: 26, height: 26).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless).accessibilityLabel(tr("Cancel")).accessibilityValue(done.formatted(.percent.precision(.fractionLength(0))))
        case .ready:
            if let choose { act(tr("Use \(one.name)"), isChosen ? "checkmark.circle.fill" : "circle", isChosen ? Ink.mine : Ink.quiet, choose).accessibilityAddTraits(isChosen ? .isSelected : []) } else {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(isChosen ? Ink.mine : Ink.quiet).frame(width: 44, height: 44)
                    .accessibilityLabel(tr("Downloaded"))
            }
        }
    }

    private func act(_ title: String, _ symbol: String, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: act).labelStyle(.iconOnly).font(.title2).foregroundStyle(color).frame(width: 44, height: 44).contentShape(.rect).buttonStyle(.borderless)
    }

    private func trouble(_ status: ModelStore.Status) -> String? {
        if case .failed(let why) = status { return why }
        if model.models.verdict(one) == false { return tr("This iPhone gets it wrong, so another model does its work.") }
        return model.models.isBroken(one) ? tr("It did not load. Quorum tries again at its next start.") : nil
    }
}
