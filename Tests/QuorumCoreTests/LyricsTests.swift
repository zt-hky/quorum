import Foundation
import Testing

@testable import QuorumCore

@Suite struct LyricsTests {
    /// One word each second from `from`.
    private func turn(_ text: String, from: Double = 0, speaker: String = "s1") -> Turn {
        Turn(speaker: speaker, words: text.split(separator: " ").enumerated().map { SpokenWord(String($1), from + Double($0), from + Double($0) + 1) })
    }

    private func texts(_ turn: Turn) -> [String] {
        turn.sentences.map { String(Array(turn.text)[$0.range]) }
    }

    @Test func sentencesEndAtTheirMarks() {
        let t = turn("Chốt ngày chưa? Rồi! Thứ sáu… Nhé.")
        #expect(texts(t) == ["Chốt ngày chưa?", "Rồi!", "Thứ sáu…", "Nhé."])
        #expect(t.sentences.map(\.t0) == [0, 3, 4, 6])
        #expect(t.sentences.map(\.t1) == [3, 4, 6, 7])
    }

    @Test func numbersAndAbbreviationsGoOn() {
        #expect(texts(turn("Tăng 3.5 lần, gồm táo, cam v.v. rồi nghỉ.")) == ["Tăng 3.5 lần, gồm táo, cam v.v. rồi nghỉ."])
        #expect(texts(turn("Ask Dr. Lan in TP. Huế. Done.")) == ["Ask Dr. Lan in TP. Huế.", "Done."])
        #expect(texts(turn("Đủ cả v.v. Sau đó nghỉ.")) == ["Đủ cả v.v.", "Sau đó nghỉ."])
    }

    @Test func utf16RangesFollowTheText() {
        let t = turn("Vui 🎉 quá. Hết.")
        let units = Array(t.text.utf16)
        #expect(t.sentences.map { String(decoding: units[$0.utf16], as: UTF16.self) } == ["Vui 🎉 quá.", "Hết."])
    }

    @Test func longStretchesAreCutAtACommaOrAfterSomeWords() {
        let words = (1...60).map { $0 == 20 ? "w\($0)," : "w\($0)" }.joined(separator: " ")
        let cut = turn(words).sentences
        #expect(cut.map(\.t0) == [0, 20, 44])
        #expect(cut.last?.t1 == 60)
    }

    @Test func timesThatDoNotFitTheWordsAreSpread() {
        var t = turn("Một. Hai. Ba. Bốn.")
        t.starts = [0]
        #expect(t.sentences.map(\.t0) == [0, 1, 2, 3])
        t.starts = Array(repeating: 9, count: 9)
        #expect(t.sentences.map(\.t0) == [0, 1, 2, 3])
        t.text = ""
        #expect(t.sentences.isEmpty)
    }

    @Test func theSentenceOfAMomentIsFound() {
        let lyrics = Lyrics([turn("A one. B two.", from: 5), turn("C three.", from: 20)])
        #expect(lyrics.place(at: 4.9) == nil)
        #expect(lyrics.place(at: 5) == .init(turn: 0, sentence: 0))
        #expect(lyrics.place(at: 7) == .init(turn: 0, sentence: 1))
        // A pause keeps the last one.
        #expect(lyrics.place(at: 15) == .init(turn: 0, sentence: 1))
        #expect(lyrics.place(at: 20) == .init(turn: 1, sentence: 0))
        #expect(lyrics.place(at: 900) == .init(turn: 1, sentence: 0))
        #expect(Lyrics([]).place(at: 1) == nil)
    }

    @Test func aShortRemarkOverALongSentenceGivesItBack() {
        let long = turn("one two three four five six seven eight nine ten", speaker: "me")
        let remark = turn("Yes. Sure.", from: 3)
        let lyrics = Lyrics([long, remark])
        #expect(lyrics.place(at: 2) == .init(turn: 0, sentence: 0))
        #expect(lyrics.place(at: 3.5) == .init(turn: 1, sentence: 0))
        #expect(lyrics.place(at: 4.5) == .init(turn: 1, sentence: 1))
        #expect(lyrics.place(at: 6) == .init(turn: 0, sentence: 0))
        #expect(lyrics.place(at: 30) == .init(turn: 0, sentence: 0))
    }
}
