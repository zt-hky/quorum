import Foundation
import Testing
@testable import QuorumCore

@Suite struct LoopTests {
    private func keys(_ text: String) -> [String] { text.split(separator: " ").map { Align.key($0) } }

    @Test func repeatedGroupsAreFound() {
        #expect(Loops.extra(keys("ok bee Bee bee, bee bee bee xong")) == IndexSet(integersIn: 2..<7))
        // The last round of a loop is often cut short.
        #expect(Loops.extra(keys("do thận và do thận và do thận và do thận và do thận và do")) == IndexSet(integersIn: 3..<16))
        #expect(Loops.extra(keys("vâng vâng vâng vâng đúng rồi đúng rồi đúng rồi")).isEmpty)
        #expect(Loops.extra([]).isEmpty && Loops.extra(["", "", "", "", "", ""]).isEmpty)
    }

    /// An engine that hears one word per second, whose value is the loudness there, and gets stuck in pieces longer than `limit` seconds.
    private func engine(stuckOver limit: Int, asked: @escaping (Int) -> Void = { _ in }) -> (ArraySlice<Int16>) -> (words: [SpokenWord], gaveUp: Bool) {
        { piece in
            asked(piece.count / sampleRate)
            if piece.count > limit * sampleRate { return ((0..<200).map { SpokenWord("the", Double($0) * 0.01, Double($0) * 0.01) }, true) }
            return (stride(from: piece.startIndex, to: piece.endIndex, by: sampleRate).map {
                SpokenWord("w\(piece[$0])", Double($0 - piece.startIndex) / Double(sampleRate), Double($0 - piece.startIndex) / Double(sampleRate) + 0.9)
            }, false)
        }
    }

    @Test func aStuckPieceIsHeardAgainInParts() {
        // Twenty seconds, each of its own loudness, silent at 10 s. It begins at second 5 of the audio.
        let audio = (0..<sampleRate * 25).map { i in i / sampleRate == 15 ? Int16(0) : Int16(100 + i / sampleRate) }
        let words = Loops.hear(audio, sampleRate * 5..<sampleRate * 25, engine(stuckOver: 12))
        #expect(words.first?.text == "w105" && words.first?.t0 == 5 && !words.contains { $0.text == "the" })
        #expect(Set(words.map(\.text)).isSuperset(of: Set([105, 110, 114, 116, 124].map { "w\($0)" })))
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.t0 <= $1.t0 } && words.last!.t0 < 25)
    }

    @Test func aHopelessPieceEndsWithOneCopy() {
        var pieces: [Int] = []
        let audio = [Int16](repeating: 50, count: sampleRate * 40)
        let words = Loops.hear(audio, 0..<audio.count, engine(stuckOver: 0) { pieces.append($0) })
        // One, then two, four and eight pieces, and no more.
        #expect(pieces.count == 15 && words.map(\.text) == Array(repeating: "the", count: 8))
    }

    @Test func aNumberThatIsReallyRepeatedStays() {
        let audio = [Int16](repeating: 50, count: sampleRate * 2)
        let zeros = Loops.hear(audio, 0..<audio.count) { _ in (Turns.words(of: "số không không không không không không", t0: 0, t1: 2), false) }
        #expect(zeros.count == 7)
    }

    @Test func goodPiecesAreHeardOnce() {
        var asked = 0
        let audio = (0..<sampleRate * 8).map { Int16(100 + $0 / sampleRate) }
        #expect(Loops.hear(audio, 0..<audio.count, engine(stuckOver: 100) { _ in asked += 1 }).count == 8 && asked == 1)
    }
}
