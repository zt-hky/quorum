import QuorumCore
import SwiftUI

/// Where minutes go, who may read them, and what leaves the Mac.
struct ShareSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            OutputList(model: model)
            SyncSection(model: model)
            MCPSettings()
            PrivacySection(model: model)
        }.formStyle(.grouped)
    }
}

/// The switch that keeps everything here, what is switched on to send, and what was sent so far.
struct PrivacySection: View {
    @Bindable var model: AppModel
    @State var showsLedger = false

    var body: some View {
        let ways = ways
        Section {
            Toggle(isOn: $model.settings.nothingLeaves) {
                Text(tr("Nothing leaves this Mac"))
                Text(tr("Blocks online AI, sign-ins and sending. Model downloads still work."))
            }
            .help(tr("Online AIs, sign-ins and every output that could reach another machine are refused, whatever is switched on elsewhere. Downloading models still works."))
            // With the switch on, its own name says so.
            if ways.isEmpty, !model.settings.nothingLeaves { Verdict(isGood: true, text: tr("Nothing of your meetings leaves this Mac.")) }
            ForEach(ways, id: \.self) { way in
                LabeledContent {
                    Text(way.isAuto ? tr("By itself") : tr("When you ask")).foregroundStyle(.secondary)
                } label: {
                    Label { Text(way.to) } icon: { Image(systemName: "arrow.up.forward").foregroundStyle(Ink.warning) }
                    Text(way.what)
                }
            }
            LedgerRows(model: model, isOpen: $showsLedger)
        } header: { Text(tr("What can leave this Mac")) } footer: {
            Text(tr("What a connected AI app reads is not listed."))
        }
    }

    private struct Way: Hashable { var to: String, what: String, isAuto: Bool }

    private var ways: [Way] {
        let s = model.settings, runs = s.autoProcess != .never
        if s.nothingLeaves { return [] }
        let speech = s.cloud.filter { !$0.isLocal && s.engines.contains($0.id) && model.isReady(engine: $0.id) }.map { Way(to: $0.name, what: tr("The audio, to become text"), isAuto: runs) }
        let writers = s.providers.filter { !$0.isLocal && s.writers.contains($0.id) && model.isReady(writer: $0) }.map { Way(to: $0.name, what: tr("The transcript, to write minutes"), isAuto: runs) }
        let outputs = s.outputs.filter { $0.isOn && $0.mayLeaveThisMac }.map { o in
            Way(to: o.name, what: o.events.contains(.recorded) && o.request?.attachesAudio == true ? tr("The recording, then what you chose") : tr("The minutes and what you chose with them"),
                isAuto: o.isAuto)
        }
        let folder = model.sync.place.map { [Way(to: $0, what: tr("Meetings with their sound, to your other devices"), isAuto: true)] } ?? []
        return speech + writers + outputs + folder
    }
}

/// Every time something left: what, how much, where to, when and from which meeting. The newest first.
private struct LedgerRows: View {
    let model: AppModel
    @Binding var isOpen: Bool
    @State private var showsAll = false

    var body: some View {
        let entries = model.ledger.entries
        DisclosureGroup(isExpanded: $isOpen) {
            ForEach(entries.suffix(showsAll ? entries.count : 20).reversed()) { entry in
                LabeledContent {
                    Text(size(Int64(entry.bytes))).monospacedDigit().foregroundStyle(.secondary)
                } label: {
                    Text(tr("\(entry.content.title) to \(entry.place)"))
                    Text([entry.at.long, meeting(entry)].compactMap(\.self).joined(separator: " · "))
                }
                .textSelection(.enabled)
            }
            if !entries.isEmpty {
                HStack {
                    if entries.count > 20, !showsAll { Button(tr("Show all \(entries.count)")) { showsAll = true } }
                    Spacer()
                    Button(tr("Clear")) { Gate.shared.clearLedger() }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("What left this Mac"))
                Text(entries.last.map { tr("Last on \($0.at.long)") } ?? tr("Nothing so far")).font(.small).foregroundStyle(.secondary)
            }
        }
    }

    private func meeting(_ entry: Ledger.Entry) -> String? {
        guard ![.signIn, .lookup].contains(entry.content) else { return nil }
        // Tests in Settings send a made-up meeting, which has no name here.
        guard let id = entry.meeting else { return tr("a test with a made-up meeting") }
        return model.meeting(id)?.title ?? tr("a deleted meeting")
    }
}
