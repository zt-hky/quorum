import QuorumCore
import SwiftUI

@main
struct QuorumApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var model: PhoneModel

    init() {
        #if DEBUG
            if let demo = Demo.asked { return _model = State(initialValue: demo) }
        #endif
        _model = State(initialValue: PhoneModel())
    }

    var body: some Scene {
        WindowGroup {
            home.environment(model).tint(Ink.mine)
                // Texts are not observed, so another language draws everything anew.
                .id(model.settings.appLanguage)
                .task { model.started() }
                .onChange(of: phase) {
                    if phase == .active { model.woke() } else { model.flush() }
                }
        }
    }

    @ViewBuilder private var home: some View {
        #if DEBUG
            Demo.view
        #else
            HomeView()
        #endif
    }
}
