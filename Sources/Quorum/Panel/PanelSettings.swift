import QuorumCore
import SwiftUI

/// The rows of the General page about the floating panel.
struct PanelSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        Picker(tr("When the floating panel is hidden, show"), selection: $model.settings.hidesToTab) {
            Text(tr("A slim tab at the edge of the screen")).tag(true)
            Text(tr("Only the menu bar")).tag(false)
        }
        Toggle(isOn: $model.settings.hidePanelFromSharing) {
            Text(tr("Try to keep the panel out of shared screens"))
            Text(tr("Not every call app obeys; sharing one window is sure."))
        }
        .help(tr("macOS lets many call apps show it all the same. To be sure, share one window instead of the whole screen, or hide the panel to the menu bar."))
    }
}
