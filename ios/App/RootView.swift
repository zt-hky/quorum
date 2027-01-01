import QuorumCore
import SwiftUI

/// The app: meetings, what is to be done, and search, with the recording always under the thumb.
struct RootView: View {
    enum Page: Hashable { case meetings, tasks, search }

    @Environment(PhoneModel.self) private var model
    @State private var page: Page
    @State private var path: [String]
    @State private var searched: [String] = []
    @State private var tasks = OpenTasks()
    @State private var sheet: SettingsView.Page?
    @State private var showsTour = false

    init(open: String? = nil, page: Page = .meetings) {
        _path = State(initialValue: open.map { [$0] } ?? [])
        _page = State(initialValue: page)
    }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $page) {
            Tab(tr("Meetings"), systemImage: "waveform", value: Page.meetings) { HomeView(path: $path) { sheet = $0 } }
            Tab(tr("Tasks"), systemImage: "checklist", value: Page.tasks) { TasksView(open: open) }
            Tab(value: Page.search, role: .search) { SearchView(path: $searched) }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // The page of a meeting has the player there. A recording that runs is shown everywhere.
        .tabViewBottomAccessory(isEnabled: model.recording != nil || (page == .search ? searched : page == .meetings ? path : []).isEmpty) { RecordBar() }
        .environment(tasks)
        .task(id: [model.meetings.map { "\($0.id) \($0.minutesID ?? "") \($0.title)" }.joined(), "\(model.jobs.count) \(model.sync.lastRun?.timeIntervalSince1970 ?? 0)"]) {
            await tasks.load(model.meetings, from: model.library)
        }
        .onChange(of: model.opens, initial: true) {
            guard let meeting = model.opens else { return }
            (sheet, model.opens) = (nil, nil)
            open(meeting)
        }
        .sheet(item: $sheet) { SettingsView(page: $0) }
        .fullScreenCover(isPresented: $model.showsRecording) { RecordingView() }
        .fullScreenCover(isPresented: $showsTour) {
            Tour(openSample: model.showSample)
        }
        .onAppear {
            #if DEBUG
                if Demo.isPicture { return }
            #endif
            if Tour.isDue { showsTour = true }
        }
        .alert("Quorum", isPresented: .init(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button(tr("OK")) {} } message: { Text(model.alert ?? "") }
    }

    private func open(_ meeting: String) { (page, path) = (.meetings, [meeting]) }
}

/// Above the tabs on every page: the button that starts a recording, and while one runs its time and sound.
private struct RecordBar: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        // The bar does not grow with its words.
        content.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    @ViewBuilder private var content: some View {
        if let recording = model.recording {
            Button { model.showsRecording = true } label: {
                HStack(spacing: 10) {
                    RecordDot()
                    Elapsed(meter: recording.meter).font(.headline)
                    Levels(meter: recording.meter, last: 40).frame(height: 22)
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(Ink.quiet).accessibilityHidden(true)
                }
                .padding(.horizontal, 18).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint(tr("Opens the recording"))
        } else {
            Button(action: model.record) {
                Label(tr("Record meeting"), systemImage: "largecircle.fill.circle").font(.headline).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(maxWidth: .infinity, maxHeight: .infinity).background(Ink.recordFill).contentShape(.rect)
            }
            .buttonStyle(.plain).sensoryFeedback(.impact(weight: .medium), trigger: model.showsRecording)
        }
    }
}
