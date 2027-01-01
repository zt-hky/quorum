import QuorumCore
import SwiftUI
import TipKit

@main
struct QuorumApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var model: PhoneModel
    @State private var place = Place()

    init() {
        #if DEBUG
            if !Demo.isPicture { Tips.begin() }
        #else
            Tips.begin()
        #endif
        #if DEBUG
            _model = State(initialValue: Demo.asked ?? PhoneModel())
        #else
            _model = State(initialValue: PhoneModel())
        #endif
    }

    var body: some Scene {
        WindowGroup {
            home.environment(model).tint(Ink.mine)
                // Texts are not observed, so another language draws everything anew.
                .id(model.settings.appLanguage)
                .task {
                    #if DEBUG
                        if Demo.isPicture { return }
                    #endif
                    model.started()
                }
                .onOpenURL { if let meeting = MeetingActivity.meeting(in: $0) { model.show(meeting) } }
                .onChange(of: phase) {
                    if phase == .active { model.woke() } else { model.flush() }
                }
        }
    }

    @ViewBuilder private var home: some View {
        #if DEBUG
            Demo.view ?? AnyView(RootView(place: place))
        #else
            RootView(place: place)
        #endif
    }
}
