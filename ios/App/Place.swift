import QuorumCore
import SwiftUI

/// Where the user is in the app. It lives above the pages, so that it stays when another language draws them anew.
@MainActor @Observable
final class Place {
    enum Page: CaseIterable { case meetings, tasks, search, settings }

    var page: Page
    /// The bar shows all pages. A touch anywhere else makes it small again.
    var isOpen = true
    var search = ""
    /// What is open on top of each page.
    var meetings: [String]
    var found: [String] = []
    var settings: [SettingsView.Page] = []

    init(_ page: Page = .meetings, open meeting: String? = nil) {
        self.page = page
        meetings = meeting.map { [$0] } ?? []
    }

    /// Nothing is on top of the page, so the bar is there.
    var isAtRoot: Bool {
        switch page {
        case .meetings: meetings.isEmpty
        case .tasks: true
        case .search: found.isEmpty
        case .settings: settings.isEmpty
        }
    }

    func open(meeting: String) { (page, meetings) = (.meetings, [meeting]) }
    func open(settings one: SettingsView.Page) { (page, settings) = (.settings, [one]) }
    func close() { if isOpen { withAnimation(Motion.isReduced ? nil : .bouncy(duration: 0.35)) { isOpen = false } } }
}

extension Place.Page {
    var title: String {
        switch self {
        case .meetings: tr("Meetings")
        case .tasks: tr("Tasks")
        case .search: tr("Search")
        case .settings: tr("Settings")
        }
    }

    var symbol: String {
        switch self {
        case .meetings: "waveform"
        case .tasks: "checklist"
        case .search: "magnifyingglass"
        case .settings: "gearshape"
        }
    }
}
