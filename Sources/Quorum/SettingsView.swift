import QuorumCore
import SwiftUI

/// Five pages, each with what most people need first. What only experts look for is one click deeper on the same page.
struct SettingsView: View {
    enum Page: Hashable { case general, minutes, people, keywords, share }
    @Bindable var model: AppModel

    var body: some View {
        TabView(selection: $model.settingsPage) {
            GeneralSettings(model: model).tabItem { Label(tr("General"), systemImage: "gearshape") }.tag(Page.general)
            MinutesSettings(model: model).tabItem { Label(tr("Minutes"), systemImage: "doc.text") }.tag(Page.minutes)
            PeopleSettings(model: model).tabItem { Label(tr("Voices"), systemImage: "person.wave.2") }.tag(Page.people)
            KeywordSettings(model: model).tabItem { Label(tr("Keywords"), systemImage: "character.book.closed") }.tag(Page.keywords)
            ShareSettings(model: model).tabItem { Label(tr("Share"), systemImage: "square.and.arrow.up") }.tag(Page.share)
        }
        .id(model.settings.appLanguage)
        .tint(Ink.fill)
        .frame(width: 660, height: 680)
    }
}

/// Follow macOS, or one of the languages the app has texts for.
struct LanguagePicker: View {
    @Bindable var model: AppModel
    var body: some View {
        Picker(tr("Language of Quorum"), selection: $model.settings.appLanguage) {
            Text(tr("Same as macOS")).tag("")
            Divider()
            ForEach(L10n.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
        }
    }
}

/// What people speak in the meetings.
struct SpokenLanguages: View {
    @Bindable var model: AppModel

    var body: some View {
        let chosen = model.settings.languages
        LabeledContent {
            Menu(chosen.isEmpty ? tr("Any") : chosen.map { L10n.name(of: $0) }.joined(separator: ", ")) {
                ForEach(AppSettings.spokenLanguages.sorted { L10n.name(of: $0) < L10n.name(of: $1) }, id: \.self) { code in
                    Toggle(L10n.name(of: code), isOn: membership($model.settings.languages, code))
                }
            }.fixedSize()
        } label: {
            Text(tr("Languages in your meetings"))
            Text(tr("Fewer languages mean fewer mistakes."))
        }
        .help(tr("Everything people speak there."))
    }
}

/// Saves to the keychain on Enter, after a paste or when the field loses focus; never shows the saved value.
struct KeyField: View {
    let account: String
    var label = tr("API key")
    /// Where to get one, below the label.
    var source: (name: String, page: URL)?
    let model: AppModel
    var onChange: (Bool) -> Void = { _ in }
    @State private var value = ""
    @FocusState private var focused: Bool

    var body: some View {
        let saved = model.keys.has(account)
        LabeledContent {
            HStack {
                SecureField(label, text: $value, prompt: Text(saved ? tr("Saved in Keychain") : tr("Paste it here"))).labelsHidden()
                    .focused($focused).onSubmit(save).onChange(of: focused) { if !focused { save() } }
                    // Typing adds one character at a time. More at once is a paste, and people close the window right after it.
                    .onChange(of: value) { old, new in if new.count > old.count + 7 { save() } }
                if saved { Button(tr("Delete")) { store("") } }
            }
        } label: {
            // One view, because a form in columns would put two beside each other.
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                if let source, !saved { Link(tr("Get a key from \(source.name)"), destination: source.page).font(.small).underline().foregroundStyle(.primary) }
            }
        }
        .onDisappear(perform: save)
    }

    private func save() {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { store(text) }
    }

    private func store(_ text: String) {
        do {
            try Keychain.set(text, for: account)
            model.settings.keyChanged(account, saved: !text.isEmpty)
            value = ""
            onChange(!text.isEmpty)
        } catch { model.alert = error.localizedDescription }
    }
}

func membership(_ list: Binding<[String]>, _ id: String) -> Binding<Bool> {
    Binding { list.wrappedValue.contains(id) } set: { on in
        list.wrappedValue.removeAll { $0 == id }
        if on { list.wrappedValue.append(id) }
    }
}
