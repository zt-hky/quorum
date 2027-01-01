import Foundation
import Testing
@testable import QuorumCore

private func spoken(_ text: String, from t: Double = 0, step: Double = 0.3) -> [SpokenWord] {
    text.split(separator: " ").enumerated().map { SpokenWord(String($1), t + Double($0) * step, t + Double($0) * step + step * 0.9) }
}

private func transcript(_ id: String, _ turns: [(String, String, Double)]) -> Transcript {
    var list = turns.map { Turn(speaker: $0.0, words: spoken($0.1, from: $0.2)) }
    for i in list.indices { list[i].id = i }
    return Transcript(engineID: id, engineName: id, seconds: 1, turns: list)
}

private func temporary() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct AudioTests {
    @Test func aDeadlineNobodySaidIsLeftOut() {
        func task(_ due: String?, _ day: String?) -> Minutes.Action { .init(task: "Send it", due: due, dueDate: day) }
        let minutes = Minutes(title: "A", summary: "a", topics: [.init(title: "Empty", points: [])], decisions: [],
                              actions: [task("Thứ sáu", "2026-12-04"), task("2026-12-02", "2026-12-02"), task("08:30", nil), task("không rõ", nil), task(nil, "2026-12-02")], questions: [])
        let kept = MinutesWriter.grounded(minutes, in: ["[08:30] Đức: Em gửi vào thứ sáu, tức là mùng 4."])
        #expect(kept.actions.map(\.due) == ["Thứ sáu", nil, nil, nil, nil])
        #expect(kept.actions.map(\.dueDate) == ["2026-12-04", nil, nil, nil, nil] && kept.topics.isEmpty)
    }

    @Test func partsOfAMeetingAreJoinedWithoutRepeating() {
        let first = Minutes(title: "A", summary: "a", topics: [.init(title: "Price", points: [.init("480 million", t: 10)])], decisions: [.init("Two stages", t: 20)],
                            actions: [.init(task: "Send the contract", owner: "Đức", t: 30)], questions: [])
        let second = Minutes(title: "B", summary: "b", topics: [.init(title: "price", points: [.init("50 million a year", t: 400)]), .init(title: "Demo", points: [])],
                             decisions: [.init("two stages", t: 410), .init("99.5 percent", t: 420)], actions: [.init(task: "send the contract"), .init(task: "Make a demo")],
                             questions: [.init("When in Bình Dương?")])
        let whole = MinutesWriter.joined([first, second])
        #expect(whole.topics.map(\.title) == ["Price", "Demo"])
        #expect(whole.topics[0].points.map(\.t) == [10, 400])
        #expect(whole.decisions.map(\.text) == ["Two stages", "99.5 percent"])
        #expect(whole.actions.map(\.owner) == ["Đức", nil] && whole.questions.count == 1)
    }

    @Test func gapsBecomeSilenceSoTracksStayAligned() throws {
        let url = temporary().appending(path: "a.wav")
        let writer = try TrackWriter(url: url, start: 100)
        try writer.append([Int16](repeating: 1000, count: 1600), at: 100)
        try writer.append([Int16](repeating: 2000, count: 1600), at: 102)
        writer.finish(frames: 16_000 * 3)
        let samples = try Wav.read(url)
        #expect(samples.count == 48_000)
        #expect(samples[1599] == 1000 && samples[1600] == 0 && samples[31_999] == 0 && samples[32_000] == 2000)
        #expect(writer.peaks.count == 30)
        #expect(writer.peaks == Wav.peaks(of: samples))
        #expect(writer.heardAnything)
    }

    @Test func jitterDoesNotInsertSilence() throws {
        let url = temporary().appending(path: "a.wav")
        let writer = try TrackWriter(url: url, start: 0)
        for i in 0..<10 { try writer.append([Int16](repeating: 5, count: 1600), at: Double(i) * 0.1 + 0.05) }
        #expect(writer.frames == 16_000)
    }

    @Test func recordingCutOffByCrashIsRecovered() throws {
        let library = try Library(root: temporary())
        let m = try library.create(title: "Họp", app: nil)
        do {
            let writer = try TrackWriter(url: library.audio(m.id, "mic"), start: 0)
            try writer.append([Int16](repeating: 9, count: 16_000 * 2), at: 0)
            // Another copy of the app that starts now must leave the running recording alone.
            #expect(library.stored().first?.state == .recording && library.isBeingRecorded(m.id))
            withExtendedLifetime(writer) {}
        }
        #expect(!library.isBeingRecorded(m.id))
        let recovered = try library.recover(try #require(library.stored().first))
        #expect(library.stored() == [recovered])
        #expect(recovered.state == .recorded)
        #expect(recovered.duration == 2)
        // The user is told that it was cut off, also after the next start.
        #expect(recovered.gaps == [Gap(.crash, at: 2)] && library.stored().first?.gaps == recovered.gaps)
        #expect(try Data(contentsOf: library.peaks(m.id, "mic")).count == 20)
    }

    @Test func silenceIsCutAndTimesMapBack() {
        let rate = sampleRate
        let map = SpeechMap(speech: [rate * 10..<rate * 12, rate * 13..<rate * 14, rate * 60..<rate * 61], total: rate * 70)
        #expect(map.pieces.count == 2)  // the 1 s pause stays, the 46 s one goes
        #expect(abs(Double(map.count) / Double(rate) - 6.5) < 0.01)
        #expect(abs(map.original(0.25) - 10) < 0.001)
        let second = Double(map.pieces[1].offset) / Double(rate)
        #expect(abs(map.original(second + 0.25) - 60) < 0.001)
        #expect(SpeechMap(speech: [], total: 100).count == 0)
        var samples = [Int16](repeating: 0, count: rate * 70)
        (samples[rate * 10], samples[rate * 14 - 1], samples[rate * 30], samples[rate * 60]) = (5, 6, 9, 77)
        map.cut(&samples)
        #expect(samples.count == map.count)
        // Everything else is silence, also where the long pause was.
        #expect(samples.enumerated().filter { $1 != 0 }.map(\.offset) == [rate / 4, rate * 17 / 4 - 1, map.pieces[1].offset + rate / 4])
        var nothing: [Int16] = []
        SpeechMap(speech: [], total: 0).cut(&nothing)
        #expect(nothing.isEmpty)
    }

    @Test func aWordOfTwoWordsHasTwoTimes() throws {
        let turn = Turn(speaker: "s1", words: [SpokenWord("in", 0, 1), SpokenWord("New York", 1, 3), SpokenWord("now", 3, 4)])
        #expect(turn.text == "in New York now" && turn.starts.count == turn.words.count && turn.starts[1] == 1 && turn.starts[3] == 3)
        // As an older version has saved it.
        let old = #"{"id":1,"speaker":"s1","t0":0,"t1":4,"text":"in New York now","starts":[0,1,3]}"#
        let read = try JSONDecoder().decode(Turn.self, from: Data(old.utf8))
        #expect(read.starts == [0, 1, 2, 3])
        #expect(try JSONDecoder().decode(Turn.self, from: JSONEncoder().encode(turn)) == turn)
    }

    @Test func pausesThatOnlyClearSpeechShowsCutPhrases() {
        let rate = sampleRate
        // Noise joins two sentences with half a second between them; later somebody speaks softly for four seconds.
        let speech = [rate * 0..<rate * 20], clear = [rate * 0..<rate * 5, rate * 5 + rate / 2..<rate * 10, rate * 14..<rate * 20]
        #expect(SpeechMap(speech: speech, total: rate * 20).phrases().count == 1)
        #expect(SpeechMap(speech: speech, clear: clear, total: rate * 20).phrases() == [0..<rate * 21 / 4, rate * 21 / 4..<rate * 20])
        // A pause that both show is one.
        let split = [rate * 0..<rate * 5, rate * 6..<rate * 12]
        #expect(SpeechMap(speech: split, clear: [rate * 0..<rate * 5 - 800, rate * 6 + 800..<rate * 12], total: rate * 12).pauses.count == 1)
    }

    @Test func longAudioIsCutInOrderWithoutLosingSamples() {
        let audio = (0..<sampleRate * 300).map { i in Int16(i / 16_000 % 7 == 0 ? 0 : 500) }
        let parts = SpeechMap(speech: [0..<audio.count], total: audio.count).parts(of: audio, seconds: 60)
        #expect(parts.first?.lowerBound == 0 && parts.last?.upperBound == audio.count)
        #expect(zip(parts, parts.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(parts.dropLast().allSatisfy { audio[$0.upperBound] == 0 })
    }
}

@Suite struct AlignTests {
    @Test func tonePlacementCaseAndPunctuationDoNotCount() {
        #expect(Align.key("Hoà,") == Align.key("hòa"))
        #expect(Align.key("thuỷ") == Align.key("Thủy."))
        #expect(Align.key("ma") != Align.key("mà"))
        #expect(Align.key("tu") != Align.key("tư"))
        #expect(Align.key("đi") != Align.key("di"))
        #expect(Align.key("—").isEmpty)
    }

    @Test func pairsCoverBothSidesInOrder() {
        let a = "a b c d e f g h i k".split(separator: " ").map(String.init)
        let b = "a b x d e f h i k z".split(separator: " ").map(String.init)
        let pairs = Align.pairs(a, b)
        #expect(pairs.compactMap(\.0) == Array(a.indices))
        #expect(pairs.compactMap(\.1) == Array(b.indices))
        #expect(pairs.contains { $0.0 == 2 && $0.1 == 2 })  // c -> x
        #expect(pairs.contains { $0.0 == 6 && $0.1 == nil })  // g lost
        #expect(pairs.contains { $0.0 == nil && $0.1 == 9 })  // z added
        #expect(Align.pairs([], b).count == b.count)
        #expect(Align.pairs([], []).isEmpty)
    }

    @Test func wordErrorRateCountsEveryKindOfError() {
        let truth = transcript("truth", [("me", "một hai ba bốn năm", 0), ("s1", "sáu bảy tám chín mười", 5)])
        #expect(Align.wordErrorRate(truth, reference: truth) == 0)
        let other = transcript("x", [("me", "một hai ba năm", 0), ("s1", "sáu bẩy tám chín mười nhé", 5)])
        #expect(Align.wordErrorRate(other, reference: truth) == 0.3)
        #expect(Align.wordErrorRate(other, reference: transcript("e", [])) == nil)
    }

    @Test func rowsFollowTheFirstTranscript() {
        let a = transcript("a", [("s1", "deploy bản mới lên staging nhé", 0), ("me", "vâng để em làm", 4)])
        let b = transcript("b", [("s1", "đi ploi bản mới lên staging", 0), ("me", "Vâng, để em làm.", 4)])
        let rows = Comparison([a, b]).rows
        #expect(rows.count == 2)
        #expect(rows[0].cells[0].filter(\.differs).map(\.text) == ["deploy", "nhé"])
        #expect(rows[0].cells[1].map(\.text).joined(separator: " ") == "đi ploi bản mới lên staging")
        #expect(!rows[1].differs)
        #expect(Comparison([]).rows.isEmpty)
        #expect(Comparison([a, transcript("empty", [])]).rows.allSatisfy { $0.cells[1].isEmpty && $0.differs })
    }

    @Test func anHourOfSpeechComparesQuickly() {
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        let a = (0..<10_000).map { _ in "w\(next(1500))" }
        let b = a.map { next(8) == 0 ? "x\(next(1500))" : $0 }
        let start = ContinuousClock().now
        let errors = Align.pairs(a, b).filter { $0.0 == nil || $0.1 == nil || a[$0.0!] != b[$0.1!] }.count
        #expect(start.duration(to: ContinuousClock().now) < .seconds(5))
        #expect(errors <= zip(a, b).filter { $0 != $1 }.count)
    }
}

@Suite struct TurnTests {
    @Test func bothSidesInterleaveByTime() {
        let turns = Turns.build(mic: spoken("dạ em nghe ạ", from: 5), system: spoken("alo em ơi", from: 1) + spoken("chốt thứ sáu nhé", from: 9))
        #expect(turns.map(\.speaker) == ["s1", "me", "s1"])
        #expect(turns.map(\.id) == [0, 1, 2])
        #expect(turns[2].text == "chốt thứ sáu nhé")
        #expect(turns.allSatisfy { $0.starts.count == $0.words.count })
    }

    @Test func diarizationSplitsTheOtherSideAndIgnoresFlicker() {
        let words = spoken("một hai ba bốn năm sáu", from: 0, step: 0.5)
        let spans = [SpeakerSpan(speaker: 1, t0: 0, t1: 0.5), .init(speaker: 2, t0: 0.5, t1: 0.95), .init(speaker: 1, t0: 1, t1: 1.5),
                     .init(speaker: 2, t0: 1.5, t1: 3)]
        let turns = Turns.build(mic: [], system: words, systemSpeakers: spans)
        #expect(turns.map(\.speaker) == ["s1", "s2"])
        #expect(turns.map(\.text) == ["một hai ba", "bốn năm sáu"])
    }

    @Test func echoOfTheSpeakersIsDropped() {
        let system = spoken("mình sẽ chuyển lịch họp sang chiều thứ năm", from: 0) + spoken("ok", from: 6)
        let mic = spoken("mình sẽ chuyển lịch họp sang chiều thứ sáu", from: 0.1) + spoken("ok", from: 6.1)
            + spoken("vâng em đồng ý với lịch đó", from: 10)
        let turns = Turns.build(mic: mic, system: system)
        #expect(turns.filter { $0.speaker == "me" }.map(\.text) == ["vâng em đồng ý với lịch đó"])
    }

    @Test func echoInsideATurnIsCutOut() {
        let theirs = "tuần sau mình sẽ chạy thử toàn bộ hệ thống mới"
        let mic = spoken("ừ em thấy hợp lý đấy", from: 0) + spoken(theirs, from: 2.2) + spoken("vậy để em báo cho cả nhóm biết", from: 5.6)
        let turns = Turns.build(mic: mic, system: spoken(theirs, from: 2.1))
        #expect(turns.filter { $0.speaker == "me" }.map(\.text) == ["ừ em thấy hợp lý đấy", "vậy để em báo cho cả nhóm biết"])
    }

    @Test func aShortReplyOverSpeechSurvivesWithoutEcho() {
        let turns = Turns.build(mic: spoken("ok", from: 1) + spoken("tôi sẽ gửi tài liệu cho mọi người", from: 8), system: spoken("vậy ok nhé cả nhà", from: 0.5))
        #expect(turns.filter { $0.speaker == "me" }.count == 2)
    }

    @Test func editingKeepsOneTimePerWord() {
        var turn = Turn(speaker: "me", words: spoken("một hai ba", from: 10))
        turn.setText("một hai ba bốn năm")
        #expect(turn.starts.count == 5 && turn.starts[0] == 10 && turn.starts.last! < turn.t1)
        turn.setText("")
        #expect(turn.starts.isEmpty)
    }
}

@Suite struct MinutesTests {
    @Test func parsesJSONInsideReasoningAndFences() throws {
        let reply = """
            <think>{"title": "nháp"}</think>Đây là biên bản:
            ```json
            {"title": "Kế hoạch {Q1}", "summary": "Chốt lịch.", "topics": [{"title": "Lịch", "points": [{"text": "Dời sang \\"thứ năm\\"", "t": "[01:05]"}, "ý rời"]}],
             "decisions": [{"text": "Dời lịch", "t": "59:00"}], "actions": [{"task": "Gửi lịch", "owner": "Lan", "due": null, "t": "1:10"}, {"owner": "x"}], "questions": []}
            ```
            """
        let m = try MinutesWriter.parse(reply, duration: 120)
        #expect(m.title == "Kế hoạch {Q1}")
        #expect(m.topics[0].points.map(\.t) == [65, nil])
        #expect(m.decisions[0].t == nil)  // 59:00 is past the end of a 2-minute meeting
        #expect(m.actions == [.init(task: "Gửi lịch", owner: "Lan", t: 70)])
    }

    @Test(arguments: ["Xin lỗi, tôi không làm được.", "{\"title\": \"a\"", "", "{}"]) func rejectsRepliesWithoutMinutes(_ reply: String) {
        #expect(throws: MinutesWriter.ParseError.self) { try MinutesWriter.parse(reply, duration: 10) }
    }

    @Test func longTranscriptsAreCutWithoutLosingLines() {
        let lines = (0..<100).map { "dòng \($0) " + String(repeating: "x", count: 100) }
        let parts = MinutesWriter.parts(lines, budget: 500)
        #expect(parts.count > 5)
        #expect(parts.flatMap { Array($0) } == lines)
        #expect(MinutesWriter.parts([String(repeating: "y", count: 9000)], budget: 10).count == 1)
        #expect(MinutesWriter.parts([], budget: 10).isEmpty)
    }

    @Test func markdownCarriesEverySection() {
        var meeting = Meeting(id: "1", title: "Họp tuần", startedAt: Date(timeIntervalSince1970: 0), app: nil)
        meeting.duration = 61
        meeting.speakerNames = ["s1": "Lan <PM>"]
        let minutes = Minutes(title: "", summary: "Ổn", topics: [.init(title: "A*", points: [.init("b", t: 5)])], decisions: [.init("c")],
                              actions: [.init(task: "Gửi file", owner: "Kỳ", due: "thứ sáu")], questions: [])
        let t = transcript("e", [("s1", "xin chào", 3)])
        let plain = Markdown.document(meeting, minutes: minutes, transcript: t)
        #expect(plain.hasPrefix("# Họp tuần\n"))
        #expect(plain.contains("- [ ] Gửi file (Kỳ, due thứ sáu)"))
        #expect(plain.contains("**Lan <PM>** (00:03): xin chào"))
        #expect(!plain.contains("Open questions"))
    }

    /// Follows the rules of Notion-flavored Markdown: a blank line between blocks and after the title of a toggle, nothing indented, no HTML of its own.
    @Test func notionGetsAPageWithTheTranscriptFoldedAway() {
        var meeting = Meeting(id: "1", title: "Họp tuần", startedAt: Date(timeIntervalSince1970: 0), app: "Zoom")
        meeting.duration = 90
        meeting.speakerNames = ["s1": "Lan <PM>", "me": "Kỳ"]
        meeting.notes = "[00:12] ★ chốt giá\n\nhỏi lại *An*"
        let minutes = Minutes(title: "", summary: "Ổn\nCần theo dõi", topics: [.init(title: "A*", points: [.init("b", t: 5)])], decisions: [.init("c")],
                              actions: [.init(task: "Gửi file", owner: "Kỳ", due: "thứ sáu", dueDate: "2027-01-08", t: 7), .init(task: "Gọi An", due: "sớm")], questions: [])
        let t = transcript("e", [("s1", "xin chào", 3), ("s1", "cả nhà", 6), ("me", "chào $chị", 9), ("s1", "ừ", 60)])
        let page = Markdown.document(meeting, minutes: minutes, transcript: t, flavor: .notion)
        #expect(page.hasPrefix("<p color=\"gray\">") && page.contains("Zoom · Kỳ, Lan \\<PM\\></p>\n\n<callout icon=\"📝\" color=\"gray_bg\">\nỔn\n\nCần theo dõi\n</callout>\n\n## ✅ "))
        #expect(page.contains("- [ ] Gửi file · **Kỳ** · <date start=\"2027-01-08\" /> <span color=\"gray\">00:07</span>\n- [ ] Gọi An · sớm\n"))
        #expect(page.contains("### A\\*\n\n- b <span color=\"gray\">00:05</span>\n"))
        #expect(page.contains("\n\n<span color=\"gray\">00:12</span> ⭐ chốt giá\n\nhỏi lại \\*An\\*\n\n"))
        // Two turns in a row are one paragraph; the toggle is the last thing on the page.
        #expect(page.hasSuffix("""
            \n\n<toggle heading="h2">
            🎙️ \(tr("Transcript"))

            <span color="orange">**Lan \\<PM\\>**</span> <span color="gray">00:03</span> xin chào cả nhà

            <span color="purple">**Kỳ**</span> <span color="gray">00:09</span> chào \\$chị

            <span color="orange">**Lan \\<PM\\>**</span> <span color="gray">01:00</span> ừ
            </toggle>

            """))
        #expect(!page.contains("\t") && !page.contains("<br") && !page.contains("Họp tuần"))
    }

    @Test func clocks() {
        #expect(clock(3725) == "1:02:05" && clock(65) == "01:05" && clock(-1) == "00:00")
        #expect(seconds(ofClock: "1:02:05") == 3725 && seconds(ofClock: "[01:05]") == 65)
        #expect(seconds(ofClock: "abc") == nil && seconds(ofClock: "12") == nil)
        // Anybody can type these at the beginning of a note.
        #expect(seconds(ofClock: "nan:5") == nil && seconds(ofClock: "[inf:0]") == nil && seconds(ofClock: "99999999999999999999:00") == nil)
        #expect(clock(.nan) == "00:00" && clock(-.infinity) == "00:00" && clock(.infinity).hasSuffix(":40"))
    }
}
