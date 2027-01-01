import BackgroundTasks
import UIKit

/// Lets the work on meetings go on when the phone is locked or another app comes to the front. iOS shows its progress meanwhile.
@MainActor
final class BackgroundWork {
    private struct Piece { var id: String, title: String, subtitle: String, fraction = 0.0, isDone = false }

    /// Also in `Info.plist`.
    private static let id = "vn.io.kyng.quorum.ios.work"
    private static let whole: Int64 = 1_000_000
    private var task: BGContinuedProcessingTask?
    private var ticker: Timer?
    private var short = UIBackgroundTaskIdentifier.invalid
    /// What is done stays until all is, or the progress would go back.
    private var pieces: [Piece] = []
    private var shown: Int64 = 0
    /// iOS lets the work go on, and shows it.
    var granted: () -> Void = {}
    /// It does not, and the app stands still in a moment.
    var runsOut: () async -> Void = {}

    /// Once, before the app has started.
    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.id, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
                self.began(task)
            }
        }
    }

    /// Call it while the app is in front, for something the user asked for. `id` names the work.
    func begin(_ id: String, _ title: String, _ subtitle: String) {
        pieces.removeAll { $0.id == id }
        pieces.append(Piece(id: id, title: title, subtitle: subtitle))
        if task == nil { submit() } else { name() }
    }

    /// The app is in front again. iOS may have ended its task, and the work goes on all the same.
    func resume() { if task == nil, !pieces.isEmpty { submit() } }

    /// `fraction` of the work `id`.
    func report(_ id: String, _ fraction: Double) {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return }
        pieces[i].fraction = max(pieces[i].fraction, min(fraction, 1))
    }

    func end(_ id: String) {
        guard let i = pieces.firstIndex(where: { $0.id == id }) else { return }
        pieces[i].isDone = true
        guard pieces.allSatisfy(\.isDone) else { return name() }
        (pieces, shown) = ([], 0)
        UIApplication.shared.isIdleTimerDisabled = false
        finish(true)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.id)
        endShort()
    }

    private func submit() {
        guard let piece = pieces.last(where: { !$0.isDone }) else { return }
        // Until iOS grants the task: a locked phone would stop the work.
        UIApplication.shared.isIdleTimerDisabled = true
        // Half a minute, should iOS refuse the long one, as it does when the recording was stopped from the Lock Screen.
        if short == .invalid { short = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Task {
                        if self.task == nil { await self.runsOut() }
                        self.endShort()
                    }
                }
            }
        }
        try? BGTaskScheduler.shared.submit(BGContinuedProcessingTaskRequest(identifier: Self.id, title: piece.title, subtitle: piece.subtitle))
    }

    /// Shows the meeting that is in work.
    private func name() {
        guard let piece = pieces.last(where: { !$0.isDone }) else { return }
        task?.updateTitle(piece.title, subtitle: piece.subtitle)
    }

    private func began(_ task: BGContinuedProcessingTask) {
        guard !pieces.isEmpty else { return task.setTaskCompleted(success: true) }
        self.task?.setTaskCompleted(success: true)
        self.task = task
        granted()
        UIApplication.shared.isIdleTimerDisabled = false
        task.progress.totalUnitCount = Self.whole
        task.progress.completedUnitCount = shown
        name()
        // iOS wants it back, or the user stopped it in the system's own view, and nothing tells which. The work is not thrown away: it
        // stands still with the app, and goes on when the app is opened. Called on any thread.
        task.expirationHandler = { @Sendable [weak self] in DispatchQueue.main.async { self?.finish(false) } }
        // iOS ends a task that seems to stand still, and nobody can say how far an AI online is: a little of the rest each second.
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.pieces.isEmpty else { return }
                let done = self.pieces.reduce(0) { $0 + ($1.isDone ? 1 : $1.fraction) } / Double(self.pieces.count)
                let crept = self.shown + max((Self.whole - self.shown) / 5000, 1)
                self.shown = min(max(crept, Int64(done * 0.95 * Double(Self.whole))), Self.whole - 1)
                self.task?.progress.completedUnitCount = self.shown
            }
        }
    }

    private func finish(_ success: Bool) {
        ticker?.invalidate()
        task?.setTaskCompleted(success: success)
        task = nil
    }

    private func endShort() {
        UIApplication.shared.endBackgroundTask(short)
        short = .invalid
    }
}
