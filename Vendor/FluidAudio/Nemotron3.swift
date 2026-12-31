// Part of FluidAudio 0.18.8, Apache License 2.0, changed for Quorum; see NOTICE.
import Accelerate
import CoreML

/// Nemotron 3 Diarization on the Neural Engine: who speaks when, for up to eight people. It hears ten seconds at a time and knows the voices
/// again by a small memory of how each one sounded. One thread at a time uses it.
public final class Nemotron3 {
    public struct Span: Equatable, Sendable {
        /// From 1, in the order they are first heard.
        public var speaker: Int
        /// Seconds.
        public var t0: Double, t1: Double
    }

    static let speakers = 8, width = 512
    /// Frames of 80 ms: heard at once, heard beyond them to be sure of the last ones, waiting for the memory, and in the memory.
    private static let chunk = 128, ahead = 4, waiting = 40
    static let remembered = 264
    /// Frames of 10 ms in one of 80.
    private static let fine = 8
    /// Shorter than this is no turn; in frames of 10 ms.
    private static let shortest = 20

    private let model: MLModel
    private let silence: [Float]
    private let mel = LogMel()

    /// `folder` holds the compiled model and what silence looks like to it.
    public init(folder: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        model = try MLModel(contentsOf: folder.appending(path: "monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc"), configuration: config)
        silence = try Data(contentsOf: folder.appending(path: "learnable_sil_emb.bin")).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard silence.count == Self.width else { throw NeuralError.missing("learnable_sil_emb.bin") }
    }

    /// 16 kHz mono, of any length.
    public func diarize(_ samples: [Int16]) throws -> [Span] {
        guard !samples.isEmpty else { return [] }
        let total = 1 + (samples.count + 112) / LogMel.hop, step = Self.chunk * Self.fine
        var memory = Memory(silence: silence), turns = Turns()
        for start in stride(from: 0, to: total, by: step) {
            try Task.checkCancellation()
            let end = min(start + step, total), heard = start..<min(end + Self.ahead * Self.fine, total)
            try autoreleasepool {
                let core = (end - start + Self.fine - 1) / Self.fine
                let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                    "chunk": Self.array(mel(samples, frames: heard), rows: (Self.chunk + Self.ahead) * Self.fine, columns: LogMel.bands),
                    "chunk_lengths": MLMultiArray([Int32(heard.count)]),
                    "spkcache": Self.array(memory.cache, rows: Self.remembered, columns: Self.width), "spkcache_lengths": MLMultiArray([Int32(memory.cached)]),
                    "fifo": Self.array(memory.queue, rows: Self.waiting, columns: Self.width), "fifo_lengths": MLMultiArray([Int32(memory.queued)]),
                ]))
                func numbers(_ name: String) throws -> [Float] {
                    guard let array = result.featureValue(for: name)?.multiArrayValue else { throw NeuralError.missing(name) }
                    let short = MLShapedArray<Float16>(array).scalars
                    var out = [Float](repeating: 0, count: short.count)
                    vDSP.convertElements(of: short, to: &out)
                    return out
                }
                // The answer covers the memory first, then what is waiting, then the new sound.
                let new = (memory.cached + memory.queued) * Self.fine
                try turns.add(numbers("speaker_preds_10ms")[(new * Self.speakers)..<((new + end - start) * Self.speakers)])
                try memory.take(numbers("chunk_pre_encode_embs")[..<(core * Self.width)], votes: numbers("speaker_preds"))
            }
        }
        return turns.finish()
    }

    private static func array(_ values: [Float], rows: Int, columns: Int) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1, rows as NSNumber, columns as NSNumber], dataType: .float16)
        array.withUnsafeMutableBufferPointer(ofType: Float16.self) { target, _ in
            target.update(repeating: 0)
            // Nothing is remembered at the start, and vDSP does not take nothing.
            guard !values.isEmpty else { return }
            var head = UnsafeMutableBufferPointer(rebasing: target[..<values.count])
            vDSP.convertElements(of: values, to: &head)
        }
        return array
    }

    /// Makes turns of the likelihood that each person speaks, 10 ms by 10 ms.
    struct Turns {
        private var since = [Int?](repeating: nil, count: speakers), frame = 0, spans: [Span] = []

        mutating func add(_ likely: ArraySlice<Float>) {
            var i = likely.startIndex
            while i < likely.endIndex {
                for speaker in 0..<speakers {
                    if likely[i + speaker] > 0.5 { since[speaker] = since[speaker] ?? frame } else { close(speaker) }
                }
                i += speakers
                frame += 1
            }
        }

        private mutating func close(_ speaker: Int) {
            guard let start = since[speaker] else { return }
            since[speaker] = nil
            if frame - start >= shortest { spans.append(Span(speaker: speaker + 1, t0: Double(start) / 100, t1: Double(frame) / 100)) }
        }

        mutating func finish() -> [Span] {
            for speaker in 0..<speakers { close(speaker) }
            return spans.sorted { ($0.t0, $0.speaker) < ($1.t0, $1.speaker) }
        }
    }

    /// How the voices sounded so far: the clearest moments of everybody, and the latest ones, which wait to be judged. As NeMo's
    /// `SortformerModules.streaming_update_async` keeps it.
    struct Memory {
        private(set) var cache: [Float] = [], queue: [Float] = []
        /// Who spoke in the remembered moments, once a choice was made among them.
        private var votes: [Float]?
        private let silence: [Float]

        init(silence: [Float]) { self.silence = silence }

        var cached: Int { cache.count / width }
        var queued: Int { queue.count / width }

        /// The sound of new frames, and the likelihood of every speaker for the memory, the queue and these frames.
        mutating func take(_ sound: ArraySlice<Float>, votes now: [Float]) {
            let before = cached
            queue += sound
            let gone = queued > waiting ? min(queued, max(waiting, queued - waiting)) : 0
            guard gone > 0 else { return }
            let frames = cache + queue.prefix(gone * width), count = before + gone
            queue.removeFirst(gone * width)
            guard count > remembered else { return cache = frames }
            let old = votes ?? Array(now[..<(before * speakers)])
            choose(frames, old + now[(before * speakers)..<(count * speakers)], count)
        }

        /// Keeps the moments in which one voice is heard alone and clearly, for every person some.
        private mutating func choose(_ frames: [Float], _ votes: [Float], _ count: Int) {
            let share = remembered / speakers - 1
            var scores = [Float](repeating: -.infinity, count: count * speakers)
            for row in stride(from: 0, to: scores.count, by: speakers) {
                var all = log(Float(2))
                for i in row..<(row + speakers) { all += log(max(1 - votes[i], 0.25)) }
                for i in row..<(row + speakers) where votes[i] > 0.5 { scores[i] = log(votes[i]) - log(max(1 - votes[i], 0.25)) + all }
            }
            for speaker in 0..<speakers {
                let own = stride(from: speaker, to: scores.count, by: speakers)
                // Moments with somebody else in them only count while there are few better ones.
                if own.count(where: { scores[$0] > 0 }) >= share / 2 { for i in own where scores[i] <= 0 { scores[i] = -.infinity } }
                for i in own where i / speakers >= remembered { scores[i] += 0.05 }
                for (part, bonus) in [(share * 3 / 4, 2 * log(Float(2))), (share * 3 / 2, log(Float(2)))] {
                    for i in own.filter({ scores[$0] > -.infinity }).sorted(by: { (scores[$1], $0) < (scores[$0], $1) }).prefix(part) { scores[i] += bonus }
                }
            }
            // One place for silence after each person; places nobody needs are silence too. The frame `count` stands for it.
            var places = (0..<speakers).flatMap { speaker in (0..<count).map { (speaker, $0) } }.filter { scores[$1 * speakers + $0] > -.infinity }
            places.sort { a, b in
                let (x, y) = (scores[a.1 * speakers + a.0], scores[b.1 * speakers + b.0])
                return x != y ? x > y : a < b
            }
            let kept = (places.prefix(remembered - speakers) + (0..<speakers).map { ($0, count) }).sorted(by: <)
            cache = []
            cache.reserveCapacity(remembered * width)
            var chosen: [Float] = []
            for place in 0..<remembered {
                if place < kept.count, kept[place].1 < count {
                    let frame = kept[place].1
                    cache += frames[(frame * width)..<((frame + 1) * width)]
                    chosen += votes[(frame * speakers)..<((frame + 1) * speakers)]
                } else {
                    cache += silence
                    chosen += [Float](repeating: 0, count: speakers)
                }
            }
            self.votes = chosen
        }
    }
}
