import QuorumCore
import SwiftUI

/// The part of the General page about the floating panel.
struct PanelSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        Section(tr("Floating panel")) {
            Picker(tr("When hidden, show"), selection: $model.settings.hidesToTab) {
                Text(tr("A slim tab at the edge of the screen")).tag(true)
                Text(tr("Only the menu bar")).tag(false)
            }
            Toggle(isOn: $model.settings.hidePanelFromSharing) {
                Text(tr("Try to keep it out of shared screens"))
                Text(tr("macOS lets many call apps show it all the same. To be sure, share one window instead of the whole screen, or hide the panel to the menu bar."))
            }
        }
    }
}
