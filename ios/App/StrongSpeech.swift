import Foundation
import QuorumCore
import TranscribeCpp
import UIKit
import os

private let log = Logger(subsystem: "vn.io.kyng.quorum", category: "models")

/// The graphics chip, as far as an iPhone app may use it. iOS refuses the work of an app in the background: ggml then logs a failed
/// command buffer, gives back whatever lay in its memory, often without an error, and fails every later run of the same model
/// (`ggml_metal_synchronize` of ggml in transcribe.cpp 0.6.0). So a run counts only when nothing was refused, and a model that was
/// refused once is loaded anew.
final class GraphicsChip: Sendable {
    private struct State {
        var isActive = false, isShort = false, departures = 0
        /// Stops the work that runs now.
        var running: CancellationToken?
    }

    static let options = ModelOptions(backend: .metal)
    /// Loads of `model` the app did not come back from.
    let tries: LoadTries
    private static let refusals = OSAllocatedUnfairLock(initialState: 0)
    /// The log is the only word of a refused command buffer.
    private static let listening: Void = Transcribe.setLogHandler { level, message in
        guard level == .error else { return }
        if message.contains("command buffer") { refusals.withLock { $0 += 1 } }
        log.error("\(message, privacy: .public)")
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private nonisolated(unsafe) var observers: [any NSObjectProtocol] = []

    @MainActor init(for model: LocalModel) {
        _ = Self.listening
        tries = LoadTries(model.id)
        let active = UIApplication.shared.applicationState == .active
        state.withLock { $0.isActive = active }
        func on(_ name: Notification.Name, _ change: @escaping @Sendable (inout State) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [state] _ in state.withLock(change) })
        }
        on(UIApplication.didBecomeActiveNotification) { $0.isActive = true }
        on(UIApplication.willResignActiveNotification) { ($0.isActive, $0.departures) = (false, $0.departures + 1) }
        // Spares the decoder the steps that iOS would refuse.
        on(UIApplication.didEnterBackgroundNotification) { $0.running?.cancel() }
        on(UIApplication.didReceiveMemoryWarningNotification) {
            $0.isShort = true
            $0.running?.cancel()
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    var front: PhraseTurns.Front { state.withLock { PhraseTurns.Front(allows: $0.isActive && !$0.isShort, departures: $0.departures) } }
    var refused: Int { Self.refusals.withLock { $0 } }

    func stop() { state.withLock { $0.running?.cancel() } }

    /// Runs `work` on the chip. Nil when it was stopped, when iOS refused a part of it, or when it failed as the app left the front:
    /// what came out is worth nothing then, and so is the model it ran in.
    func attempt<T>(_ token: CancellationToken, _ work: () throws -> T) throws -> T? {
        let before = (refused: refused, departures: front.departures)
        state.withLock {
            if !$0.isActive || $0.isShort { token.cancel() }
            $0.running = token
        }
        defer { state.withLock { $0.running = nil } }
        do {
            let result = try work()
            return refused == before.refused ? result : nil
        } catch {
            guard !token.isCancelled, refused == before.refused, front.departures == before.departures else { return nil }
            throw error
        }
    }
}

extension ModelStore {
    /// Whether a stronger model is right on this chip. It is tried once before its first use, which only an app in front can do.
    func proves(_ model: LocalModel) async -> Bool {
        let chip = GraphicsChip(for: model)
        if isReady(model.id), chip.front.allows {
            await prove(model) { file in
                guard chip.front.allows else { return nil }
                let token = CancellationToken()
                return try chip.attempt(token) { try LocalSpeech.isRight(model, at: file, token, on: GraphicsChip.options) }
            }
        }
        return isReady(model.id) && verdict(model) == true && !isBroken(model)
    }
}

extension PhoneModel {
    /// All that can write down a recording on this phone, and what else of the kind takes up room.
    var speechModels: [LocalModel] {
        let memory = ProcessInfo.processInfo.physicalMemory, small = models.wanted(.live)
        return LocalModel.all.filter { $0.role != .diarize && ($0 == small || StrongSpeech.fits($0.id, memory) || models.isReady($0.id)) }
    }

    var speakerModels: [LocalModel] {
        let wanted = models.wanted(.speakers)
        return LocalModel.all.filter { $0.role == .diarize && ($0 == wanted || models.isReady($0.id)) }
    }

    /// The stronger model for recordings; nil when the one of the live transcript writes them too. Until the user chooses, one that is here
    /// is there to be used.
    var strongSpeech: LocalModel? {
        let chosen = settings.engines.first, here = speechModels.filter { StrongSpeech.models[$0.id] != nil && models.isReady($0.id) }
        return here.first { $0.id == chosen } ?? (chosen == models.wanted(.live).id ? nil : here.first)
    }

    func proveStrong() async { if let strongSpeech { _ = await models.proves(strongSpeech) } }
}

/// The two models that hear a recording on an iPhone, each loaded when its turn first comes.
private final class PhoneEars: PhraseModel {
    private let strongFile: URL?, smallFile: URL, chip: GraphicsChip, job: CancellationToken
    private var strong: (model: any PhraseModel, token: CancellationToken)?
    private var small: (any PhraseModel)?
    private(set) var turns = PhraseTurns()

    init(strong: URL?, small: URL, chip: GraphicsChip, job: CancellationToken) {
        (strongFile, smallFile, self.chip, self.job) = (strong, small, chip, job)
    }

    func text(of sound: [Int16], in language: String?) throws -> String {
        try turns.hear({ chip.front }, strong: { strongText(of: sound, in: language) }) {
            if job.isCancelled { throw CancellationError() }
            // Its memory goes while the app is away, or iOS would end the app first.
            if !chip.front.allows { strong = nil }
            if small == nil { small = try LocalSpeech.phrases(smallFile, job) }
            return try small!.text(of: sound, in: language)
        }
    }

    private func strongText(of sound: [Int16], in language: String?) -> String? {
        guard let strongFile, !job.isCancelled, !chip.tries.endedTheApp else { return nil }
        let token = strong?.token ?? CancellationToken()
        do {
            let text = try chip.attempt(token) {
                let model = try strong?.model ?? chip.tries.count { try LocalSpeech.phrases(strongFile, token, on: GraphicsChip.options) }
                strong = (model, token)
                return try model.text(of: sound, in: language)
            }
            if let text { return text }
        } catch { log.error("\(strongFile.lastPathComponent): \(error)") }
        strong = nil
        return nil
    }
}

enum PhoneSpeech {
    /// Writes down a recording: with the strong model, when there is one, while the app is in front, and with the small one while it is not.
    static func transcribe(_ audio: [Int16], _ map: SpeechMap, strong: URL?, small: URL, chip: GraphicsChip, languages: [String],
                           progress: @escaping LocalSpeech.Progress) async throws -> (words: [SpokenWord], turns: PhraseTurns) {
        try await withTaskCancellationHandler {
            try await LocalSpeech.stoppable { job in
                let ears = PhoneEars(strong: strong, small: small, chip: chip, job: job)
                let words = try LocalSpeech.transcribe(audio, map, hearing: ears, languages: languages, progress: progress)
                return (words, ears.turns)
            }
        } onCancel: { chip.stop() }
    }
}

#if DEBUG
    /// `QUORUM_SCREEN=speech` on a device: fetches what is missing and has both models write down three minutes of the clip with two
    /// voices. Lines that begin with `SPEECH` say what it cost. The app has to stay in front.
    @MainActor
    enum SpeechTrial {
        static func run(_ model: PhoneModel) {
            UIApplication.shared.isIdleTimerDisabled = true
            Task {
                do { try await measure(model.models) } catch { print("SPEECH failed:", error) }
                print("SPEECH done")
                exit(0)
            }
        }

        private static func measure(_ models: ModelStore) async throws {
            print("SPEECH memory of this phone:", ProcessInfo.processInfo.physicalMemory)
            let strong = LocalModel.with("cohere-2-compact")
            for one in [models.wanted(.live), strong] where !models.isReady(one.id) {
                models.download(one)
                while case .downloading(let done) = models.status[one.id] {
                    print("SPEECH fetching \(one.id): \(Int(done * 100))%")
                    try await Task.sleep(for: .seconds(10))
                }
                if case .failed(let why) = models.status[one.id] { throw ServiceError(why) }
            }
            guard let small = await models.settled(.live) else { throw ServiceError("no small model") }
            _ = await models.proves(strong)
            print("SPEECH strong model right on this chip:", models.verdict(strong).map { "\($0)" } ?? "unknown")

            guard let clip = Bundle.main.url(forResource: "two-voices", withExtension: "wav", subdirectory: "SelfCheck") else { throw CocoaError(.fileNoSuchFile) }
            let once = try Wav.read(clip)
            let samples = Array([[Int16]](repeating: once, count: sampleRate * 180 / once.count + 1).joined())
            let seconds = Double(samples.count) / Double(sampleRate), chip = GraphicsChip(for: strong)
            for (one, options) in [(strong, GraphicsChip.options), (small, LocalSpeech.chip)] {
                let file = models.path(one)
                let refused = chip.refused
                let result = try await ModelQueue.shared.run {
                    try await offMain {
                        let peak = OSAllocatedUnfairLock(initialState: footprint())
                        let watch = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
                        watch.schedule(deadline: .now(), repeating: .milliseconds(50))
                        watch.setEventHandler { peak.withLock { $0 = max($0, footprint()) } }
                        watch.resume()
                        defer { watch.cancel() }
                        let clock = ContinuousClock(), map = try LocalSpeech.speech(in: samples)
                        var audio = samples
                        map.cut(&audio)
                        var start = clock.now
                        let ears = try LocalSpeech.phrases(file, on: options)
                        let load = (clock.now - start) / .seconds(1)
                        start = clock.now
                        let words = try LocalSpeech.transcribe(audio, map, hearing: ears, languages: ["vi"]) { _ in }
                        let work = (clock.now - start) / .seconds(1)
                        return (load: load, work: work, peak: peak.withLock { $0 }, text: words.map(\.text).joined(separator: " "))
                    }
                }
                print("SPEECH \(one.id) load \(String(format: "%.1f", result.load)) s, work \(String(format: "%.1f", result.work)) s for \(Int(seconds)) s of sound, "
                    + "\(String(format: "%.1f", seconds / result.work)) times real time, peak footprint \(result.peak >> 20) MB, refused \(chip.refused - refused)")
                print("SPEECH \(one.id) text: \(result.text)")
            }
        }

        /// What iOS counts against the app.
        private nonisolated static func footprint() -> UInt64 {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
            }
            return status == KERN_SUCCESS ? info.phys_footprint : 0
        }
    }
#endif
