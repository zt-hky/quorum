import QuorumCore
import SwiftUI

/// The four pages with the record button in the middle, on every page but that of a meeting. Nothing in it ever changes its place: while the page is being used the whole bar is
/// drawn smaller, and a tap on it makes it large again and does what the tapped symbol says.
struct NavBar: View {
    let place: Place

    var body: some View {
        HStack(spacing: 0) {
            button(.meetings)
            button(.tasks)
            RecordButton { place.grow() }.padding(.horizontal, 6)
            button(.search)
            button(.settings)
        }
        .padding(.horizontal, 6).padding(.vertical, 5).frame(maxWidth: 400).glassEffect(.regular.interactive(), in: .capsule)
        .scaleEffect(place.isOpen ? 1 : 0.74, anchor: .bottom)
        .padding(.horizontal, 20).padding(.bottom, 2)
        // The bar does not grow with the words of the page. Who needs them large holds a symbol down.
        .dynamicTypeSize(...DynamicTypeSize.xLarge).sensoryFeedback(.selection, trigger: place.page)
    }

    private func button(_ page: Place.Page) -> some View {
        let isHere = place.page == page
        return Button { place.choose(page) } label: {
            Image(systemName: page.symbol).font(.title2.weight(isHere ? .semibold : .regular)).symbolVariant(isHere && page == .settings ? .fill : .none)
                .foregroundStyle(isHere ? Ink.mine : .primary).frame(maxWidth: .infinity, minHeight: 54)
                .background(isHere ? Ink.chosen : .clear, in: .capsule).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(page.title).accessibilityAddTraits(isHere ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(page.title, systemImage: page.symbol) }
    }
}

/// Starts a recording. While one runs it shows its time and sound in the same room, and opens its page.
struct RecordButton: View {
    @Environment(PhoneModel.self) private var model
    var touched: () -> Void = {}

    var body: some View {
        Button {
            touched()
            if model.recording == nil { model.record() } else { model.showsRecording = true }
        } label: {
            Group {
                if let recording = model.recording {
                    VStack(spacing: 2) {
                        Levels(meter: recording.meter, last: 12, color: .white).frame(width: 34, height: 18)
                        Elapsed(meter: recording.meter).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                } else { Image(systemName: "mic.fill").font(.title2.weight(.semibold)) }
            }
            .foregroundStyle(.white).frame(width: 72, height: 54).background(Ink.recordFill, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(model.recording == nil ? tr("Record meeting") : tr("Opens the recording"))
        .accessibilityShowsLargeContentViewer { Label(tr("Record meeting"), systemImage: "mic.fill") }
        .dynamicTypeSize(...DynamicTypeSize.xLarge).sensoryFeedback(.impact(weight: .medium), trigger: model.showsRecording)
    }
}

extension View {
    /// Tells of every touch and takes none away from what is touched.
    func onTouch(_ act: @escaping () -> Void) -> some View { gesture(Touch(act: act)) }
}

private struct Touch: UIGestureRecognizerRepresentable {
    let act: () -> Void

    final class Recognizer: UIGestureRecognizer {
        var act: () -> Void = {}

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            act()
            // So nothing waits for it.
            state = .failed
        }
    }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.cancelsTouchesInView = false
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: Recognizer, context: Context) { recognizer.act = act }
}
