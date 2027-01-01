import BackgroundTasks
import UIKit

/// Lets the work on a meeting go on when the phone is locked or another app comes to the front. iOS shows its progress meanwhile.
@MainActor
final class BackgroundWork {
    /// Also in `Info.plist`.
    private static let id = "vn.io.kyng.quorum.ios.work"
    private var task: BGContinuedProcessingTask?
    private var ticker: Timer?
    private var short = UIBackgroundTaskIdentifier.invalid
    private var isOn = false
    private var fraction = 0.0, shown: Int64 = 0

    /// Once, before the app has started.
    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.id, using: .main) { [weak self] task in
            MainActor.assumeIsolated {
                guard let self, let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
                self.began(task)
            }
        }
    }

    /// Call it while the app is in front, for something the user asked for.
    func begin(_ title: String, _ subtitle: String) {
        guard !isOn else { return }
        (isOn, fraction, shown) = (true, 0, 0)
        UIApplication.shared.isIdleTimerDisabled = true
        // Half a minute, should iOS refuse the long one.
        short = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.endShort() } }
        try? BGTaskScheduler.shared.submit(BGContinuedProcessingTaskRequest(identifier: Self.id, title: title, subtitle: subtitle))
    }

    /// `fraction` of all the work.
    func report(_ fraction: Double) { self.fraction = max(self.fraction, min(fraction, 1)) }

    func end() {
        guard isOn else { return }
        isOn = false
        UIApplication.shared.isIdleTimerDisabled = false
        finish(true)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.id)
        endShort()
    }

    private func began(_ task: BGContinuedProcessingTask) {
        guard isOn else { return task.setTaskCompleted(success: true) }
        self.task = task
        task.progress.totalUnitCount = 10_000
        task.expirationHandler = { [weak self] in DispatchQueue.main.async { self?.finish(false) } }
        // iOS ends a task that seems to stand still, and nobody can say how far an AI online is.
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.shown = min(max(self.shown + 2, Int64(self.fraction * 9_500)), 9_990)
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
