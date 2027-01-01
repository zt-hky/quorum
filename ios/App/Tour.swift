import AVFoundation
import QuorumCore
import SwiftUI

/// What opens at the first start, and again from Settings: one idea on a page, and one large button under the thumb. The pages pass over one
/// drawing that changes with them.
struct Tour: View {
    enum Page: Int, CaseIterable { case meet, record, words, writer, review, everywhere, ready }

    /// What a button of the page does.
    private struct Deed {
        let title: String
        let act: () -> Void

        init(_ title: String, _ act: @escaping () -> Void) {
            self.title = title
            self.act = act
        }
    }

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    private let openSample: (String) -> Void
    @State private var page: Page
    @State private var film: Film
    /// The pages only move to one that is new to them, so the first one is named once they are there.
    @State private var isPlaced = false
    /// How often the star of the drawing was tapped.
    @State private var stars = 0
    /// The settings opened from here, over the tour: it goes on where it was.
    @State private var settings: SettingsView.Page?
    @State private var microphone = AVAudioApplication.shared.recordPermission
    /// Why the sample meeting could not be made.
    @State private var problem: String?
    /// Where the user goes from here; done once the tour is gone, which would be in the way of what opens.
    @State private var next: (() -> Void)?

    init(openSample: @escaping (String) -> Void) {
        self.openSample = openSample
        #if DEBUG
            let first = Self.first
        #else
            let first = Page.meet
        #endif
        (_page, _film) = (State(initialValue: first), State(initialValue: Film(first)))
    }

    #if DEBUG
        /// The page the pictures begin with.
        static var first = Page.meet
    #endif

    /// Neither finished nor skipped yet.
    static var isDue: Bool { !UserDefaults.quorum.bool(forKey: "toured") }

    var body: some View {
        VStack(spacing: 0) {
            top
            GeometryReader { area in
                // Very large words need the room of the drawing.
                let stage = textSize.isAccessibilitySize ? 0 : min(area.size.height * 0.64, 420)
                ZStack(alignment: .top) {
                    if stage > 0 { TourStage(film: film).frame(height: stage) }
                    pages(area.size, stage: stage)
                }
            }
            dots
            buttons
        }
        .background(alignment: .top) { TourLight(film: film).containerRelativeFrame(.vertical) { height, _ in height * 0.75 }.ignoresSafeArea() }
        .background(Color(uiColor: .systemBackground)).tint(Ink.mine)
        .sheet(item: $settings) { SettingsSheet(page: $0) }
        // The user may have been to the Settings of the iPhone.
        .onChange(of: phase) { microphone = AVAudioApplication.shared.recordPermission }
        .onChange(of: page) { AccessibilityNotification.ScreenChanged().post() }
        .onDisappear { next?() }
    }

    private var top: some View {
        HStack {
            if page != .meet {
                Button(tr("Back"), systemImage: "chevron.left") { if let before = Page(rawValue: page.rawValue - 1) { go(before) } }
                    .labelStyle(.iconOnly).font(.headline).frame(minWidth: 44, minHeight: 44).contentShape(.rect).transition(.opacity)
            }
            Spacer()
            // On the last page "Start" does the same.
            if page != .ready {
                Button { leave() } label: { Text(tr("Skip the introduction")).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }.transition(.opacity)
            }
        }
        .frame(minHeight: 44).padding(.horizontal, 16).animation(Motion.spring, value: page)
    }

    private func pages(_ size: CGSize, stage: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Page.allCases, id: \.self) { one in
                    content(one, stage: stage).frame(width: size.width, height: size.height).accessibilityHidden(one != page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Binding(get: { isPlaced ? page : nil }, set: { if let new = $0 { page = new } })).scrollTargetBehavior(.paging).scrollIndicators(.hidden)
        .onAppear { isPlaced = true }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x / max($0.containerSize.width, 1) } action: { _, new in film.move(to: new) }
    }

    private func content(_ one: Page, stage: CGFloat) -> some View {
        let said = words(of: one)
        return VStack(spacing: 0) {
            // A finger on the drawing turns the page too.
            Color.clear.frame(height: stage).contentShape(.rect).overlay { if one == .record, stage > 0 { star } }
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 10) {
                        Text(said.title).font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Text(said.text).foregroundStyle(Ink.quiet)
                    }
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    state(of: one)
                }
                .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 8).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The words step back while the drawing changes.
            .scrollTransition(.interactive, axis: .horizontal) { words, phase in
                words.opacity(1 - min(abs(phase.value) * 1.8, 1)).offset(x: phase.value * -70).blur(radius: abs(phase.value) * 8)
            }
        }
    }

    /// Over the star of the drawing, which may be tried out.
    private var star: some View {
        GeometryReader { area in
            let scale = TourStage.scale(in: area.size)
            Button {
                film.star()
                stars += 1
            } label: { Color.clear.contentShape(.circle) }.buttonStyle(.plain).frame(width: 54 * scale, height: 54 * scale)
                .position(x: area.size.width / 2 + (TourStage.star.x - 160) * scale, y: area.size.height / 2 + (TourStage.star.y - 160) * scale)
                .sensoryFeedback(.impact, trigger: stars)
        }
        .accessibilityHidden(true)
    }

    private func words(of page: Page) -> (title: String, text: String) {
        switch page {
        case .meet: (tr("Put the phone on the table"), tr("Quorum records the meeting, writes down what is said and turns it into minutes."))
        case .record: (tr("One button records"), tr("It goes on while the phone is locked. Mark a moment with the star, or write a note."))
        case .words: (tr("The words stay on this iPhone"), tr("Two speech models turn sound into words here, without the internet. They are fetched once."))
        case .writer: (tr("Choose who writes the minutes"), tr("Apple Intelligence writes on this iPhone. An AI online writes better, and gets the words of the meeting, never the sound."))
        case .review: (tr("Hear it again"), tr("Swipe between minutes, words and notes. Play at your speed, and mark or note what you hear."))
        case .everywhere: (tr("On the Mac too"), tr("Sync through a folder in iCloud Drive. Minutes can also go to Notion, Apple Notes and Reminders."))
        case .ready: (tr("You are ready"), tr("The red button records. The bar gets small while you read; tap it and it is large again."))
        }
    }

    /// What is settled already, or what stands in the way.
    @ViewBuilder private func state(of page: Page) -> some View {
        switch page {
        case .meet, .review: EmptyView()
        case .record:
            switch microphone {
            case .granted: settled(tr("The microphone is allowed"))
            case .denied: warning(tr("Quorum may not use the microphone. Allow it in Settings → Apps → Quorum."))
            default: EmptyView()
            }
        case .words:
            // The card has the progress, the way to stop it and why it failed.
            if model.hasModels { settled(tr("The speech models are here")) } else if isFetching { ModelCard() }
        case .writer:
            if let writer = model.writer { settled(tr("\(writer.writerName) writes your minutes")) }
        case .everywhere:
            if model.sync.isOn { settled(tr("Sync is on")) }
        case .ready:
            if let problem { warning(problem) }
        }
    }

    private func settled(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Ink.done)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Ink.warning)
    }

    /// The download runs, or ended badly.
    private var isFetching: Bool {
        model.wanted.contains {
            switch model.models.status[$0.id] {
            case .downloading, .failed: true
            default: false
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 7) {
            ForEach(Page.allCases, id: \.self) { one in
                Dot(film: film, page: one)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement()
        .accessibilityLabel(tr("Page \(page.rawValue + 1) of \(Page.allCases.count)"))
        .accessibilityAdjustableAction { direction in
            if let other = Page(rawValue: page.rawValue + (direction == .increment ? 1 : -1)) { go(other) }
        }
    }

    private var buttons: some View {
        let (main, other) = deeds
        return VStack(spacing: 4) {
            Button(action: main.act) {
                Text(main.title).font(.headline).multilineTextAlignment(.center).contentTransition(.opacity).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glassProminent).tint(Ink.fill)
            // Its room stays when there is none, or the large button would move from page to page.
            Button { other?.act() } label: {
                Text(other?.title ?? " ").font(.subheadline.weight(.medium)).multilineTextAlignment(.center).contentTransition(.opacity).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
            .opacity(other == nil ? 0 : 1).disabled(other == nil).accessibilityHidden(other == nil)
        }
        // Larger would push the page away.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2).animation(Motion.spring, value: page)
        .padding(.horizontal, 24).padding(.bottom, 4)
    }

    /// The large button of the page, and the smaller one under it.
    private var deeds: (Deed, Deed?) {
        let onward = Deed(tr("Continue")) { if let after = Page(rawValue: page.rawValue + 1) { go(after) } }
        let later = Deed(tr("Later"), onward.act)
        switch page {
        case .meet, .review: return (onward, nil)
        case .record:
            return (microphone == .undetermined ? Deed(tr("Allow microphone"), askMicrophone) : onward, nil)
        case .words:
            if model.hasModels || isFetching { return (onward, nil) }
            let bytes = model.wanted.filter { model.models.status[$0.id] != .ready }.reduce(0) { $0 + $1.bytes }
            return (Deed(tr("Download \(bytes.formatted(.byteCount(style: .file).locale(L10n.locale)))")) { model.wanted.forEach { model.models.download($0) } }, later)
        case .writer:
            if model.writer != nil { return (onward, nil) }
            let choose = Deed(tr("Choose an AI")) { settings = .writers }
            return AppleWriter.problem(language: model.settings.minutesLanguage) == nil ? (Deed(tr("Use Apple Intelligence")) { model.useApple(true) }, choose) : (choose, later)
        case .everywhere:
            return model.sync.isOn ? (onward, nil) : (Deed(tr("Set up sync")) { settings = .sync }, later)
        case .ready:
            return (Deed(tr("Start")) { leave() }, Deed(tr("Look around with a sample meeting"), look))
        }
    }

    /// Slow enough to see the drawing change.
    private func go(_ other: Page) { withAnimation(Motion.isReduced ? nil : .smooth(duration: 0.75)) { page = other } }

    private func askMicrophone() {
        Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            microphone = AVAudioApplication.shared.recordPermission
            // A refusal stays on the page, which says how to change it.
            if allowed, page == .record { go(.words) }
        }
    }

    private func look() {
        do {
            let meeting = try Sample.make(in: model.library)
            leave { openSample(meeting.id) }
        } catch { problem = error.localizedDescription }
    }

    private func leave(then: (() -> Void)? = nil) {
        UserDefaults.quorum.set(true, forKey: "toured")
        next = then
        dismiss()
    }
}

/// One page of the tour below its words; it grows as its page comes. A view of its own, as the film moves with every frame.
private struct Dot: View {
    let film: Film, page: Tour.Page

    var body: some View {
        let part = max(0, 1 - abs(film.at - CGFloat(page.rawValue)))
        Capsule().fill(Ink.quiet.opacity(0.3)).overlay { Capsule().fill(Ink.mine).opacity(part) }.frame(width: 7 + 14 * part, height: 7)
    }
}
