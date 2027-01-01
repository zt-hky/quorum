import QuorumCore
import SwiftUI

/// The app: its four pages, and over them the bar with the record button.
struct RootView: View {
    @Environment(PhoneModel.self) private var model
    @Bindable var place: Place
    @State private var tasks = OpenTasks()
    @State private var showsTour = false

    var body: some View {
        @Bindable var model = model
        TabView(selection: $place.page) {
            ForEach(Place.Page.allCases, id: \.self) { page in
                Tab(page.title, systemImage: page.symbol, value: page) { view(of: page).toolbarVisibility(.hidden, for: .tabBar) }
            }
        }
        .onTouch(place.close)
        .overlay(alignment: .bottom) {
            // What opens on top of a page has its own things under the thumb.
            if place.isAtRoot { NavBar(place: place).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Motion.spring, value: place.isAtRoot)
        .environment(tasks)
        .task(id: [model.meetings.map { "\($0.id) \($0.minutesID ?? "") \($0.title)" }.joined(), "\(model.jobs.count) \(model.sync.lastRun?.timeIntervalSince1970 ?? 0)"]) {
            await tasks.load(model.meetings, from: model.library)
        }
        .onChange(of: model.opens, initial: true) {
            guard let meeting = model.opens else { return }
            model.opens = nil
            place.open(meeting: meeting)
        }
        .fullScreenCover(isPresented: $model.showsRecording) { RecordingView() }
        .fullScreenCover(isPresented: $showsTour) { Tour(openSample: model.showSample) }
        .onAppear {
            #if DEBUG
                if Demo.isPicture { return }
            #endif
            if Tour.isDue { showsTour = true }
        }
        .alert("Quorum", isPresented: .init(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button(tr("OK")) {} } message: { Text(model.alert ?? "") }
    }

    @ViewBuilder private func view(of page: Place.Page) -> some View {
        switch page {
        case .meetings: HomeView(path: $place.meetings, openSettings: place.open(settings:))
        case .tasks: TasksView(open: place.open(meeting:))
        case .search: SearchView(path: $place.found, search: $place.search)
        case .settings: SettingsView(path: $place.settings)
        }
    }
}
