import AVFoundation
import CoreML
import Foundation
import NaturalLanguage
import NeuralSpeech
import QuorumCore
import TranscribeCpp
import os

struct LocalModel: Identifiable, Hashable {
    enum Role { case transcribe, live, diarize }
    var id: String
    var name: String
    var files: ModelFiles
    /// Of its own, below the folder of all models, when it has several files.
    var folder: String?
    var role = Role.transcribe
    /// Not offered to new users.
    var isRetired = false
    /// Hears one sentence at a time, because it writes only one language per piece of audio.
    var byPhrase = false
    /// How much it gets wrong, in percent, for comparing it with others of its role: words of 240 clips of Vietnamese, measured on a Mac
    /// (docs/models.md), or time of 16 English meetings (AMI), as its makers give it. Nil where nobody measured it on the same sound.
    var errors: Double?

    /// "3.8% of words wrong"
    var score: String? {
        errors.map {
            let share = ($0 / 100).formatted(.percent.precision(.fractionLength(1)).locale(L10n.locale))
            return role == .diarize ? tr("\(share) of the time wrong") : tr("\(share) of words wrong")
        }
    }

    var bytes: Int64 { files.bytes }

    var note: String {
        switch id {
        case "cohere-2": tr("The full version, for Macs with 24 GB or more. No more accurate than Balanced in our tests.")
        case "cohere-2-compact": tr("Accurate, also when languages are mixed. The right one for most Macs.")
        case "cohere-2-nano": tr("Fast and small, but it gets more words wrong.")
        case "whisper-turbo": tr("An older model that is no longer offered. Yours keeps working.")
        case "cohere-2-nano-ane": tr("For the live transcript. Runs on the Neural Engine, so the graphics chip stays free and the battery lasts longer.")
        case "nemotron-3-ane": tr("Tells apart up to 8 people on the other side of a call. Runs on the Neural Engine.")
        case "sortformer": tr("Tells apart up to 4 people on the other side of a call")
        default: tr("Tells apart up to 8 people on the other side of a call")
        }
    }

    /// One file for transcribe.cpp, which runs it on Metal.
    private static func gguf(_ id: String, _ name: String, _ repo: String, _ file: String, _ bytes: Int64, _ sha256: String,
                             role: Role = .transcribe, isRetired: Bool = false, byPhrase: Bool = false, errors: Double? = nil) -> LocalModel {
        LocalModel(id: id, name: name, files: ModelFiles(source: URL(string: "https://huggingface.co/handy-computer/\(repo)/resolve/main")!,
                                                         files: [.init(file, bytes, sha256)]), role: role, isRetired: isRetired, byPhrase: byPhrase, errors: errors)
    }

    static let all = [
        gguf("cohere-2", "Cohere Transcribe 2", "cohere-transcribe-2.0-gguf", "cohere-transcribe-2.0-Q8_0.gguf",
             2_352_361_856, "5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca", byPhrase: true, errors: 3.8),
        gguf("cohere-2-compact", "Cohere Transcribe 2 Compact", "cohere-transcribe-2.0-gguf", "cohere-transcribe-2.0-Q4_K_M.gguf",
             1_404_711_296, "27ce7f9d9a69bf00353e8d69a17a4a79f070fad993a3e836ab76514589da8890", byPhrase: true, errors: 3.8),
        gguf("cohere-2-nano", "Cohere Transcribe 2 Nano", "cohere-transcribe-2.0-nano-gguf", "cohere-transcribe-2.0-nano-Q8_0.gguf",
             527_797_280, "2afb16bce03e75f2c25aefc3dbc0eaba8734a98a6ddb3bba50147d6b6fcbcd89", byPhrase: true, errors: 6.3),
        gguf("whisper-turbo", "Whisper large-v3-turbo", "whisper-large-v3-turbo-gguf", "whisper-large-v3-turbo-Q8_0.gguf",
             886_381_728, "257aa7ec9121c22c167d5e2c49e3e76b4ba0e6e27ebc13074eba0a80f8190220", isRetired: true),
        LocalModel(
            id: ModelJob.live.neural, name: "Cohere Transcribe 2 Nano (Neural Engine)",
            files: ModelFiles(
                source: URL(string: "https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/resolve/e7abe35295a4d6e7cea3d8c81655f7223f10b31f/q8")!,
                files: [
                    .init("vocab.json", 322_131, "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
                    .init("cohere_cross_kv.mlmodelc/analytics/coremldata.bin", 243, "d0a57fa09e967b8dc6cf4c7eee3f18573851e5fad59f88ec8d9342c87e544393"),
                    .init("cohere_cross_kv.mlmodelc/coremldata.bin", 708, "31d91870cebca71a254aaac74d610a9bfb5255a69e35314b0c4acaf1979fdf56"),
                    .init("cohere_cross_kv.mlmodelc/metadata.json", 4245, "1a6b24a3e0a9061e104950c7cb67f4aba648f8318973b8477b7ed9abc6392bff"),
                    .init("cohere_cross_kv.mlmodelc/model.mil", 22127, "3da561cffc85ae35d080fd3183a937de2d68f98b15a1b5904d47cc5bb928ed9f"),
                    .init("cohere_cross_kv.mlmodelc/weights/weight.bin", 16_781_184, "9bb78b81803bcbf2e4d194dfebf2e84a96359fc56d94404bab3a80b661d328d7"),
                    .init("cohere_decoder_cache_external_v5_int8.mlmodelc/analytics/coremldata.bin", 243, "d2db31cba9f1bce69328b494634b0e600c0d3edd6839821d4a143357711fafd3"),
                    .init("cohere_decoder_cache_external_v5_int8.mlmodelc/coremldata.bin", 1351, "a9135d4ea66cc3b0458b91426fd82e574e973ce25ffeb974c14db90043fe8725"),
                    .init("cohere_decoder_cache_external_v5_int8.mlmodelc/metadata.json", 11006, "2b476dae224f26b5ce2b997e81d6426283435165667e347132ac453c19870395"),
                    .init("cohere_decoder_cache_external_v5_int8.mlmodelc/model.mil", 186_523, "96d840cbd1117078d602cf2b6015b641f9369322c4acd78f0f2d3f693aed0f86"),
                    .init("cohere_decoder_cache_external_v5_int8.mlmodelc/weights/weight.bin", 75_859_328, "1151b9245a6a68e1fd2479805e6032943ba20e9903d53ec54442602010cf728b"),
                    .init("cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", 243, "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
                    .init("cohere_encoder_v3.mlmodelc/coremldata.bin", 758, "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
                    .init("cohere_encoder_v3.mlmodelc/metadata.json", 3600, "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
                    .init("cohere_encoder_v3.mlmodelc/model.mil", 1_276_775, "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
                    .init("cohere_encoder_v3.mlmodelc/weights/weight.bin", 359_977_728, "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
                ]),
            folder: "cohere-transcribe-2.0-nano-neural", role: .live, errors: 6.3),
        LocalModel(
            id: ModelJob.speakers.neural, name: "Nemotron 3 Diarization (Neural Engine)",
            files: ModelFiles(
                source: URL(string: "https://huggingface.co/FluidInference/nemotron-3-diarization-coreml/resolve/25a90f97f254428d4b30374b76af9c74fdee8327")!,
                files: [
                    .init("learnable_sil_emb.bin", 2048, "d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7"),
                    .init("monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/analytics/coremldata.bin", 243, "a71e06616a3ae7bddef06ce5dfc7fe523a286e489f63a8da2fc4f1e940d560a4"),
                    .init("monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/coremldata.bin", 758, "ebcca7245d8d774305752b9f2b79433ad1858f8a06df3b326e0ae6305d981d25"),
                    .init("monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/model.mil", 502_794, "e7c029a46d9f327bec4c47fc34e5d32ee2cec9ce596950af0c403d05146b4ead"),
                    .init("monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/weights/weight.bin", 198_590_592, "e8c90d2d0e16787a420de6805fd5b7a95c116fac0163208b5bc4d8a9ae459ca4"),
                ]),
            folder: "nemotron-3-diarization-neural", role: .diarize, errors: 9.4),
        // For chips whose Neural Engine gets the one above wrong.
        gguf("nemotron-3", "Nemotron 3 Diarization", "Nemotron-3-Diarization-gguf", "Nemotron-3-Diarization-Q8_0.gguf",
             108_664_384, "8bb6dbb3de10c94f2b413e83e0219f6a7c4a86e3a9be3074e2b46e17b9770028", role: .diarize, isRetired: true, errors: 9.2),
        // What version 0.2 used. It works until a new one is here.
        gguf("sortformer", "Sortformer", "diar_streaming_sortformer_4spk-v2.1-gguf", "diar_streaming_sortformer_4spk-v2.1-Q8_0.gguf",
             139_310_336, "a5dacdc650790266c7a362e54e6bf51952015487edaa606c4e11632bc32442a9", role: .diarize, isRetired: true),
    ]

    static func with(_ id: String) -> LocalModel { all.first { $0.id == id }! }
}

/// How many times in a row the app ended while it tried a model for the first time. Core ML crashes on what it cannot digest, and the next
/// start must not walk into that for ever.
struct LoadTries: @unchecked Sendable {
    // Safe on any thread, as its documentation says; only not marked so.
    private let defaults: UserDefaults
    private let key: String

    @MainActor init(_ id: String) { (defaults, key) = (.quorum, "tries.\(id)") }

    var endedTheApp: Bool { defaults.integer(forKey: key) >= 2 }

    /// Runs `work`, which loads the model, and notes that it is under way, in case the app does not come back from it.
    func count<T>(_ work: () throws -> T) rethrows -> T {
        defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
        defer { clear() }
        return try work()
    }

    func clear() { defaults.removeObject(forKey: key) }
}

/// Downloads models, knows which are ready, and tries the ones for the Neural Engine on this chip before they are used.
@MainActor @Observable
final class ModelStore {
    enum Status: Equatable { case missing, downloading(Double), ready, failed(String) }

    private(set) var status: [String: Status] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    let folder: URL
    /// A model was downloaded, or found right for this chip.
    @ObservationIgnored var becameReady: () -> Void = {}
    /// Times real time in the last meeting, by model.
    private var measured: [String: Double]

    private var neural = NeuralModels()
    /// Models being tried on this chip.
    private var checks: [String: (task: Task<Void, Never>, atOnce: Bool)] = [:]
    /// Verdicts are of this chip: settings may move to another Mac.
    @ObservationIgnored private let verdictsKey = "neural.\(Capability.here(onPower: true).chip)"
    /// Models for Metal whose work the Neural Engine took over.
    private var replaced: Set<String> { didSet { UserDefaults.quorum.set(replaced.sorted(), forKey: "replacedModels") } }
    /// A debug run may borrow the model folder of the real app, which has to stay as it is.
    let isBorrowed: Bool

    init(folder: URL) {
        self.folder = folder
        measured = UserDefaults.quorum.dictionary(forKey: "speeds") as? [String: Double] ?? [:]
        replaced = Set(UserDefaults.quorum.stringArray(forKey: "replacedModels") ?? [])
        #if DEBUG
            isBorrowed = ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil && (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path)) != nil
        #else
            isBorrowed = false
        #endif
        neural.verdicts = UserDefaults.quorum.dictionary(forKey: verdictsKey) as? [String: Bool] ?? [:]
        for model in LocalModel.all { status[model.id] = model.files.isComplete(in: place(model)) ? .ready : .missing }
    }

    /// Where the files of a model go.
    private func place(_ model: LocalModel) -> URL { model.folder.map { folder.appending(path: $0) } ?? folder }
    /// What `LocalSpeech` opens: the file, or the folder of a model for the Neural Engine.
    func path(_ model: LocalModel) -> URL { folder.appending(path: model.folder ?? model.files.files[0].path) }
    func isReady(_ id: String) -> Bool { status[id] == .ready }
    var downloaded: Set<String> { Set(status.filter { $0.value == .ready }.keys) }

    /// What a page of models shows: the choices of today, older ones the user has, and what this chip needs instead.
    var offered: [LocalModel] {
        let needed = Set(ModelJob.all.map { wanted($0).id })
        return LocalModel.all.filter { !$0.isRetired || isReady($0.id) || needed.contains($0.id) }
    }

    /// "About 3 min for an hour of speech": as it was in the last meeting, before that an estimate from the chip.
    func speedText(_ model: LocalModel, on mac: Capability) -> String? {
        guard let pace = ModelChoice.pace[model.id] else { return nil }
        let minutes = max(Int((60 / (measured[model.id] ?? pace * mac.speed)).rounded()), 1)
        return measured[model.id] == nil ? tr("About \(minutes) min for an hour of speech, estimated for this Mac") : tr("\(minutes) min for an hour of speech, measured on this Mac")
    }

    /// `audio` seconds of speech took `seconds`, loading included. Less than a minute says nothing.
    func ran(_ id: String, audio: Double, in seconds: Double) {
        guard audio >= 60, seconds > 0 else { return }
        measured[id] = audio / seconds
        UserDefaults.quorum.set(measured, forKey: "speeds")
    }

    // MARK: Neural Engine or Metal

    private var known: NeuralModels {
        var known = neural
        known.downloaded = downloaded
        return known
    }

    /// The model that does a job now. With `now` it has to begin within seconds.
    func serving(_ job: ModelJob, now: Bool = false) -> LocalModel? { known.serving(job, now: now).map(LocalModel.with) }
    /// The model to have for a job on this chip.
    func wanted(_ job: ModelJob) -> LocalModel { .with(known.wanted(job)) }

    /// What the page of models says about a model for the Neural Engine that is not simply in use.
    func trouble(_ model: LocalModel) -> String? {
        if checks[model.id] != nil { return tr("Being prepared for this Mac…") }
        if neural.verdicts[model.id] == false { return tr("The Neural Engine of this Mac gets this model wrong, so the graphics chip (Metal) does its work.") }
        if neural.broken.contains(model.id) { return tr("The Neural Engine could not load this model, so the graphics chip (Metal) does its work. Quorum tries again at its next start.") }
        return nil
    }

    /// Brings the model wanted for a job, quietly while another one does the work.
    func bring(_ job: ModelJob) {
        let model = wanted(job)
        if isReady(model.id) { check(job) } else { download(model, quietly: serving(job) != nil) }
    }

    /// At the start of the app: loads the models that must be there at once, and brings the new ones to users of the old ones.
    func renew(_ jobs: [ModelJob]) {
        for job in jobs {
            if isReady(job.neural) {
                // Speakers are told apart after a meeting, when a slow load costs nobody anything.
                if job == .live || neural.verdicts[job.neural] == nil { check(job) }
            } else if serving(job) != nil, let next = known.missing(job) { download(.with(next), quietly: true) }
        }
    }

    /// Tries the model for the Neural Engine on this chip and has macOS translate it, which takes half a minute the first time. That waits
    /// for the end of a call, unless somebody waits for the model: `atOnce`.
    func check(_ job: ModelJob, atOnce: Bool = false) {
        let model = LocalModel.with(job.neural)
        guard known.needsCheck(job), checks[model.id].map({ atOnce && !$0.atOnce }) ?? true else { return }
        checks[model.id]?.task.cancel()
        let folder = path(model), tries = LoadTries(model.id)
        guard !tries.endedTheApp else {
            tries.clear()
            return settle(job, false)
        }
        let work: @Sendable () throws -> Bool = { try tries.count { try LocalSpeech.isRight(model, at: folder) } }
        let task = Task {
            var isRight: Bool?
            do { isRight = atOnce ? try await offMain(work) : try await ModelQueue.shared.run { try await offMain(work) } } catch {
                Logger(subsystem: "vn.io.kyng.quorum", category: "models").error("\(model.id): \(error)")
            }
            // Somebody could not wait and began anew.
            guard !Task.isCancelled else { return }
            checks[model.id] = nil
            settle(job, isRight)
        }
        checks[model.id] = (task, atOnce)
    }

    /// The app ends by itself: a try that this cuts off is no crash.
    func quit() { for id in ModelJob.all.map(\.neural) + StrongSpeech.models.keys { LoadTries(id).clear() } }

    #if os(iOS)
        func verdict(_ model: LocalModel) -> Bool? { neural.verdicts[model.id] }
        func isBroken(_ model: LocalModel) -> Bool { neural.broken.contains(model.id) }
        func isProving(_ model: LocalModel) -> Bool { checks[model.id] != nil }

        /// Tries a model that no job depends on, once on this chip. `hears` is nil when the try says nothing either way.
        func prove(_ model: LocalModel, _ hears: @escaping @Sendable (URL) throws -> Bool?) async {
            let id = model.id, tries = LoadTries(id)
            if tries.endedTheApp {
                tries.clear()
                return record(id, false)
            }
            if checks[id] == nil {
                guard isReady(id), neural.verdicts[id] == nil, !neural.broken.contains(id) else { return }
                let file = path(model)
                checks[id] = (Task {
                    let result: Result<Bool?, any Error>
                    do { result = .success(try await ModelQueue.shared.run { try await offMain { try tries.count { try hears(file) } } }) } catch { result = .failure(error) }
                    checks[id] = nil
                    // Deleted meanwhile.
                    guard isReady(id) else { return }
                    switch result {
                    case .success(let isRight?): record(id, isRight)
                    case .success(nil): break
                    case .failure(let error):
                        Logger(subsystem: "vn.io.kyng.quorum", category: "models").error("\(id): \(error)")
                        neural.broken.insert(id)
                    }
                }, false)
            }
            await checks[id]?.task.value
        }
    #endif

    private func record(_ id: String, _ isRight: Bool) {
        neural.verdicts[id] = isRight
        UserDefaults.quorum.set(neural.verdicts, forKey: verdictsKey)
    }

    /// `isRight` is nil when the model could not be loaded.
    private func settle(_ job: ModelJob, _ isRight: Bool?) {
        if let isRight {
            if isRight, neural.verdicts[job.neural] == nil { replaced.formUnion(job.metal.filter(isReady)) }
            record(job.neural, isRight)
        }
        switch isRight {
        case true?: neural.warm.insert(job.neural)
        case false?: delete(.with(job.neural))
        case nil: neural.broken.insert(job.neural)
        }
        #if os(iOS)
            // It is tried again at the next start; a large download nobody asked for would not be quicker.
            let replaces = isRight == false
        #else
            let replaces = isRight != true
        #endif
        if replaces, let next = known.missing(job) {
            download(.with(next), quietly: serving(job) != nil)
            // The other model is fine and may load the next time.
            if isRight == nil { replaced.insert(next) }
        }
        becameReady()
    }

    /// The model for a job, after a check that is under way when there is no other one.
    func settled(_ job: ModelJob) async -> LocalModel? {
        if serving(job) == nil {
            check(job)
            await checks[job.neural]?.task.value
        }
        return serving(job)
    }

    // MARK: Files

    func download(_ model: LocalModel, quietly: Bool = false) {
        guard tasks[model.id] == nil else { return }
        replaced.remove(model.id)
        status[model.id] = .downloading(0)
        tasks[model.id] = Task {
            do {
                let downloader = Downloader(configuration: {
                    let configuration = URLSessionConfiguration.ephemeral
                    configuration.allowsExpensiveNetworkAccess = !quietly
                    return configuration
                })
                try await model.files.fetch(into: place(model), with: downloader) { [weak self] done in
                    Task { @MainActor in
                        if case .downloading = self?.status[model.id] { self?.status[model.id] = .downloading(done) }
                    }
                }
                status[model.id] = .ready
                for job in ModelJob.all {
                    if job.neural == model.id { check(job) }
                    // On a chip that stays with Metal the best of its models replaces the older ones.
                    if job.metal[0] == model.id, job.metal.count > 1 { job.metal.dropFirst().filter(isReady).forEach { delete(.with($0)) } }
                }
                becameReady()
            } catch {
                status[model.id] = Task.isCancelled ? .missing : .failed(error.localizedDescription)
            }
            tasks[model.id] = nil
        }
    }

    func cancel(_ model: LocalModel) { tasks[model.id]?.cancel() }

    /// Models that can go because the Neural Engine does their work.
    var outdated: [LocalModel] {
        ModelJob.all.filter { serving($0, now: $0 == .live)?.id == $0.neural }.flatMap(\.metal).filter(replaced.contains).map(LocalModel.with)
    }

    /// Not outdated after all.
    func keep(_ model: LocalModel) { replaced.remove(model.id) }

    func delete(_ model: LocalModel) {
        guard !isBorrowed else { return }
        try? FileManager.default.removeItem(at: path(model))
        status[model.id] = .missing
        neural.warm.remove(model.id)
        replaced.remove(model.id)
    }
}

/// A speech model that hears one phrase at a time. One thread uses it.
protocol PhraseModel: AnyObject {
    /// Without a language it finds it by itself.
    func text(of sound: [Int16], in language: String?) throws -> String
}

private final class MetalPhrases: PhraseModel {
    private let session: Session

    init(_ file: URL, _ token: CancellationToken, on options: ModelOptions) throws {
        session = try Model(path: file.path, options: options).session()
        session.setCancellationToken(token)
    }

    func text(of sound: [Int16], in language: String?) throws -> String {
        do { return try session.run(Wav.floats(sound), options: RunOptions(language: language)).text } catch let error as TranscribeError where error.isTruncated {
            return error.partial?.text ?? ""
        }
    }
}

private final class NeuralPhrases: PhraseModel {
    private let model: CohereNano, token: CancellationToken

    init(_ folder: URL, _ token: CancellationToken) throws {
        model = try CohereNano(folder: folder)
        self.token = token
    }

    func text(of sound: [Int16], in language: String?) throws -> String { try model.transcribe(sound, language: language) { [token] in token.isCancelled } }
}

/// Speech models on this Mac. Every call blocks; run it off the main thread.
enum LocalSpeech {
    typealias Progress = @Sendable (Double) -> Void

    /// Runs blocking calls of this enum so that cancelling the task stops the model at its next step.
    static func stoppable<T: Sendable>(_ work: @escaping @Sendable (CancellationToken) throws -> T) async throws -> T {
        let token = CancellationToken()
        return try await withTaskCancellationHandler {
            do { return try await offMain { try work(token) } } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: { token.cancel() }
    }

    /// A small model: on the CPU it takes a thousandth of a core for each side, a quarter of the time the GPU needs for such small
    /// pieces, and the GPU can sleep.
    static func detector() throws -> Model {
        guard let file = Bundle.main.url(forResource: "silero-vad-v6.2-F32", withExtension: "gguf") else {
            throw ServiceError(tr("Quorum is missing its speech detector. Install Quorum again."))
        }
        return try Model(path: file.path, options: ModelOptions(backend: .cpu))
    }

    /// How sure the detector must be that a moment is speech. At its usual 0.5 a quiet or distant person was cut out before any model heard
    /// them; at 0.2 the bench lost a third as many sentences, and fans, streets and music still count as silence.
    private static let speechFrom = 0.2, clearFrom = 0.5

    /// Where somebody speaks.
    static func speech(in samples: [Int16], token: CancellationToken = .init()) throws -> SpeechMap {
        let session = try detector().vadSession()
        session.setCancellationToken(token)
        // Ten minutes at a time keeps the float copy small.
        let step = sampleRate * 600
        var found: [[Range<Int>]] = [[], []]
        for from in stride(from: 0, to: samples.count, by: step) {
            let part = Wav.floats(samples[from..<min(from + step, samples.count)])
            for (i, threshold) in [speechFrom, clearFrom].enumerated() {
                found[i] += try session.run(part, options: VadOptions(threshold: threshold)).segments.map { from + Int($0.startSample)..<from + Int($0.endSample) }
            }
        }
        return SpeechMap(speech: found[0], clear: found[1], total: samples.count)
    }

    /// A file runs on Metal, a folder on the Neural Engine.
    private static func isNeural(_ model: URL) -> Bool { model.pathExtension != "gguf" }

    /// Ready to hear a phrase at once.
    static func phrases(_ model: URL, _ token: CancellationToken = .init(), on options: ModelOptions = chip) throws -> any PhraseModel {
        let phrases: any PhraseModel = isNeural(model) ? try NeuralPhrases(model, token) : try MetalPhrases(model, token, on: options)
        // The first run compiles the shaders or fills the chip, which takes longer than a phrase.
        _ = try phrases.text(of: [Int16](repeating: 0, count: sampleRate), in: nil)
        return phrases
    }

    /// Whether a model for the Neural Engine gives the right answer on this chip.
    static func isRight(_ model: LocalModel, at folder: URL, _ token: CancellationToken = .init(), on options: ModelOptions = chip) throws -> Bool {
        guard let file = Bundle.main.url(forResource: "two-voices", withExtension: "wav", subdirectory: "SelfCheck") else { throw CocoaError(.fileNoSuchFile) }
        let sound = try Wav.read(file)
        return model.role == .diarize ? SelfCheck.tellsApart(try diarize(sound, model: folder))
            : SelfCheck.hears(try phrases(folder, token, on: options).text(of: sound, in: "vi"))
    }

    /// Where a model runs that is not for the Neural Engine, unless said otherwise. iOS ends the graphics work of an app that is not in front.
    #if os(iOS)
        static let chip = ModelOptions(backend: .cpu)
    #else
        static let chip = ModelOptions()
    #endif

    static func diarize(_ samples: [Int16], model: URL, token: CancellationToken = .init()) throws -> [SpeakerSpan] {
        // This one looks between its steps whether the task was cancelled.
        if isNeural(model) { return try Nemotron3(folder: model).diarize(samples).map { SpeakerSpan(speaker: $0.speaker, t0: $0.t0, t1: $0.t1) } }
        let model = try Model(path: model.path, options: chip), nemotron = DiarizeExtension.nemotron3Diar(.init(preset: .veryHighLatency))
        let family = model.accepts(nemotron) ? nemotron : .sortformer(.init(preset: .veryHighLatency))
        let session = try model.diarizeSession()
        session.setCancellationToken(token)
        return try session.run(Wav.floats(samples), options: DiarizeOptions(family: family))
            .map { SpeakerSpan(speaker: Int($0.speakerId), t0: Double($0.t0Ms) / 1000, t1: Double($0.t1Ms) / 1000) }
    }

    static func transcribe(_ tracks: [(audio: [Int16], map: SpeechMap)], model: URL, byPhrase: Bool, languages: [String],
                           vocabulary: [String], token: CancellationToken = .init(), progress: Progress) throws -> [[SpokenWord]] {
        let model = try Model(path: model.path), session = try model.session()
        session.setCancellationToken(token)
        let kind: TimestampKind = try model.capabilities.maxTimestampKind == .segment ? .segment : .word
        var options = RunOptions(timestamps: kind, language: languages.count == 1 ? languages[0] : nil)
        if model.supports(.vocabulary) {
            options.vocabulary = vocabulary
        } else if model.supports(.initialPrompt), !vocabulary.isEmpty {
            options.family = .whisper(.init(initialPrompt: vocabulary.joined(separator: ", ")))
        }
        func hear(_ audio: [Int16], _ part: Range<Int>) throws -> [SpokenWord] {
            try Loops.hear(audio, part) { piece in
                try Task.checkCancellation()
                do { return (words(try session.run(Wav.floats(piece), options: options)), false) } catch let error as TranscribeError where error.isTruncated {
                    // One piece that got stuck must not cost the whole meeting.
                    guard let partial = error.partial else { throw error }
                    return (words(partial), true)
                }
            }
        }

        let total = Double(max(tracks.reduce(0) { $0 + $1.audio.count }, 1))
        var done = 0
        var heard = try tracks.map { audio, map in
            try (byPhrase ? map.phrases() : map.parts(of: audio, seconds: 120)).map { part in
                let words = try hear(audio, part)
                done += part.count
                progress(Double(done) / total)
                return (part: part, words: words)
            }
        }
        // A word or two is too little to tell a language by, so an "ồ" comes back in French. Short pieces, and pieces in a language nobody
        // speaks here, are heard again in the one they speak most; English terms survive that.
        func text(_ words: [SpokenWord]) -> String { words.map(\.text).joined(separator: " ") }
        if languages.count > 1, let main = TextLanguage.main(heard.joined().map { text($0.words) }, of: languages) {
            options.language = main
            for (t, pieces) in heard.enumerated() {
                for (i, piece) in pieces.enumerated() where !TextLanguage.fits(text(piece.words), piece.part.count < sampleRate * 5 / 2 ? [main] : languages) {
                    heard[t][i].words = try hear(tracks[t].audio, piece.part)
                }
            }
        }
        return zip(tracks, heard).map { track, pieces in pieces.flatMap { track.map.original($0.words) } }
    }

    #if os(iOS)
        /// A whole recording, phrase by phrase: see `PhoneSpeech`.
        static func transcribe(_ audio: [Int16], _ map: SpeechMap, hearing model: any PhraseModel, languages: [String], progress: Progress) throws -> [SpokenWord] {
            let parts = map.phrases(of: audio, longest: 30)
            func hear(_ part: Range<Int>, _ language: String?) throws -> [SpokenWord] {
                try Loops.hear(audio, part) { piece in
                    try Task.checkCancellation()
                    let text = try model.text(of: Array(piece), in: language)
                    return (Turns.words(of: text, t0: 0, t1: Double(piece.count) / Double(sampleRate)), false)
                }
            }
            func text(_ words: [SpokenWord]) -> String { words.map(\.text).joined(separator: " ") }
            let only = languages.count == 1 ? languages[0] : nil
            var heard: [[SpokenWord]] = []
            for part in parts {
                heard.append(try hear(part, only))
                progress(Double(part.upperBound) / Double(max(audio.count, 1)))
            }
            // As above: short pieces, and pieces in a language nobody speaks here, are heard again in the main one.
            if languages.count > 1, let main = TextLanguage.main(heard.map(text), of: languages) {
                for (i, part) in parts.enumerated() where !TextLanguage.fits(text(heard[i]), part.count < sampleRate * 5 / 2 ? [main] : languages) {
                    heard[i] = try hear(part, main)
                }
            }
            return map.original(heard.flatMap(\.self))
        }
    #endif

    private static func words(_ t: TranscribeCpp.Transcript) -> [SpokenWord] {
        guard t.words.isEmpty else {
            return t.words.compactMap {
                let text = $0.text.trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : SpokenWord(text, Double($0.t0Ms) / 1000, Double($0.t1Ms) / 1000)
            }
        }
        return t.segments.flatMap { Turns.words(of: $0.text, t0: Double($0.t0Ms) / 1000, t1: Double($0.t1Ms) / 1000) }
    }
}

/// Which language a transcribed piece is in; not every engine says.
enum TextLanguage {
    static func shares(_ text: String) -> [String: Double] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return Dictionary(recognizer.languageHypotheses(withMaximum: 12).map { (String($0.key.rawValue.prefix(2)), $0.value) }, uniquingKeysWith: +)
    }

    static func fits(_ text: String, _ languages: [String]) -> Bool {
        let shares = shares(text)
        return languages.reduce(0) { $0 + shares[$1, default: 0] } >= 0.2
    }

    /// The language most of the text is in, unless the meeting is split about evenly.
    static func main(_ pieces: [String], of languages: [String]) -> String? {
        var amount: [String: Double] = [:]
        for text in pieces { for (language, share) in shares(text) { amount[language, default: 0] += share * Double(text.count) } }
        let ranked = languages.map { ($0, amount[$0, default: 0]) }.sorted { $0.1 > $1.1 }
        guard let first = ranked.first, first.1 > 0, first.1 >= 0.6 * ranked.reduce(0, { $0 + $1.1 }) else { return nil }
        return first.0
    }
}

/// Turns speech into a vector that says whose voice it is (WeSpeaker ResNet34). On the Neural Engine alone it is a little faster
/// than with the GPU in play, takes 23 instead of 83 MB, and leaves the GPU to the speech model.
final class VoiceprintModel {
    /// The model always hears ten seconds, and weighs 589 moments of them.
    private static let window = sampleRate * 10, moments = 589
    private let features: MLModel, network: MLModel, weights: MLMultiArray

    init(units: MLComputeUnits = .cpuAndNeuralEngine) throws {
        guard let folder = Bundle.main.resourceURL?.appending(path: "Voiceprint") else { throw CocoaError(.fileNoSuchFile) }
        let config = MLModelConfiguration()
        config.computeUnits = units
        features = try MLModel(contentsOf: folder.appending(path: "FBank.mlmodelc"), configuration: config)
        network = try MLModel(contentsOf: folder.appending(path: "Embedding.mlmodelc"), configuration: config)
        weights = try MLMultiArray(shape: [1, Self.moments as NSNumber], dataType: .float32)
        for i in 0..<Self.moments { weights[i] = 1 }
    }

    /// One vector per speaker who says enough. `spans` are where each speaks in `audio`, in seconds.
    func samples(of spans: [String: [SpeakerSpan]], in audio: [Int16], meeting: String) throws -> [VoiceSample] {
        try spans.sorted { $0.key < $1.key }.compactMap { speaker, spans in
            var voice: [Int16] = [], used: [SpeakerSpan] = []
            // The longest stretches are the cleanest; a minute is plenty.
            for s in spans.sorted(by: { $0.t1 - $0.t0 > $1.t1 - $1.t0 }) where voice.count < Self.window * 6 {
                let from = max(Int(s.t0 * Double(sampleRate)), 0), to = min(Int(s.t1 * Double(sampleRate)), audio.count)
                guard from < to else { continue }
                voice += audio[from..<to]
                used.append(s)
            }
            let seconds = Double(voice.count) / Double(sampleRate)
            let pieces = seconds >= Voiceprint.minimum ? try pieces(of: voice) : []
            guard !pieces.isEmpty else { return nil }
            let vector = Self.middle(pieces)
            // Who spoke may be known for longer than there is sound.
            let single = try Voiceprint.pieces(of: used).compactMap { s -> [Float]? in
                let from = max(Int(s.t0 * Double(sampleRate)), 0), to = min(Int(s.t1 * Double(sampleRate)), audio.count)
                return from < to ? try self.vector(of: Array(audio[from..<to])) : nil
            }
            return VoiceSample(meeting: meeting, speaker: speaker, seconds: seconds, vector: vector,
                               agreement: pieces.count > 1 ? pieces.map { Voiceprint.likeness($0, vector) }.min() : nil, halves: Voiceprint.halves(single))
        }
    }

    /// The voice of one person.
    func vector(of voice: [Int16]) throws -> [Float]? {
        let pieces = try pieces(of: voice)
        return pieces.isEmpty ? nil : Self.middle(pieces)
    }

    private static func middle(_ pieces: [[Float]]) -> [Float] {
        var sum = pieces[0]
        for piece in pieces.dropFirst() { for i in sum.indices { sum[i] += piece[i] } }
        return Voiceprint.unit(sum)
    }

    /// One vector for every ten seconds.
    private func pieces(of voice: [Int16]) throws -> [[Float]] {
        let window = Self.window
        var out: [[Float]] = []
        for from in stride(from: 0, to: voice.count, by: window) {
            try Task.checkCancellation()
            let part = voice[from..<min(from + window, voice.count)]
            // A short rest says little about the voice when there is a full window already.
            if from > 0, part.count < window / 3 { break }
            let input = try MLMultiArray(shape: [1, 1, window as NSNumber], dataType: .float32)
            input.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
                // Repeated, not padded: silence would count as part of the voice.
                for i in 0..<window { target[i] = Float(part[part.startIndex + i % part.count]) / 32768 }
            }
            let heard = try features.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": input]))
            guard let bands = heard.featureValue(for: "fbank_features")?.multiArrayValue else { continue }
            let result = try network.prediction(from: MLDictionaryFeatureProvider(dictionary: ["fbank_features": bands, "weights": weights]))
            guard let vector = result.featureValue(for: "embedding")?.multiArrayValue else { continue }
            out.append(Voiceprint.unit((0..<vector.count).map { vector[$0].floatValue }))
        }
        return out
    }
}

enum Flac {
    /// 16 kHz mono FLAC, which every cloud engine accepts.
    static func encode(_ samples: ArraySlice<Int16>) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(sampleRate), channels: 1, interleaved: true)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: sampleRate,
                                                                   AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16],
                                       commonFormat: .pcmFormatInt16, interleaved: true)
            let step = 65_536
            for from in stride(from: samples.startIndex, to: samples.endIndex, by: step) {
                let part = samples[from..<min(from + step, samples.endIndex)]
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(part.count))!
                buffer.frameLength = AVAudioFrameCount(part.count)
                part.withUnsafeBufferPointer { buffer.int16ChannelData![0].update(from: $0.baseAddress!, count: part.count) }
                try file.write(from: buffer)
            }
        }
        return try Data(contentsOf: url)
    }
}
