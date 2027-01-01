import QuorumCore
import SwiftUI

/// Where the user is in the app. It lives above the pages, so that it stays when another language draws them anew.
@MainActor @Observable
final class Place {
    enum Page: CaseIterable { case meetings, tasks, search, settings }

    var page: Page
    /// The bar has its full size. A touch anywhere else makes it small.
    var isOpen = true
    /// The keyboard is there.
    var isTyping = false
    /// A meeting has the whole screen, and the keyboard would come over the bar, whose red shines through it.
    var showsBar: Bool {
        switch page {
        case .meetings: meetings.isEmpty && !isTyping
        case .search: found.isEmpty && !isTyping
        case .tasks, .settings: !isTyping
        }
    }

    var search = ""
    /// What is open on top of each page.
    var meetings: [String]
    var found: [String] = []
    var settings: [SettingsView.Page] = []

    init(_ page: Page = .meetings, open meeting: String? = nil) {
        self.page = page
        meetings = meeting.map { [$0] } ?? []
    }

    /// From the bar. The symbol of the page one is on leads back to its beginning.
    func choose(_ new: Page) {
        grow()
        guard page == new else { return page = new }
        switch new {
        case .meetings: meetings = []
        case .tasks: break
        case .search: found = []
        case .settings: settings = []
        }
    }

    func open(meeting: String) { (page, meetings) = (.meetings, [meeting]) }
    func open(settings one: SettingsView.Page) { (page, settings) = (.settings, [one]) }
    func close() { resize(false) }
    func grow() { resize(true) }

    private func resize(_ open: Bool) { if isOpen != open { withAnimation(Motion.isReduced ? nil : .snappy(duration: 0.28)) { isOpen = open } } }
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
