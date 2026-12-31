import Foundation
import Testing
@testable import QuorumCore

struct LivePhraseTests {
    private let rate = sampleRate
    /// Values of the detector for `seconds`.
    private func values(_ p: Float, _ seconds: Double) -> [Float] { Array(repeating: p, count: Int(seconds * Double(sampleRate)) / LivePhrases.frame) }
    private func feed(_ phrases: inout LivePhrases, _ values: [Float], at time: inout Double) -> [LivePhrases.Phrase] {
        let sound = phrases.add([Int16](repeating: 100, count: values.count * LivePhrases.frame), at: time)
        time += Double(sound.count) / Double(sampleRate)
        return phrases.hear(values)
    }

    @Test func aPauseEndsAPhraseAndABreathDoesNot() {
        var phrases = LivePhrases(), t = 0.0
        #expect(feed(&phrases, values(0, 2) + values(0.9, 1.5) + values(0.1, 0.3) + values(0.9, 1), at: &t).isEmpty)
        let now = phrases.current
        #expect(now.map { abs($0.t0 - 1.75) < 0.05 } == true)
        let done = feed(&phrases, values(0.1, 0.7), at: &t)
        #expect(done.count == 1 && abs(done[0].t1 - 5.05) < 0.1 && phrases.current == nil)
        // A click is not a phrase.
        #expect(feed(&phrases, values(0.9, 0.1) + values(0, 1), at: &t).isEmpty)
    }

    @Test func aMonologueIsCutAndNothingIsLost() {
        var phrases = LivePhrases(), t = 0.0, done: [LivePhrases.Phrase] = []
        for _ in 0..<120 { done += feed(&phrases, values(0.9, 0.5), at: &t) }
        #expect(done.count >= 4 && done.allSatisfy { $0.audio.count <= LivePhrases.longest })
        #expect(zip(done, done.dropFirst()).allSatisfy { $0.end == $1.start })
        #expect((phrases.current?.audio.count ?? 0) <= LivePhrases.longest)
    }

    /// The app died here in a real meeting: twelve seconds were full just as a pause began.
    @Test func aMonologueThatEndsAtItsLimit() {
        for silence in stride(from: 0.1, to: 0.6, by: 0.02) {
            var phrases = LivePhrases(), t = 0.0
            var done = feed(&phrases, values(0.9, 12 - silence), at: &t)
            // The detector grows surer that nobody speaks, so its weakest moment is late in the pause.
            for n in 0..<40 {
                done += feed(&phrases, [0.3 - Float(n) * 0.005], at: &t)
                _ = phrases.current
            }
            // The end of the speech may still be a phrase of its own.
            #expect((1...2).contains(done.count) && done[0].t0 < 0.1 && phrases.current == nil && done.allSatisfy { !$0.audio.isEmpty })
        }
    }

    /// Hours of calls with a detector that changes its mind at every pace, sound that comes in pieces of any size, and holes.
    @Test func anythingACallMayDo() {
        struct Dice: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return state ^ (state >> 31)
            }
        }
        for seed in 1...60 {
            var dice = Dice(state: UInt64(seed)), phrases = LivePhrases(), t = 0.0, sure: Float = 0.5, waiting = 0, last = 0
            func check(_ done: [LivePhrases.Phrase]) {
                for p in done {
                    #expect(!p.audio.isEmpty && p.audio.count <= LivePhrases.longest + LivePhrases.pad && p.start >= last - 2 * LivePhrases.pad)
                    last = p.end
                }
            }
            while t < 600 {
                if Int.random(in: 0..<400, using: &dice) == 0 { t += .random(in: 0...4, using: &dice) }
                if phrases.missing(before: t) > LivePhrases.hole {
                    check(phrases.jump(to: t))
                    waiting = 0
                }
                let piece = [Int16](repeating: 100, count: .random(in: 1...6000, using: &dice))
                // The detector answers for whole frames and keeps the rest.
                waiting += phrases.add(piece, at: t).count
                t += Double(piece.count) / Double(sampleRate)
                let count = waiting / LivePhrases.frame
                waiting %= LivePhrases.frame
                check(phrases.hear((0..<count).map { _ in
                    sure = min(max(sure + .random(in: -0.12...0.13, using: &dice), 0), 1)
                    return sure
                }))
                #expect((phrases.current?.audio.count ?? 1) > 0)
            }
        }
    }

    @Test func holesKeepTheClock() {
        var phrases = LivePhrases(), t = 0.0
        _ = feed(&phrases, values(0.9, 2), at: &t)
        // A short hole is heard as silence.
        t += 0.5
        #expect(phrases.add([1, 1], at: t).count > rate / 3)
        // The other app stopped playing: the phrase ends, and the next one begins at the right time.
        let last = phrases.jump(to: 60)
        #expect(last.count == 1 && last[0].t0 < 0.1)
        t = 60
        _ = feed(&phrases, values(0, 1) + values(0.9, 2), at: &t)
        #expect(phrases.current.map { abs($0.t0 - 60.75) < 0.06 } == true)
    }
}

struct LiveTextTests {
    @Test func wordsTwoRunsAgreeOnAreSettled() {
        var text = LiveText()
        text.take("Hôm nay chúng", ended: false)
        #expect(text.settled.isEmpty)
        text.take("Hôm nay chúng ta họp.", ended: false)
        #expect(text.settled == ["Hôm", "nay", "chúng"] && text.open == ["ta", "họp."])
        // A settled word stays even when a later run hears it differently, and nothing is doubled or lost after it.
        text.take("Hôm này chúng ta họp về", ended: false)
        #expect(text.words.joined(separator: " ") == "Hôm nay chúng ta họp về")
        text.take("Hôm này chúng ta họp về Airflow.", ended: true)
        #expect(text.words.joined(separator: " ") == "Hôm nay chúng ta họp về Airflow." && text.open.isEmpty)
    }

    @Test func nothingIsSkippedWhenWordsRepeat() {
        var text = LiveText()
        text.take("chỉ số trong máu", ended: false)
        text.take("chỉ số trong máu là", ended: false)
        #expect(text.settled == ["chỉ", "số", "trong", "máu"])
        // The settled words are heard differently, and some of them come again later in the phrase.
        text.take("chị số trong mấu là chỉ số đường trong máu ở trong ba tháng", ended: true)
        #expect(text.words.joined(separator: " ") == "chỉ số trong máu là chỉ số đường trong máu ở trong ba tháng")
    }

    @Test func theLastWordWaits() {
        var text = LiveText()
        text.take("xin chào.", ended: false)
        text.take("xin chào.", ended: false)
        #expect(text.settled == ["xin"])
    }
}

struct EchoGateTests {
    /// Loudness that rises and falls like speech, different for every voice.
    private func voice(_ seed: Int, _ frame: Int) -> Float {
        let t = Float(frame) * 0.032, s = Float(seed)
        return max(0, sin(t * (5 + s)) + 0.6 * sin(t * (11.3 + 2 * s) + s)) * 4000
    }
    private func sound(_ level: Float) -> ArraySlice<Int16> { ArraySlice((0..<LivePhrases.frame).map { Int16($0 % 2 == 0 ? level : -level) + Int16($0 % 7) }) }
    /// How much of the microphone is taken for echo in the second half, of the moments that `counts`.
    private func run(_ mine: (Int) -> Float, counts: (Int) -> Bool) -> Double {
        var gate = EchoGate(), taken = 0, asked = 0
        for frame in 0..<1200 {
            gate.others(sound(voice(1, frame)), frame: frame)
            let isEcho = gate.isEcho(sound(mine(frame)), frame: frame)
            if frame > 600, counts(frame) { (taken, asked) = (taken + (isEcho ? 1 : 0), asked + 1) }
        }
        return Double(taken) / Double(asked)
    }

    @Test func theLoudspeakersAreHeardAsSuch() {
        // Four frames later at a quarter of the loudness.
        let taken = run({ voice(1, $0 - 4) * 0.25 }, counts: { voice(1, $0 - 4) > 400 })
        #expect(taken > 0.95)
    }

    @Test func theUserIsNot() {
        let headphones = run({ voice(2, $0) }, counts: { voice(2, $0) > 400 })
        #expect(headphones < 0.01)
        // Speaking over the echo, louder than it.
        let speaks = { (frame: Int) in frame % 300 > 220 }
        let over = run({ speaks($0) ? 6000 : voice(1, $0 - 4) * 0.25 }, counts: speaks)
        #expect(over < 0.05)
    }
}

struct LiveBoardTests {
    @Test func bothSidesInOrder() {
        var board = LiveBoard()
        board.put("Chào anh", mine: false, speaker: "s1", t0: 0, t1: 1, ended: true)
        board.put("em gửi báo cáo", mine: false, speaker: "s1", t0: 2, t1: 3, ended: false)
        board.put("Chào Lan", mine: true, speaker: Speaker.me, t0: 1.2, t1: 1.8, ended: true)
        #expect(board.lines.map(\.text) == ["Chào anh", "Chào Lan", "em gửi báo cáo"])
        #expect(board.lines.map(\.settled) == [8, 8, 0] && Set(board.lines.map(\.id)).count == 3)
    }

    @Test func thePhraseSaidLastIsKnown() {
        var board = LiveBoard()
        board.put("Chào anh", mine: false, speaker: "s1", t0: 0, t1: 1, ended: true)
        #expect(board.lines.map(\.fresh) == [0])
        // It goes on in the same line: only the new part is fresh.
        board.put("em gửi báo cáo", mine: false, speaker: "s1", t0: 2, t1: 3, ended: false)
        #expect(board.lines.map(\.fresh) == [9] && board.lines[0].text.dropFirst(9) == "em gửi báo cáo")
        board.put("Chào Lan", mine: true, speaker: Speaker.me, t0: 3.2, t1: 4, ended: true)
        #expect(board.lines.map(\.fresh) == [.max, 0])
        for n in 0..<40 { board.put("câu số \(n)", mine: n % 2 == 0, speaker: n % 2 == 0 ? Speaker.me : "s1", t0: Double(n * 5 + 10), t1: Double(n * 5 + 12), ended: true) }
        #expect(board.lines.filter { $0.fresh < $0.text.count }.count == 1 && board.lines.last?.fresh == 0)
    }

    @Test func phrasesOfOnePersonShareALine() {
        var board = LiveBoard()
        board.put("Một hai.", mine: true, speaker: Speaker.me, t0: 0, t1: 1, ended: true)
        board.put("Ba bốn", mine: true, speaker: Speaker.me, t0: 1.6, t1: 2, ended: false)
        board.put("Ba bốn năm", mine: true, speaker: Speaker.me, t0: 1.6, t1: 3, ended: false)
        #expect(board.lines.count == 1 && board.lines[0].text == "Một hai. Ba bốn năm")
        #expect(board.lines[0].text.prefix(board.lines[0].settled) == "Một hai. Ba bốn")
    }

    @Test func theSpeakersInTheMicrophoneAreNotSaidTwice() {
        var board = LiveBoard()
        let said = "tuần sau chúng ta chuyển hệ thống sang máy chủ mới"
        board.put(said, mine: false, speaker: "s1", t0: 0, t1: 4, ended: true)
        board.put("tuần sau chúng ta chuyển hệ thống sang máy mới", mine: true, speaker: Speaker.me, t0: 0.2, t1: 4.1, ended: true)
        #expect(board.lines.map(\.speaker) == ["s1"])
        // The other side is written down after its echo.
        board.put("nhớ báo cho cả nhóm biết trước", mine: true, speaker: Speaker.me, t0: 6, t1: 8, ended: true)
        board.put("nhớ báo cho cả nhóm biết trước nhé", mine: false, speaker: "s1", t0: 6, t1: 8, ended: true)
        #expect(!board.lines.contains { $0.speaker == Speaker.me })
        // The user answers, with nobody else talking.
        board.put("Vâng ạ", mine: true, speaker: Speaker.me, t0: 9, t1: 9.6, ended: true)
        #expect(board.lines.last?.text == "Vâng ạ")
    }

    @Test func anEchoStaysAwayWhenItsSourceIsLongPast() {
        var board = LiveBoard()
        for i in 0..<40 {
            let t = Double(i) * 6, said = "hôm nay nhóm \(i) báo cáo phần việc số \(i * 7) cho mọi người"
            board.put(said, mine: false, speaker: "s1", t0: t, t1: t + 4, ended: true)
            board.put(said, mine: true, speaker: Speaker.me, t0: t + 0.4, t1: t + 4.4, ended: true)
        }
        #expect(!board.lines.contains { $0.speaker == Speaker.me })
    }

    @Test func aLongMeetingKeepsOnlyItsText() {
        var board = LiveBoard()
        for i in 0..<400 { board.put("câu số \(i)", mine: i % 2 == 0, speaker: i % 2 == 0 ? Speaker.me : "s1", t0: Double(i) * 5, t1: Double(i) * 5 + 3, ended: true) }
        #expect(board.lines.count == 400 && board.lines.map(\.id) == Array(1...400))
        board.put("dở dang", mine: true, speaker: Speaker.me, t0: 2001, t1: 2002, ended: false)
        board.close()
        #expect(board.lines.last.map { $0.settled == $0.text.count } == true)
    }
}

struct LivePaceTests {
    private let fine = LivePace.Conditions(lowPower: false, heat: 0)

    @Test func aBusyMacIsAskedLessOften() {
        var pace = LivePace()
        for _ in 0..<20 { pace.worked(0.9, of: 1) }
        #expect(pace.interval > 2)
        for _ in 0..<60 { pace.worked(0.05, of: 1) }
        #expect(pace.interval == 1)
    }

    @Test func restsAndComesBack() {
        var pace = LivePace()
        pace.check(0, .init(lowPower: true, heat: 0), backlog: 0)
        #expect(pace.rest == .battery)
        pace.check(1, .init(lowPower: false, heat: 2), backlog: 0)
        #expect(pace.rest == .heat)
        pace.check(2, fine, backlog: 0)
        #expect(pace.rest == nil)
        // Fallen behind: half a minute of peace, also when the backlog is gone.
        pace.check(3, fine, backlog: 20)
        pace.check(10, fine, backlog: 0)
        #expect(pace.rest == .behind)
        pace.check(34, fine, backlog: 0)
        #expect(pace.rest == nil)
        pace.check(35, .init(lowPower: false, heat: 1), backlog: 0)
        #expect(pace.interval == 2 && pace.rest == nil)
    }
}
