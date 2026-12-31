import QuorumCore
import SwiftUI

/// The words Quorum listens for: what the user added, what it learned about them, and what it would add.
struct KeywordSettings: View {
    @Bindable var model: AppModel
    @State private var text = ""
    @FocusState private var adding: Bool

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(tr("Quorum learns your names and terms and how they are misheard, and writes them right in every transcript."))
                    Text(tr("Whisper and online AI get them before they transcribe. Cohere on this Mac takes no words, so Quorum puts them right afterwards."))
                        .font(.small).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $model.settings.addsWords) {
                    Text(tr("Add suggested words by itself"))
                    Text(tr("Without asking you. Each one stands in this list, and one you delete does not come back."))
                }
            }
            Section(tr("Keywords")) {
                LabeledContent {
                    HStack {
                        TextField(tr("Name or term"), text: $text, prompt: Text(tr("e.g. Airflow, dbt, Nguyễn Minh Khoa"))).labelsHidden().focused($adding).onSubmit(add)
                        Button(tr("Add"), action: add).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: { Text(tr("Name or term")) }
                SuggestedWords(model: model)
                ForEach($model.settings.keywords) { KeywordRow(model: model, keyword: $0) }
            }
        }
        .formStyle(.grouped)
        // Not in the first keyword, where the next key pressed would change it.
        .onAppear { adding = true }
    }

    private func add() {
        text.split(whereSeparator: { ",\n".contains($0) }).forEach { model.add(keyword: String($0)) }
        text = ""
    }
}

/// One keyword, and under it what the AI has written instead of it.
private struct KeywordRow: View {
    let model: AppModel
    @Binding var keyword: Keyword
    @State private var heard = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                TextField(tr("Name or term"), text: $keyword.text).labelsHidden().textFieldStyle(.plain).fontWeight(.medium).multilineTextAlignment(.leading)
                let meetings = model.suggestions.meetings(saying: keyword.text)
                if meetings > 0 { Text(tr("Meetings: \(meetings)")).font(.small).foregroundStyle(.secondary) }
                Button(tr("Delete"), systemImage: "trash") { withMotion { model.delete(keyword) } }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help(tr("Delete"))
            }
            Flow(spacing: 6) {
                ForEach(keyword.heard, id: \.self) { chip($0) }
                TextField(tr("Often misheard as"), text: $heard, prompt: Text(tr("Often misheard as")).foregroundStyle(.tertiary)).labelsHidden().textFieldStyle(.plain)
                    .font(.detail).multilineTextAlignment(.leading).frame(width: 150, height: 24).onSubmit(add)
            }
        }
        .padding(.vertical, 2)
    }

    private func chip(_ form: String) -> some View {
        HStack(spacing: 0) {
            Text(form).padding(.leading, 10).lineLimit(1)
            Button { withMotion { model.remove(heard: form, from: keyword) } } label: {
                Image(systemName: "xmark").font(.small).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(.rect)
            }
            .buttonStyle(.plain).help(tr("Not this word")).accessibilityLabel(tr("Remove \(form)"))
        }
        .font(.detail).background(.primary.opacity(0.06), in: .capsule)
    }

    private func add() {
        let form = heard.trimmingCharacters(in: .whitespaces)
        if !form.isEmpty { model.add(heard: form, to: keyword) }
        heard = ""
    }
}
