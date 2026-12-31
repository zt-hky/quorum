import Foundation
import QuorumCore

/// What the chosen quality needs on this Mac, as one download. It goes on without a window, and every model is put to use as soon as it
/// is complete.
@MainActor @Observable
final class ModelSetup {
    struct Part: Identifiable, Equatable {
        enum State: Equatable { case ready, missing, loading, failed(String) }
        var id: String
        var title: String
        var detail: String
        var bytes: Int64
        /// Of `bytes`.
        var done: Int64
        var state: State
    }

    /// A download the user started is under way.
    private(set) var isRunning = false
    private(set) var secondsLeft: Double?
    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var pace = Pace()

    // MARK: What is needed

    /// The speech model wanted; the user's own when they chose one by one.
    var engine: LocalModel? {
        guard let model else { return nil }
        let id = model.settings.quality == .own ? model.settings.engines.first { id in LocalModel.all.contains { $0.id == id } } : choice?.engine
        return LocalModel.all.first { $0.id == id }
    }

    private func diarizer(_ model: AppModel) -> LocalModel { model.models.serving(.speakers) ?? model.models.wanted(.speakers) }

    /// The writer wanted on this Mac; nil when somebody online writes.
    var writer: (id: String, bytes: Int64)? {
        guard let model, let choice, model.settings.writer?.isLocal != false, model.settings.writer?.id ?? LLMProvider.local.id == LLMProvider.local.id else { return nil }
        let own = model.settings.localWriter
        guard model.settings.quality == .own else { return (choice.writer.id, choice.writer.bytes) }
        return own.isEmpty ? nil : (own, LocalWriter.all.first { $0.id == own }?.bytes ?? 0)
    }

    var choice: ModelChoice? { model.map { ModelChoice($0.settings.quality, on: $0.mac, having: $0.models.downloaded) } }

    var parts: [Part] {
        guard let model else { return [] }
        var out: [Part] = []
        if let engine {
            let files = [engine, diarizer(model)], status = files.map { model.models.status[$0.id] ?? .missing }
            let bytes = files.reduce(0) { $0 + $1.bytes }
            let done = zip(files, status).reduce(Int64(0)) { sum, pair in
                switch pair.1 {
                case .ready: sum + pair.0.bytes
                case .downloading(let part): sum + Int64(Double(pair.0.bytes) * part)
                default: sum
                }
            }
            var state = Part.State.missing
            if status.allSatisfy({ $0 == .ready }) { state = .ready }
            for s in status { if case .downloading = s { state = .loading } }
            for s in status { if case .failed(let why) = s { state = .failed(why) } }
            out.append(Part(id: "speech", title: tr("Speech to text, speakers told apart"), detail: engine.name, bytes: bytes, done: done, state: state))
        }
        if let writer {
            let bytes = LocalAI.total(writer.bytes)
            var part = Part(id: "writer", title: tr("Writing the minutes"), detail: writer.id, bytes: bytes, done: 0, state: .missing)
            switch model.localAI.status {
            case .pulling(writer.id, let share): (part.state, part.done) = (.loading, Int64(Double(bytes) * share))
            case .failed(let why) where !model.localAI.has(writer.id): part.state = .failed(why)
            default: if model.localAI.has(writer.id) { (part.state, part.done) = (.ready, bytes) }
            }
            out.append(part)
        }
        #if DEBUG
            if let pretended {
                for i in out.indices { (out[i].state, out[i].done) = (.loading, Int64(Double(out[i].bytes) * (i == 0 ? 1 : pretended))) }
                if out.count > 1 { out[0].state = .ready }
            }
        #endif
        return out
    }

    var isComplete: Bool { parts.allSatisfy { $0.state == .ready } }
    var bytesLeft: Int64 { parts.reduce(0) { $0 + $1.bytes - $1.done } }

    /// Free space, when what is still to come does not fit with some to spare.
    var tooLittleSpace: Int64? {
        guard let folder = model?.library.models, bytesLeft > 0,
              let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage else { return nil }
        return free < bytesLeft + 2_000_000_000 ? free : nil
    }

    // MARK: Doing it

    /// The models of before stay in use until the new ones are complete.
    func choose(_ quality: Quality) {
        model?.settings.quality = quality
        adopt()
    }

    func start() {
        guard let model, !isComplete else { return }
        if let engine {
            for file in [engine, diarizer(model)] where !model.models.isReady(file.id) { model.models.download(file) }
        }
        if let writer, !model.localAI.has(writer.id) { model.localAI.pull(writer.id, bytes: writer.bytes) }
        guard !isRunning else { return }
        isRunning = true
        pace = Pace()
        Task {
            while isRunning, parts.contains(where: { $0.state == .loading }) {
                pace.add(parts.reduce(0) { $0 + $1.done })
                secondsLeft = pace.seconds(for: bytesLeft)
                adopt()
                try? await Task.sleep(for: .seconds(1))
            }
            adopt()
            isRunning = false
            secondsLeft = nil
            model.processWaiting()
        }
    }

    /// What was fetched of the writer is kept by Ollama for the next try.
    func cancel() {
        guard let model else { return }
        isRunning = false
        if let engine { [engine, diarizer(model)].forEach(model.models.cancel) }
        model.localAI.cancel()
    }

    #if DEBUG
        /// For the pictures: every part this far; nil ends it.
        @ObservationIgnored private var pretended: Double?
        func pretend(_ share: Double?, secondsLeft: Double? = nil) {
            pretended = share
            isRunning = share != nil
            self.secondsLeft = secondsLeft
        }
    #endif

    private func adopt() {
        guard let model, let choice, model.settings.quality != .own else { return }
        // Speech services online that an expert switched on stay on.
        let local = Set(LocalModel.all.map(\.id))
        if model.models.isReady(choice.engine) { model.settings.engines = [choice.engine] + model.settings.engines.filter { !local.contains($0) } }
        if model.localAI.has(choice.writer.id) { model.settings.localWriter = choice.writer.id }
    }
}
