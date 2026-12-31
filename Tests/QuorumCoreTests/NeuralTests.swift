import Foundation
import Testing
@testable import NeuralSpeech
@testable import QuorumCore

/// Which model does the work, for every state a Mac can be in.
@Suite struct NeuralModelsTests {
    private func mac(_ downloaded: Set<String>, right: Bool? = nil, warm: Bool = false, broken: Bool = false) -> NeuralModels {
        var m = NeuralModels()
        m.downloaded = downloaded
        m.verdicts = right.map { ["cohere-2-nano-ane": $0] } ?? [:]
        m.warm = warm ? ["cohere-2-nano-ane"] : []
        m.broken = broken ? ["cohere-2-nano-ane"] : []
        return m
    }
    private let both: Set = ["cohere-2-nano-ane", "cohere-2-nano"]

    @Test func nothingUncheckedIsUsed() {
        #expect(mac(["cohere-2-nano-ane"]).serving(.live) == nil)
        #expect(mac(["cohere-2-nano-ane"]).needsCheck(.live))
        #expect(mac(both).serving(.live) == "cohere-2-nano")
    }

    @Test func aMeetingNeverWaitsForAFirstLoadWhileMetalCanBegin() {
        #expect(mac(both, right: true).serving(.live, now: true) == "cohere-2-nano")
        #expect(mac(both, right: true).serving(.live) == "cohere-2-nano-ane")
        #expect(mac(both, right: true, warm: true).serving(.live, now: true) == "cohere-2-nano-ane")
        // Metal is gone: better late than never.
        #expect(mac(["cohere-2-nano-ane"], right: true).serving(.live, now: true) == "cohere-2-nano-ane")
        #expect(mac(both, right: true).needsCheck(.live) && !mac(both, right: true, warm: true).needsCheck(.live))
    }

    @Test func aChipThatGetsItWrongStaysWithMetal() {
        let wrong = mac(both, right: false)
        #expect(wrong.serving(.live) == "cohere-2-nano" && wrong.wanted(.live) == "cohere-2-nano" && !wrong.needsCheck(.live))
        // Not loaded this time says nothing about the chip.
        let broken = mac(both, right: true, broken: true)
        #expect(broken.serving(.live) == "cohere-2-nano" && broken.wanted(.live) == "cohere-2-nano")
        #expect(mac([]).wanted(.live) == "cohere-2-nano-ane")
    }

    @Test func theOldSpeakerModelWorksUntilAnotherOneIsThere() {
        #expect(mac(["sortformer"]).serving(.speakers) == "sortformer")
        #expect(mac(["sortformer", "nemotron-3"]).serving(.speakers) == "nemotron-3")
        #expect(mac(["sortformer"]).wanted(.speakers) == "nemotron-3-ane")
        #expect(mac([]).serving(.speakers) == nil)
    }

    @Test func whatIsFetchedAndWhatIsNot() {
        var m = mac(["sortformer"])
        #expect(m.missing(.speakers) == "nemotron-3-ane")
        // The chip gets it wrong: still better than the old one, on Metal.
        m.verdicts["nemotron-3-ane"] = false
        #expect(m.missing(.speakers) == "nemotron-3")
        m.downloaded.insert("nemotron-3")
        #expect(m.missing(.speakers) == nil)
        // Not loaded this time: another model is only fetched when there is none.
        #expect(mac(both, right: true, broken: true).missing(.live) == nil)
        #expect(mac(["cohere-2-nano-ane"], right: true, broken: true).missing(.live) == "cohere-2-nano")
    }
}

@Suite struct SelfCheckTests {
    @Test func aFewOtherWordsPassAndNonsenseDoesNot() {
        #expect(SelfCheck.hears("Ông gọi những tin đồn này là \"cuộc tán gẫu về chính trị và sự điên rồ\". Mạng Internet kết hợp các yếu tố của giao tiếp cộng đồng và giao tiếp cá nhân."))
        #expect(!SelfCheck.hears(""))
        #expect(!SelfCheck.hears(String(repeating: "và và và ", count: 60)))
        #expect(!SelfCheck.hears("The internet combines elements of both mass and interpersonal communication."))
        // Right words lost in a loop.
        #expect(!SelfCheck.hears(SelfCheck.words + String(repeating: " cá nhân", count: 40)))
    }

    @Test func twoVoicesHaveToBeTwoInTheRightPlaces() {
        func span(_ s: Int, _ a: Double, _ b: Double) -> SpeakerSpan { SpeakerSpan(speaker: s, t0: a, t1: b) }
        #expect(SelfCheck.tellsApart([span(1, 0.9, 2.6), span(1, 3.2, 5.4), span(2, 7.4, 9.7), span(2, 10.5, 13)]))
        #expect(!SelfCheck.tellsApart([]))
        #expect(!SelfCheck.tellsApart([span(1, 0.9, 5.4), span(1, 7.4, 13)]))
        #expect(!SelfCheck.tellsApart([span(1, 0.9, 13), span(2, 7.4, 13)]))
        #expect(!SelfCheck.tellsApart([span(1, 0.9, 5.4), span(2, 7.4, 9.7), span(3, 10.5, 13)]))
    }
}

@Suite struct NeuralSpeechTests {
    @Test func charactersOutsideTheVocabularyComeAsBytes() {
        let words = [5: "<|pnc|>", 10: "\u{2581}Vi", 11: "<0xE1>", 12: "<0xBB>", 13: "<0x87>", 14: "t", 15: "\u{2581}Nam"]
        #expect(CohereNano.text([5, 10, 11, 12, 13, 14, 15], words) == "Việt Nam")
        #expect(CohereNano.text([], words) == "")
        #expect(CohereNano.text([3, 99], words) == "")
    }

    @Test func bandsAreTheSameInPiecesAndAtOnce() {
        let sound = (0..<16_000).map { Int16(8000 * sin(Double($0) * Double($0) / 9000)) }, mel = LogMel()
        let whole = mel(sound, frames: 0..<101), parts = mel(sound, frames: 0..<37) + mel(sound, frames: 37..<101)
        #expect(whole.count == 101 * LogMel.bands && zip(whole, parts).allSatisfy { abs($0 - $1) < 1e-3 })
        // Beyond the sound there is silence: the logarithm of the floor.
        #expect(mel(sound, frames: 200..<202).allSatisfy { abs($0 - log(Float(0x1p-24))) < 1e-4 })
        // A tone is where it belongs: 1000 Hz is Slaney band 15 of a scale that has 45.245 for 8000 Hz, so about the 42nd of 128.
        let tone = mel((0..<16_000).map { Int16(8000 * sin(Double($0) * 2 * .pi / 16)) }, frames: 50..<51)
        #expect(abs(tone.indices.max { tone[$0] < tone[$1] }! - 42) <= 1)
    }

    @Test func turnsAreCutWhereSomebodyStopsAndShortOnesAreDropped() {
        var turns = Nemotron3.Turns()
        func frames(_ n: Int, _ on: Set<Int>) -> ArraySlice<Float> { (0..<n).flatMap { _ in (0..<8).map { on.contains($0) ? Float(0.9) : 0.1 } }[...] }
        turns.add(frames(100, [0]))
        // Over the border of two pieces, with the second person starting before the first one ends.
        turns.add(frames(50, [0, 1]))
        turns.add(frames(50, [1]))
        turns.add(frames(19, [2]))
        turns.add(frames(30, [1]))
        #expect(turns.finish() == [.init(speaker: 1, t0: 0, t1: 1.5), .init(speaker: 2, t0: 1, t1: 2), .init(speaker: 2, t0: 2.19, t1: 2.49)])
    }

    @Test func theMemoryOfVoicesStaysSmallAndKeepsTheQuietOne() {
        var memory = Nemotron3.Memory(silence: [Float](repeating: -1, count: Nemotron3.width))
        // The first person speaks all the time but for one stretch near the start; frames of each sound like their number.
        for step in 0..<20 {
            let who = step == 1 ? 1 : 0
            let sound = [Float](repeating: Float(who + 1), count: 128 * Nemotron3.width)
            let known = stride(from: 0, to: memory.cache.count, by: Nemotron3.width).map { Int(memory.cache[$0]) - 1 }
            let waits = stride(from: 0, to: memory.queue.count, by: Nemotron3.width).map { Int(memory.queue[$0]) - 1 }
            let votes = (known + waits + [Int](repeating: who, count: 132)).flatMap { w in (0..<8).map { $0 == w ? Float(0.95) : 0.02 } }
            memory.take(sound[...], votes: votes)
            #expect(memory.cached <= Nemotron3.remembered && memory.queued <= 40)
        }
        let kept = stride(from: 0, to: memory.cache.count, by: Nemotron3.width).map { memory.cache[$0] }
        #expect(memory.cached == Nemotron3.remembered)
        #expect(kept.count { $0 == 2 } >= 24 && kept.count { $0 == 1 } >= 24 && kept.contains(-1))
    }
}
