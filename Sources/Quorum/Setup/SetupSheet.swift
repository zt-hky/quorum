import QuorumCore
import SwiftUI

/// The first run: hear both sides, fetch the models, say how calls are noticed. Every step can be skipped, and Settings opens it again.
struct SetupSheet: View {
    enum Step: Int, CaseIterable { case sound, models, calls }

    let model: AppModel
    @State var step = Step.sound
    @State var check = SoundCheck()
    @State var online = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 20)
            ScrollView {
                Group {
                    switch step {
                    case .sound: SoundStep(model: model, check: check)
                    case .models: ModelStep(model: model, online: $online)
                    case .calls: CallStep(model: model)
                    }
                }
                .padding(.horizontal, 32).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            footer.padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 600, height: 560)
        .id(model.settings.appLanguage)
        .tint(Ink.fill)
        .interactiveDismissDisabled()
        .background(QuitsAnyway())
        .onDisappear(perform: check.close)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s.rawValue <= step.rawValue ? AnyShapeStyle(Ink.fill) : AnyShapeStyle(.quaternary)).frame(width: s == step ? 22 : 8, height: 6)
                }
                Text(tr("Step \(step.rawValue + 1) of \(Step.allCases.count)")).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 6)
                Spacer()
                if step == .sound { LanguagePicker(model: model).fixedSize().controlSize(.small).foregroundStyle(.secondary) }
            }
            .frame(height: 24)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader).padding(.top, 6)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var writesHere: Bool { model.settings.writer?.isLocal != false }

    private var title: String {
        switch step {
        case .sound: tr("Can Quorum hear you and the others?")
        case .models: writesHere ? tr("Minutes, written on this Mac") : tr("Minutes, written online")
        case .calls: tr("When you are in a call")
        }
    }

    private var text: String {
        switch step {
        case .sound: tr("macOS asks twice: for the microphone and for the sound of this Mac. Apart from this check, Quorum listens only while you record.")
        case .models: writesHere ? tr("Quorum needs its models once. After that it works without the internet, and nothing of your meetings leaves this Mac.")
            : tr("Speech still becomes text on this Mac. Only the text goes to the service you choose, each time minutes are written.")
        case .calls: tr("Quorum can notice a call and offer to record it. It hears nothing before you say so.")
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step == .sound {
                Button(tr("Set up later"), action: close).keyboardShortcut(.cancelAction)
            } else {
                Button(tr("Back")) { go(-1) }
            }
            Spacer()
            switch step {
            case .sound:
                if check.isPassed {
                    Button(tr("Continue")) { go(1) }.main()
                } else {
                    Button(tr("Skip")) { go(1) }
                    if [.idle, .asking].contains(check.state) { Button(tr("Start the check"), action: check.start).main().disabled(model.isRecording || check.state == .asking) }
                }
            case .models:
                let setup = model.setup
                if setup.isComplete || setup.isRunning {
                    Button(tr("Continue")) { go(1) }.main()
                } else {
                    Button(tr("Skip")) { go(1) }
                    Button(tr("Download \(size(setup.bytesLeft))"), action: setup.start).main().disabled(setup.tooLittleSpace != nil)
                }
            case .calls: Button(tr("Start using Quorum"), action: close).main()
            }
        }
        .controlSize(.large)
    }

    /// Only this ends the first run. macOS may ask to quit and reopen Quorum for a permission, and then the set-up must still be there.
    private func close() {
        model.settings.welcomed = true
        dismiss()
    }

    private func go(_ way: Int) {
        check.finish()
        step = Step(rawValue: step.rawValue + way) ?? step
    }
}

/// A sheet normally keeps its app from quitting, and with it the Mac from shutting down.
private struct QuitsAnyway: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() { window?.preventsApplicationTerminationWhenModal = false }
    }
    func makeNSView(context _: Context) -> Probe { Probe() }
    func updateNSView(_: Probe, context _: Context) {}
}

func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(L10n.locale)) }

private extension View {
    func main() -> some View { buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
}

/// A group of rows on a quiet ground, like a section of Settings.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: .rect(cornerRadius: 12))
    }
}

/// Said in words and with a sign, so that it does not rest on colour.
struct Verdict: View {
    let isGood: Bool
    let text: String
    var body: some View {
        Label(text, systemImage: isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(isGood ? AnyShapeStyle(Ink.done) : AnyShapeStyle(Ink.warning)).labelGap(5)
    }
}

// MARK: - 1 Sound

private struct SoundStep: View {
    let model: AppModel
    let check: SoundCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel {
                side(tr("You"), "mic.fill", Ink.mine, check.live.mic, isHeard: check.mine.isHeard, hint: tr("Say a few words"))
                Divider().padding(.leading, 52)
                side(tr("Others"), "speaker.wave.2.fill", Ink.theirs, check.live.system, isHeard: check.others.isHeard, hint: check.isDeaf ? tr("Not heard") : "")
            }
            notes.font(.callout)
        }
        .onChange(of: check.isPassed) {
            if check.isPassed { AccessibilityNotification.Announcement(tr("Both sides are heard")).post() }
        }
    }

    private func side(_ name: String, _ symbol: String, _ color: Color, _ levels: [Float], isHeard: Bool, hint: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(color).frame(width: 24).accessibilityHidden(true)
            Text(name).fontWeight(.semibold).frame(width: 84, alignment: .leading)
            Meter(levels: levels, color: color).frame(height: 44)
            Group {
                if isHeard { Verdict(isGood: true, text: tr("Heard")) } else if check.state == .running { Text(hint).foregroundStyle(.secondary) } else { Text(verbatim: "") }
            }
            .font(.callout).frame(width: 128, alignment: .trailing).multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var notes: some View {
        switch check.state {
        case .idle:
            if model.isRecording { Text(tr("A recording is running. Stop it before you check the sound.")).foregroundStyle(.secondary) } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array([tr("Answer “Allow” when macOS asks."), tr("Say a few words."), tr("Play the test sound, which stands for the others.")].enumerated()), id: \.offset) { i, line in
                        Label { Text(line) } icon: { Image(systemName: "\(i + 1).circle").foregroundStyle(.secondary) }
                    }
                }.padding(.leading, 14).padding(.top, 4)
            }
        case .asking: Text(tr("Answer the question of macOS with “Allow”.")).foregroundStyle(.secondary)
        case .running:
            HStack(spacing: 12) {
                Button(tr("Play the test sound"), systemImage: "play.fill", action: check.playSound).disabled(check.isPlaying || check.others.isHeard)
                if check.isPlaying { ProgressView().controlSize(.small) }
                Spacer()
                if check.isPassed { Button(tr("Stop and listen to it"), action: check.finish) }
            }
            if check.isMute {
                VStack(alignment: .leading, spacing: 8) {
                    Verdict(isGood: false, text: tr("Your microphone is silent"))
                    Text(tr("Is it switched off, or is another one meant? Choose the input under Sound.")).foregroundStyle(.secondary)
                    Button(tr("Open Sound settings"), action: Permissions.openSoundInput)
                }
            }
            if check.isDeaf {
                VStack(alignment: .leading, spacing: 8) {
                    Verdict(isGood: false, text: tr("The sound of this Mac does not arrive"))
                    Text(tr("Turn Quorum on under System Audio Recording, then play the test sound again.")).foregroundStyle(.secondary)
                    Button(tr("Open System Settings"), action: Permissions.openSystemAudio)
                }
            }
        case .done:
            HStack(spacing: 12) {
                Button(check.player.isPlaying ? tr("Pause") : tr("Listen to the recording"), systemImage: check.player.isPlaying ? "pause.fill" : "play.fill") { check.player.toggle() }
                Button(tr("Check again"), action: check.start)
            }
            Text(tr("This recording is deleted when you close the window.")).foregroundStyle(.secondary)
        case .refused:
            VStack(alignment: .leading, spacing: 8) {
                Verdict(isGood: false, text: tr("Quorum has no access to the microphone"))
                Text(tr("Turn Quorum on under Microphone, then check again.")).foregroundStyle(.secondary)
                HStack {
                    Button(tr("Open System Settings"), action: Permissions.openMicrophone)
                    Button(tr("Check again"), action: check.start)
                }
            }
        case .failed(let why):
            VStack(alignment: .leading, spacing: 8) {
                Verdict(isGood: false, text: why)
                Button(tr("Check again"), action: check.start)
            }
        }
    }
}

/// The last seconds of one side.
private struct Meter: View {
    let levels: [Float]
    let color: Color
    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(max(levels.count, 1)), middle = size.height / 2
            for (i, level) in levels.enumerated() {
                let half = max(CGFloat(min(level, 1)) * middle, 1.25)
                let bar = Path(roundedRect: CGRect(x: CGFloat(i) * step, y: middle - half, width: max(step - 1.5, 1), height: half * 2), cornerRadius: 1.25)
                context.fill(bar, with: level < 0.06 ? .color(.primary.opacity(0.22)) : .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 2 Models

private struct ModelStep: View {
    let model: AppModel
    @Binding var online: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel {
                ModelParts(setup: model.setup).padding(14)
            }
            let writesHere = model.settings.writer?.isLocal != false
            if writesHere {
                QualityPicker(model: model)
                Divider().padding(.vertical, 2)
            }
            DisclosureGroup(isExpanded: $online) {
                VStack(alignment: .leading, spacing: 10) {
                    Form { OnlineWriter(model: model) }.formStyle(.columns)
                    if !writesHere { Button(tr("Write on this Mac after all")) { model.settings.write(with: LLMProvider.local.id) } }
                }
                .padding(.top, 10)
            } label: { Text(tr("I would rather use an online AI with my own key")) }
        }
        .font(.callout)
        .onAppear { model.localAI.refresh() }
    }
}

/// What is downloaded, how far it is and what is left, in the set-up and in Settings.
struct ModelParts: View {
    let setup: ModelSetup

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(setup.parts) { part in
                HStack(spacing: 12) {
                    icon(part.state).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(part.title).fontWeight(.medium)
                        Text(verbatim: part.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if part.state == .loading {
                        ProgressView(value: Double(part.done), total: Double(max(part.bytes, 1))).frame(width: 110).accessibilityLabel(part.title)
                    }
                    Text(part.state == .loading ? tr("\(size(part.done)) of \(size(part.bytes))") : size(part.bytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                if case .failed(let why) = part.state { Text(why).font(.caption).foregroundStyle(Ink.warning).textSelection(.enabled).padding(.leading, 32) }
            }
            if let line { Text(line).foregroundStyle(.secondary) }
            if let free = setup.tooLittleSpace {
                Verdict(isGood: false, text: tr("Only \(size(free)) are free on this Mac. Make room for \(size(setup.bytesLeft)) and some to spare."))
            }
        }
    }

    @ViewBuilder private func icon(_ state: ModelSetup.Part.State) -> some View {
        switch state {
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.done).accessibilityLabel(tr("Downloaded"))
        case .missing: Image(systemName: "arrow.down.circle").foregroundStyle(.secondary).accessibilityLabel(tr("Not downloaded yet"))
        case .loading: Image(systemName: "arrow.down.circle.fill").foregroundStyle(Ink.fill).accessibilityLabel(tr("Downloading"))
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.warning).accessibilityLabel(tr("Something went wrong"))
        }
    }

    private var line: String? {
        if setup.isComplete { return tr("Everything is on this Mac.") }
        guard setup.isRunning else { return nil }
        guard let left = setup.secondsLeft else { return tr("You can go on or close this window; the download continues.") }
        return tr("About \(length(inWords: max(left, 60))) left. You can go on or close this window; the download continues.")
    }
}

/// Quality in one word, and what it means here in one sentence.
struct QualityPicker: View {
    let model: AppModel

    var body: some View {
        let choice = Binding(get: { quality }, set: { model.setup.choose($0) })
        VStack(alignment: .leading, spacing: 8) {
            Picker(tr("Quality"), selection: choice) {
                ForEach(levels + (quality == .own ? [.own] : []), id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(promise).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var levels: [Quality] { ModelChoice.levels(on: model.mac, having: model.models.downloaded) }

    /// "Best" from another Mac or an older version is "Balanced" here when it brings the same.
    private var quality: Quality { model.settings.quality == .best && !levels.contains(.best) ? .balanced : model.settings.quality }

    private var promise: String {
        if quality == .own { return tr("The models you picked under Advanced.") }
        let here = model.models.downloaded
        return ModelChoice(quality, on: model.mac, having: here).promise(for: quality, on: model.mac, having: here, writesHere: model.settings.writer?.isLocal != false)
    }
}

/// In the empty library, while something of the set-up is still open.
struct SetupReminder: View {
    let model: AppModel
    var body: some View {
        let setup = model.setup
        if setup.isRunning {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: Double(setup.parts.reduce(0) { $0 + $1.done }), total: Double(max(setup.parts.reduce(0) { $0 + $1.bytes }, 1))).frame(width: 220)
                Text(setup.secondsLeft.map { tr("Downloading the models, about \(length(inWords: max($0, 60))) left") } ?? tr("Downloading the models")).font(.callout).foregroundStyle(.secondary)
            }
        } else if !setup.isComplete {
            Button(tr("Finish setting up…")) { model.showsSetup = true }
        }
    }
}

// MARK: - 3 Calls

private struct CallStep: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Form {
                CallSwitches(model: model)
                ExtensionRows(model: model)
                SpokenLanguages(model: model)
            }
            .formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).padding(-20)
            Text(tr("You can also start any time with \(model.settings.shortcut.label), also for a meeting in a room. Ask the others before you record them.")).font(.callout).foregroundStyle(.secondary)
        }
    }
}
