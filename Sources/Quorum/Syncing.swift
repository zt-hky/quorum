import Foundation
import Observation
import QuorumCore
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// The sync of this device: which folder, when it runs, and how the last run went.
@MainActor @Observable
final class SyncModel {
    enum State: Equatable { case off, idle, working, problem(String) }

    private(set) var state = State.off
    private(set) var lastRun: Date?
    /// Meetings whose files iCloud has not brought yet.
    private(set) var waiting = 0
    /// Name of the chosen folder for the user, nil when off.
    private(set) var place: String?
    var isOn: Bool { state != .off }

    /// Said on both devices, before a folder is chosen and after.
    static var facts: [String] {
        [tr("The meetings lie unencrypted in that folder."), tr("Sound takes about 14 MB an hour."),
         tr("Deleting a meeting on one device deletes it on the other.")]
    }

    /// Of a meeting that nothing may touch now.
    @ObservationIgnored var busy: (String) -> Bool = { _ in false }
    /// What is typed and not saved yet goes to disk.
    @ObservationIgnored var flush: () -> Void = {}
    /// Brings what is in memory of one meeting up to what is on disk, right after a run wrote there.
    @ObservationIgnored var reload: (String) -> Void = { _ in }
    /// Told what a run changed of each meeting.
    @ObservationIgnored var apply: (Syncer.Report) -> Void = { _ in }

    @ObservationIgnored private let library: Library
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var syncer: Syncer?
    /// The runs one after the other, the one at work, and the one that is planned.
    @ObservationIgnored private var runs: Task<Void, Never>?
    @ObservationIgnored private var current: Task<Syncer.Report, Error>?
    @ObservationIgnored private var next: Task<Void, Never>?
    @ObservationIgnored private var isAsked = false
    /// Until the next try while something is still awaited; doubled while nothing comes of it.
    @ObservationIgnored private var pause = SyncModel.soonest
    private static let soonest = 20, latest = 600
    #if os(iOS)
        @ObservationIgnored private var time = UIBackgroundTaskIdentifier.invalid
    #endif

    private static let key = "syncFolder"

    init(library: Library) {
        self.library = library
        #if DEBUG
            // Pictures and tries run on made-up meetings, which must not reach the user's folder.
            let environment = ProcessInfo.processInfo.environment
            if environment["QUORUM_ROOT"] != nil || environment["QUORUM_SNAPSHOT"] != nil { return }
        #endif
        guard let bookmark = UserDefaults.quorum.data(forKey: Self.key) else { return }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else {
            state = .problem(tr("The sync folder is not there. Choose it again."))
            return
        }
        _ = url.startAccessingSecurityScopedResource()
        if isStale, let fresh = try? url.bookmarkData() { UserDefaults.quorum.set(fresh, forKey: Self.key) }
        use(url)
    }

    /// The folder the user picked. It is kept as a bookmark, and the first run begins at once.
    func start(_ picked: URL) throws {
        let isScoped = picked.startAccessingSecurityScopedResource()
        let bookmark: Data
        do { bookmark = try picked.bookmarkData() } catch {
            if isScoped { picked.stopAccessingSecurityScopedResource() }
            throw error
        }
        stop()
        UserDefaults.quorum.set(bookmark, forKey: Self.key)
        use(picked)
        Task { await now() }
    }

    /// Forgets the folder. Nothing is deleted anywhere.
    func stop() {
        next?.cancel()
        current?.cancel()
        syncer?.stop()
        UserDefaults.quorum.removeObject(forKey: Self.key)
        folder?.stopAccessingSecurityScopedResource()
        (folder, syncer, place, lastRun, waiting, state) = (nil, nil, nil, nil, 0, .off)
    }

    private func use(_ url: URL) {
        #if os(macOS)
            let keepsM4A = false
        #else
            let keepsM4A = true
        #endif
        folder = url
        syncer = Syncer(library: library, folder: url, keepsM4A: keepsM4A)
        place = Syncer.place(of: url)
        state = .idle
    }

    /// After a change: once the changes pause.
    func soon() {
        guard syncer != nil else { return }
        pause = Self.soonest
        run(after: .seconds(2))
    }

    private func run(after delay: Duration) {
        next?.cancel()
        next = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { await self?.now() }
        }
    }

    /// Runs never overlap: asked during one, it runs once more after it.
    func now() async {
        guard syncer != nil else { return }
        isAsked = true
        if runs == nil {
            runs = Task {
                #if os(iOS)
                    // A run begun in front may finish behind.
                    // What is not done when the time is up goes on the next time.
                    time = UIApplication.shared.beginBackgroundTask { [weak self] in
                        MainActor.assumeIsolated {
                            self?.current?.cancel()
                            self?.letGo()
                        }
                    }
                #endif
                while isAsked {
                    isAsked = false
                    await runOnce()
                }
                #if os(iOS)
                    letGo()
                #endif
                runs = nil
            }
        }
        await runs?.value
    }

    #if os(iOS)
        private func letGo() {
            guard time != .invalid else { return }
            UIApplication.shared.endBackgroundTask(time)
            time = .invalid
        }
    #endif

    private func runOnce() async {
        guard let syncer else { return }
        if Gate.shared.nothingLeaves {
            state = .problem(tr("“Nothing leaves this Mac” is on, so nothing is synced."))
            return
        }
        state = .working
        flush()
        let work = Task {
            try await syncer.run(busy: { [weak self] id in await self?.isBusy(id) ?? true },
                                 commit: { [weak self] id, work in try await self?.commit(id, work) },
                                 landed: { [weak self] report in await self?.land(report) })
        }
        current = work
        let result = await work.result
        // Stopped or another folder meanwhile.
        guard self.syncer === syncer else { return }
        switch result {
        case .success(let report):
            lastRun = .now
            waiting = report.waiting
            state = report.problem.map(State.problem) ?? .idle
            if report.added.isEmpty, report.changed.isEmpty, report.removed.isEmpty, report.waiting > 0 || report.held > 0 {
                run(after: .seconds(pause))
                pause = min(pause * 2, Self.latest)
            } else {
                pause = Self.soonest
                if report.waiting > 0 || report.held > 0 { run(after: .seconds(pause)) }
            }
        case .failure(let error):
            state = error is CancellationError ? .idle : .problem(error.localizedDescription)
        }
    }

    private func isBusy(_ id: String) -> Bool { busy(id) }
    private func land(_ report: Syncer.Report) { apply(report) }

    /// On the main actor, as all that saves a meeting is: nothing comes between the comparing, the writing and the reading back.
    private func commit(_ id: String, _ work: @Sendable () throws -> Void) throws {
        guard !busy(id) else { throw Syncer.Held() }
        try work()
        reload(id)
    }

    /// The user deleted this meeting by hand, or joined it into another.
    func deleted(_ id: String, joinedInto: String? = nil) {
        guard isOn else { return }
        Syncer.forget(id, in: library, joinedInto: joinedInto)
        soon()
    }

    #if os(macOS)
        /// A Mac stays open all day, so it looks every minute, and when the user comes to the app.
        func watch() {
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.now() }
            }
            Task { [weak self] in
                while self != nil {
                    await self?.now()
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    #endif
}
