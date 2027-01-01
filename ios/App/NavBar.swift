import QuorumCore
import SwiftUI

/// The pages and the record button in one piece of glass under the thumb. Small, it shows only where one is; a tap lets it grow.
/// The record button stays where it is, so that a thumb finds it without looking.
struct NavBar: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var isSpoken
    @Bindable var place: Place
    @Namespace private var glass
    @FocusState private var writes: Bool

    /// Who cannot see the page has nothing to touch beside the bar, so there it stays open.
    private var isOpen: Bool { place.isOpen || isSpoken }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            HStack(spacing: 8) {
                if isOpen {
                    pill([.meetings, .tasks], "pages").frame(maxWidth: .infinity, alignment: .trailing)
                    RecordButton()
                    pill([.search, .settings], "more").frame(maxWidth: .infinity, alignment: .leading)
                } else if place.page == .search {
                    pill([.search], "pages")
                    field
                    RecordButton()
                } else {
                    pill([place.page], "pages").frame(maxWidth: .infinity, alignment: .trailing)
                    RecordButton()
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 4)
        // The bar does not grow with the words of the page. Who needs them large holds a symbol down.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.selection, trigger: place.page).sensoryFeedback(.impact(weight: .light), trigger: place.isOpen)
    }

    private func pill(_ pages: [Place.Page], _ id: String) -> some View {
        HStack(spacing: 2) { ForEach(pages, id: \.self, content: button) }
            .padding(4).glassEffect(.regular.interactive(), in: .capsule).glassEffectID(id, in: glass)
    }

    private func button(_ page: Place.Page) -> some View {
        let isHere = place.page == page
        return Button { choose(page) } label: {
            Image(systemName: page.symbol).font(.title3.weight(isHere ? .semibold : .regular)).symbolVariant(isHere && page == .settings ? .fill : .none)
                .foregroundStyle(isHere ? Ink.mine : .primary).frame(width: 52, height: 50)
                .background(isHere && isOpen ? Ink.chosen : .clear, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(page.title).accessibilityAddTraits(isHere ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(page.title, systemImage: page.symbol) }
    }

    private func choose(_ page: Place.Page) {
        withAnimation(Motion.isReduced ? nil : .bouncy(duration: 0.35)) {
            // Small, the one symbol opens the bar. The line for the search needs the room of the other pages.
            (place.isOpen, place.page) = (isOpen ? page != .search && page != place.page : true, page)
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField(tr("Names and what was said"), text: $place.search).focused($writes).submitLabel(.search).autocorrectionDisabled()
            if !place.search.isEmpty {
                Button(tr("Clear the search"), systemImage: "xmark.circle.fill") { place.search = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Ink.quiet)
                    .frame(width: 32, height: 44).contentShape(.rect)
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).frame(maxWidth: .infinity, minHeight: 58)
        // The field itself is only as high as its text.
        .contentShape(.capsule).onTapGesture { writes = true }
        .glassEffect(.regular.interactive(), in: .capsule).glassEffectID("more", in: glass)
    }
}

/// Starts a recording. While one runs it shows its time and sound, and opens its page.
struct RecordButton: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        Group {
            if let recording = model.recording {
                Button { model.showsRecording = true } label: {
                    HStack(spacing: 8) {
                        Levels(meter: recording.meter, last: 12, color: .white).frame(width: 30, height: 20)
                        Elapsed(meter: recording.meter).font(.headline)
                    }
                    .foregroundStyle(.white).padding(.horizontal, 18).frame(height: 58).background(Ink.recordFill, in: .capsule).contentShape(.capsule)
                }
                .accessibilityHint(tr("Opens the recording"))
            } else {
                Button(action: model.record) {
                    Image(systemName: "mic.fill").font(.title2.weight(.semibold)).foregroundStyle(.white).frame(width: 64, height: 58)
                        .background(Ink.recordFill, in: .capsule).contentShape(.capsule)
                }
                .accessibilityLabel(tr("Record meeting")).accessibilityShowsLargeContentViewer { Label(tr("Record meeting"), systemImage: "mic.fill") }
            }
        }
        .buttonStyle(.plain).dynamicTypeSize(...DynamicTypeSize.xLarge).sensoryFeedback(.impact(weight: .medium), trigger: model.showsRecording)
    }
}

extension View {
    /// The first view of a page: its last rows can be scrolled out from under the bar.
    func aboveNavBar() -> some View { contentMargins(.bottom, 84, for: .scrollContent).toolbarTitleDisplayMode(.inlineLarge) }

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
