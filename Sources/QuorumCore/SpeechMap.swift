import Foundation

/// A track with its long silences cut out. Engines invent text over silence and cloud ones bill for it, and one side of a call
/// is silent most of the time. Times in the shortened audio map back to the recording.
public struct SpeechMap: Sendable {
    /// `source` is where the piece starts in the recording, `offset` where it starts in the shortened audio (both in samples).
    public struct Piece: Hashable, Sendable {
        public var source: Int
        public var offset: Int
        public var count: Int
    }

    public private(set) var pieces: [Piece] = []
    public private(set) var count = 0
    /// Middles of the pauses in the shortened audio, where one sentence ends and the next begins.
    public private(set) var pauses: [Int] = []
    /// Silence put between two pieces, long enough for engines to hear a pause.
    static let joint = sampleRate / 2

    /// `speech` are sample ranges in order; gaps shorter than `keep` seconds stay as they are. `clear` are the ones in which somebody surely
    /// speaks: in noise only they still show the short pauses between sentences.
    public init(speech: [Range<Int>], clear: [Range<Int>] = [], total: Int, keep: Double = 1.5, pad: Double = 0.25) {
        let padding = Int(pad * Double(sampleRate)), maxGap = Int(keep * Double(sampleRate))
        var merged: [Range<Int>] = []
        for r in speech where !r.isEmpty {
            let lower = max(0, r.lowerBound - padding), upper = min(total, r.upperBound + padding)
            guard lower < upper else { continue }
            if let last = merged.last, lower - last.upperBound < maxGap {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, upper)
            } else {
                merged.append(lower..<upper)
            }
        }
        for r in merged {
            if count > 0 { count += Self.joint }
            pieces.append(Piece(source: r.lowerBound, offset: count, count: r.count))
            count += r.count
        }
        func gaps(_ speech: [Range<Int>]) -> [Range<Int>] {
            let spoken = speech.filter { !$0.isEmpty }
            return zip(spoken, spoken.dropFirst()).filter { $1.lowerBound - $0.upperBound >= Self.pause }.map { $0.upperBound..<$1.lowerBound }
        }
        let quiet = gaps(speech)
        // Inside a longer gap somebody may speak softly, and a cut in its middle would go through a word.
        let soft = gaps(clear).filter { gap in gap.count < maxGap && !quiet.contains { $0.overlaps(gap) } }
        var piece = 0
        for gap in (quiet + soft).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            while piece < pieces.count - 1, gap.lowerBound > pieces[piece].source + pieces[piece].count { piece += 1 }
            let p = pieces[piece], middle = (gap.lowerBound + gap.upperBound) / 2
            pauses.append(middle < p.source + p.count ? p.offset + middle - p.source : p.offset + p.count + Self.joint / 2)
        }
    }

    /// Leaves only the speech. In the same memory, because hours of sound do not fit in a phone twice: what was cut out is always longer
    /// than the silence in its place, so nothing is written over that is still to be read.
    public func cut(_ samples: inout [Int16]) {
        samples.withUnsafeMutableBufferPointer { all in
            guard let base = all.baseAddress else { return }
            var end = 0
            for p in pieces {
                (base + p.offset).update(from: base + p.source, count: p.count)
                (base + end).update(repeating: 0, count: p.offset - end)
                end = p.offset + p.count
            }
        }
        samples.removeLast(samples.count - count)
    }

    public func original(_ time: Double) -> Double {
        let at = Int(time * Double(sampleRate))
        guard let p = pieces.last(where: { $0.offset <= at }) ?? pieces.first else { return time }
        return Double(p.source + min(max(at - p.offset, 0), p.count)) / Double(sampleRate)
    }

    public func original(_ words: [SpokenWord]) -> [SpokenWord] {
        words.map { SpokenWord($0.text, original($0.t0), original($0.t1)) }
    }

    /// What was found in the shortened audio, in the recording. A span over a cut silence becomes two, or it would claim the silence too.
    public func original(_ spans: [SpeakerSpan]) -> [SpeakerSpan] {
        let rate = Double(sampleRate)
        return spans.flatMap { span in
            pieces.compactMap { piece in
                let t0 = max(span.t0, Double(piece.offset) / rate), t1 = min(span.t1, Double(piece.offset + piece.count) / rate), shift = Double(piece.source - piece.offset) / rate
                return t0 < t1 ? SpeakerSpan(speaker: span.speaker, t0: t0 + shift, t1: t1 + shift) : nil
            }
        }
    }

    static let pause = sampleRate * 3 / 10

    /// The shortened audio cut at every pause. Some engines settle on one language for everything they get at once and drop the
    /// sentences in the other, so nothing longer than one stretch of speech may be handed to them. Stretches of about a second are too
    /// short to tell the language of and join the shorter neighbour.
    public func phrases() -> [Range<Int>] {
        var cuts = [0] + pauses + [count]
        let short = sampleRate * 3 / 2
        var i = 0
        while i < cuts.count - 1, cuts.count > 2 {
            guard cuts[i + 1] - cuts[i] < short else {
                i += 1
                continue
            }
            let before = i == 0 ? Int.max : cuts[i] - cuts[i - 1], after = i + 2 < cuts.count ? cuts[i + 2] - cuts[i + 1] : Int.max
            cuts.remove(at: before < after ? i : i + 1)
            if before < after { i -= 1 }
        }
        return zip(cuts, cuts.dropFirst()).filter { $0 < $1 }.map { $0..<$1 }
    }

    /// The same, with nothing longer than a model hears at once: a stretch without a pause is cut where it is quietest.
    public func phrases(of audio: [Int16], longest: Double) -> [Range<Int>] {
        let most = Int(longest * Double(sampleRate))
        func cut(_ part: Range<Int>) -> [Range<Int>] {
            guard part.count > most else { return [part] }
            let middle = Self.quietest(audio, in: part.lowerBound + part.count / 3..<part.upperBound - part.count / 3)
            return cut(part.lowerBound..<middle) + cut(middle..<part.upperBound)
        }
        return phrases().flatMap(cut)
    }

    /// Cuts the shortened audio into parts of about `seconds`, at joints where possible, else at the quietest 0.1 s nearby.
    public func parts(of audio: [Int16], seconds: Double) -> [Range<Int>] {
        let size = Int(seconds * Double(sampleRate)), slack = min(size / 3, sampleRate * 60)
        let joints = pieces.dropFirst().map { $0.offset - Self.joint / 2 }
        var parts: [Range<Int>] = [], from = 0
        while audio.count - from > size + slack {
            let window = from + size - slack..<from + size + slack
            let cut = joints.last(where: window.contains) ?? Self.quietest(audio, in: window)
            parts.append(from..<cut)
            from = cut
        }
        if from < audio.count { parts.append(from..<audio.count) }
        return parts
    }

    static func quietest(_ audio: [Int16], in window: Range<Int>) -> Int {
        let step = sampleRate / 10
        var best = window.lowerBound, bestEnergy = Double.infinity
        for i in stride(from: window.lowerBound, to: window.upperBound - step, by: step) {
            var energy = 0.0
            for s in audio[i..<i + step] { energy += Double(s) * Double(s) }
            if energy < bestEnergy { (best, bestEnergy) = (i + step / 2, energy) }
        }
        return best
    }
}
