import Foundation

/// A thread for one piece of work. What blocks for minutes must not hold one of the few threads all async code shares.
private actor OwnThread {
    private let queue = DispatchSerialQueue(label: "quorum.blocking", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    func run<T: Sendable>(_ work: @Sendable () throws -> T) throws -> T { try work() }
}

/// Blocking work away from the main thread, cancelled together with the caller.
public func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    let task = Task.detached(priority: .userInitiated) { try await OwnThread().run(work) }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}

/// The heavy work with models on this Mac: one piece at a time, and none beside a call or a recording. What blocks in it goes through
/// `offMain`.
public actor ModelQueue {
    public static let shared = ModelQueue()

    private var isPaused = false, isTaken = false, isClosed = false
    private var emptied: CheckedContinuation<Void, Never>?
    private var cancelRunning: (() -> Void)?
    private var wasInterrupted = false
    private var waiting: [(id: UUID, go: CheckedContinuation<Void, any Error>)] = []

    public init() {}

    /// Stops the running piece at the next place where it looks for cancellation, which frees its model. It runs again from its
    /// start afterwards.
    public func pause(_ on: Bool) {
        guard on != isPaused, !isClosed else { return }
        isPaused = on
        if on {
            wasInterrupted = true
            cancelRunning?()
        } else { next() }
    }

    /// Before the app ends: a process that goes while a model computes crashes on the way out, and an Ollama it started would stay in
    /// memory. Returns when nothing runs any more, and nothing begins after that.
    public func close() async {
        pause(true)
        isClosed = true
        if isTaken { await withCheckedContinuation { emptied = $0 } }
    }

    /// `waiting` hears true when the work has to wait for the end of a call, and false when it begins.
    public func run<T: Sendable>(waiting report: @Sendable (Bool) -> Void = { _ in }, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        while true {
            if isPaused { report(true) }
            try await turn()
            // A call may have begun, or the app ended, between the turn and this moment.
            if isPaused {
                free()
                continue
            }
            report(false)
            wasInterrupted = false
            let task = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try await work()
            }
            cancelRunning = { task.cancel() }
            let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
            cancelRunning = nil
            free()
            if case .failure = result, wasInterrupted, !Task.isCancelled { continue }
            return try result.get()
        }
    }

    private func turn() async throws {
        try Task.checkCancellation()
        if !isPaused, !isTaken { return isTaken = true }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiting.append((id, $0)) }
        } onCancel: { Task { await self.leave(id) } }
    }

    private func free() {
        isTaken = false
        emptied?.resume()
        emptied = nil
        next()
    }

    private func leave(_ id: UUID) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: i).go.resume(throwing: CancellationError())
    }

    private func next() {
        guard !isPaused, !isTaken, !waiting.isEmpty else { return }
        isTaken = true
        waiting.removeFirst().go.resume()
    }
}

/// Writes what changes with every keystroke at most once per `delay`. What waits is written at the latest by `flush`.
@MainActor
public final class LateSave {
    private let delay: Duration
    private var pending: [String: () -> Void] = [:]

    public init(delay: Duration = .milliseconds(700)) { self.delay = delay }

    public func later(_ key: String, _ save: @escaping () -> Void) {
        let isNew = pending.updateValue(save, forKey: key) == nil
        guard isNew else { return }
        Task {
            try? await Task.sleep(for: delay)
            flush(key)
        }
    }

    public func flush(_ key: String) { pending.removeValue(forKey: key)?() }
    public func flush() { pending.keys.forEach(flush) }
    /// Something newer was written already, or there is nothing left to write to.
    public func drop(_ key: String) { pending[key] = nil }
}
