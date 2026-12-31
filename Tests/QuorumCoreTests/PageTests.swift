import Foundation
import Testing
@testable import QuorumCore

private func said(_ speaker: String, _ text: String, _ t0: Double, _ t1: Double) -> Turn {
    Turn(speaker: speaker, words: Turns.words(of: text, t0: t0, t1: t1))
}

private func transcript(_ turns: [Turn]) -> Transcript {
    var turns = turns
    for i in turns.indices { turns[i].id = i }
    return Transcript(engineID: "cohere-2", engineName: "Cohere Transcribe 2", seconds: 1, turns: turns)
}

@Suite struct FindTests {
    @Test func plainLettersFindEveryToneAndMarkedOnesOnlyTheirs() {
        let text = "Họp xong thì hợp đồng gửi sau, Hop nhé"
        #expect(Finder("hop").ranges(in: text) == [0..<3, 13..<16, 31..<34])
        #expect(Finder("họp").ranges(in: text) == [0..<3])
        #expect(Finder("HỢP ĐỒNG").ranges(in: text) == [13..<21])
        #expect(Finder("hop dong").ranges(in: text) == [13..<21])
        // One word with marks, one without.
        #expect(Finder("hợp dong").ranges(in: text) == [13..<21])
        #expect(Finder("họp dong").ranges(in: text) == [])
        #expect(Finder("  ").isEmpty && Finder("").ranges(in: text) == [])
    }

    @Test func partsOfWordsSpacesAndTonePlacement() {
        #expect(Finder("flake").ranges(in: "Snowflake and snow  flake") == [4..<9, 20..<25])
        #expect(Finder("snow flake").ranges(in: "Snowflake and snow  flake") == [14..<25])
        #expect(Finder("hòa").ranges(in: "Hoà bình") == [0..<3])
        #expect(Finder("duong").ranges(in: "Đường ống") == [0..<5])
        #expect(Finder("đường").ranges(in: "duong Đường") == [6..<11] && Finder("đuong").ranges(in: "duong Đường") == [])
        #expect(Finder("aa").ranges(in: "aaaa") == [0..<2, 2..<4])
    }

    @Test func placesInATranscriptAndTheLineForTheList() {
        let t = transcript([said("s1", "Chào mọi người, mình bắt đầu nhé", 0, 3), said("me", "Cutover làm tối thứ năm, freeze từ trưa thứ tư", 4, 9),
                            said("s1", "Ai trực cuối tuần thì chưa chốt, thứ năm bàn tiếp", 10, 15)])
        #expect(t.find(Finder("thu nam")) == [Found(turn: 1, range: 16..<23), Found(turn: 2, range: 33..<40)])
        #expect(t.find(Finder("")) == [])
        let line = t.line(for: "freeze trua")
        #expect(line?.turn.id == 1 && line?.text == "Cutover làm tối thứ năm, freeze từ trưa thứ tư" && line?.match == 25..<31)
        // Words that do not stand together: the place of the first one.
        #expect(t.line(for: "chot cutover")?.turn.id == 2)
        #expect(t.line(for: "billing") == nil)
    }

    @Test func aLongLineIsCutAroundThePlace() {
        let text = (1...40).map { "word\($0)" }.joined(separator: " ")
        let place = Finder("word30").ranges(in: text)[0]
        let cut = Finder.snippet(of: text, around: place, length: 40)
        #expect(cut.text.hasPrefix("…word") && cut.text.hasSuffix("…") && cut.text.count <= 42)
        #expect(String(Array(cut.text)[cut.match]) == "word30")
        #expect(Finder.snippet(of: "short", around: 0..<2).text == "short")
    }

    @Test func aSearchAsksAnIndexInsteadOfTheText() {
        let index = Query.Index("Chốt biên bản họp tuần".split(separator: " "))
        #expect(Query("bien hop").matches(index) && Query("biên").matches(index) && !Query("biển").matches(index) && !Query("thang").matches(index))
    }
}

@Suite struct TranscriptEditTests {
    private let t = transcript([said("s1", "Chào cả nhà", 0, 2), said("s2", "Chào chị. Em xin phép bắt đầu ạ", 3, 10), said("me", "Ok em", 11, 12),
                                said("s2", "Vâng", 13, 14)])

    @Test func aTurnGoesToAnotherSpeakerOldOrNew() {
        var copy = t
        copy.assign(3, to: "s1")
        #expect(copy.turns.map(\.speaker) == ["s1", "s2", "me", "s1"] && copy.edited)
        #expect(copy.newSpeaker() == "s3" && copy.newSpeaker(besides: ["s3"]) == "s4")
        var same = t
        same.assign(0, to: "s1")
        #expect(!same.edited)
    }

    @Test func twoVoicesBecomeOnePersonWithTheNameThatIsThere() {
        var meeting = Meeting(id: "m", title: "", startedAt: .now, app: nil)
        meeting.speakerNames = ["s2": "Minh"]
        meeting.recognised = ["s2"]
        meeting.suggested = ["s2": Person(name: "Minh")]
        meeting.merge("s2", into: "s1")
        #expect(meeting.speakerNames == ["s1": "Minh"] && meeting.recognised == ["s1"] && meeting.suggested.isEmpty && meeting.merged == ["s1"])
        meeting.speakerNames["s3"] = "Lan"
        meeting.merge("s3", into: "s1")
        #expect(meeting.speakerNames == ["s1": "Minh"])
    }

    @Test func aTurnIsCutAtAWordAndJoinedAgain() {
        var copy = t
        let old = copy.turns[1]
        copy.split(1, before: 2)
        #expect(copy.turns.map(\.text) == ["Chào cả nhà", "Chào chị.", "Em xin phép bắt đầu ạ", "Ok em", "Vâng"])
        #expect(copy.turns.map(\.id) == [0, 1, 2, 3, 4] && copy.edited)
        #expect(copy.turns[1].t0 == old.t0 && copy.turns[1].t1 == old.starts[2] && copy.turns[2].t0 == old.starts[2] && copy.turns[2].t1 == old.t1)
        #expect(copy.turns[1].starts.count == 2 && copy.turns[2].starts.count == 6)
        copy.joinWithPrevious(2)
        #expect(copy.turns.map(\.text) == t.turns.map(\.text) && copy.turns[1].starts == old.starts && copy.turns[1].t1 == old.t1)
        // Nothing to cut at the edges.
        var edge = t
        edge.split(1, before: 0)
        edge.split(1, before: 8)
        edge.joinWithPrevious(0)
        #expect(edge == t)
    }

    @Test func theCursorChoosesTheWord() {
        let turn = t.turns[1]
        #expect(turn.word(atCharacter: 0) == 0 && turn.word(atCharacter: 9) == 2 && turn.word(atCharacter: 10) == 2)
        // Inside "Em": before it.
        #expect(turn.word(atCharacter: 11) == 2 && turn.word(atCharacter: 12) == 3 && turn.word(atCharacter: 999) == 8)
    }

    @Test func sharesAndTheStretchToHearAVoice() {
        #expect(t.shares.map(\.speaker) == ["s2", "s1", "me"])
        #expect(abs(t.shares[0].part - 8.0 / 11) < 0.001)
        #expect(t.sample(of: "s2") == 3 && t.sample(of: "s9") == nil)
    }
}

@Suite struct MinutesEditTests {
    private let minutes = Minutes(title: "", summary: "", topics: [.init(title: "Plan", points: [.init("a", t: 1), .init("b")])],
                                  decisions: [.init("one", t: 5), .init("two"), .init("three")], actions: [.init(task: "write", owner: "Minh")],
                                  questions: [.init("who?")])

    @Test func linesAreAddedRemovedAndMoved() {
        var m = minutes
        #expect(m.add(to: .decisions) == 3 && m.add(to: .actions) == 1 && m.add(to: .topic(0)) == 2)
        m.remove(0, from: .questions)
        m.move(0, by: 1, in: .decisions)
        m.move(0, by: -1, in: .decisions)
        m.move(2, by: 1, in: .decisions)
        #expect(m.decisions.map(\.text) == ["two", "one", "", "three"] && m.questions.isEmpty)
        #expect(m.actions.count == 2 && m.count(.topic(0)) == 3)
        m.remove(9, from: .topic(4))
        #expect(m.count(.topic(4)) == 0)
    }

    @Test func aDecisionBecomesATaskWithItsMoment() {
        var m = minutes
        m.makeTask(0, from: .decisions)
        #expect(m.decisions.map(\.text) == ["two", "three"] && m.actions.last?.task == "one" && m.actions.last?.t == 5)
    }

    @Test func aDayIsKeptInTheUsersOwnTimeZone() throws {
        var action = Minutes.Action(task: "x")
        // Half past midnight here: still that day in the file, wherever Greenwich is.
        let late = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 0, minute: 30)))
        action.day = late
        #expect(action.dueDate == "2026-12-31" && action.due?.contains("31") == true)
        #expect(action.day.map { Calendar.current.component(.day, from: $0) } == 31)
        action.day = nil
        #expect(action.dueDate == nil && action.due == nil)
    }
}

@Suite struct MomentTests {
    @Test func aMarkedMomentIsALineOfTheNotesTheWriterIsToldAbout() {
        var notes = Moments.adding(Moments.line(at: 754), to: "")
        notes = Moments.adding("hỏi lại vụ billing", to: notes)
        notes = Moments.adding(Moments.line(at: 3725, "chốt ngày"), to: notes + "\n")
        #expect(notes == "[12:34] ★\nhỏi lại vụ billing\n[1:02:05] ★ chốt ngày")
        let marks = Moments.marks(in: notes + "\n[00:10] no star\n★ no time")
        #expect(marks.map(\.t) == [754, 3725] && marks.map(\.text) == ["", "chốt ngày"])

        var meeting = Meeting(id: "m", title: "", startedAt: .now, app: nil)
        meeting.notes = notes
        #expect(MinutesWriter.user(lines: [], meeting: meeting).contains("★ marks a moment the user found important"))
        meeting.notes = "plain"
        #expect(!MinutesWriter.user(lines: [], meeting: meeting).contains("marks a moment"))
    }

    @Test func theConsentLineFollowsTheLanguageOfTheMinutes() {
        #expect(Consent.line(language: "vi").contains("đồng ý"))
        #expect(Consent.line(language: "en").contains("recording") && Consent.line(language: "de") == Consent.line(language: "en"))
    }
}

@Suite struct StatusTests {
    private func meeting(_ change: (inout Meeting) -> Void = { _ in }) -> Meeting {
        var m = Meeting(id: "m", title: "Review", startedAt: .now, app: "Google Meet")
        m.state = .recorded
        m.duration = 2520
        change(&m)
        return m
    }

    private func facts(_ meeting: Meeting, _ change: (inout MeetingStatus.Facts) -> Void = { _ in }) -> MeetingStatus.Facts {
        var f = MeetingStatus.Facts(meeting)
        f.engines = ["Cohere Transcribe 2"]
        f.writers = ["Ollama", "Gemini"]
        change(&f)
        return f
    }

    @Test func aNewMeetingAsksForOneThing() {
        let status = MeetingStatus(facts(meeting()))
        #expect(status.tone == .idle && status.text == "Recorded, not written up yet" && status.action == .writeMinutes)
        #expect(MeetingStatus(facts(meeting()) { $0.speechReady = false }).action == .setUpSpeech)
    }

    @Test func workSaysHowFarAndHowLong() {
        let status = MeetingStatus(facts(meeting()) {
            $0.stage = "Cohere Transcribe 2 is transcribing"
            $0.fraction = 0.63
            $0.secondsLeft = 95
        })
        #expect(status.tone == .working && status.action == .stop && status.fraction == 0.63)
        #expect(status.text == "Cohere Transcribe 2 is transcribing · 63% · about 2 min left")
        #expect(MeetingStatus.secondsLeft(elapsed: 30, fraction: 0.25) == 90)
        #expect(MeetingStatus.secondsLeft(elapsed: 1, fraction: 0.5) == nil && MeetingStatus.secondsLeft(elapsed: 30, fraction: 0.01) == nil)
        #expect(MeetingStatus.left(20) == "less than a minute left")
    }

    @Test func doneSaysWhoWroteItWhereAndWhereItWent() {
        let done = meeting {
            $0.state = .processed
            $0.transcriptID = "cohere-2"
            $0.minutesID = "ollama"
        }
        let status = MeetingStatus(facts(done) {
            $0.minutesBy = "Qwen3.5 9B"
            $0.minutesOnMac = true
            $0.places = [.init(id: "n", name: "Notion", state: .sent, link: "https://notion.so/p"), .init(id: "s", name: "Slack", state: .failed, detail: "401")]
        })
        #expect(status.tone == .done && status.text == "Minutes by Qwen3.5 9B on this Mac")
        #expect(status.places.map(\.text) == ["Open in Notion", "Slack: not sent"] && status.action == .retry(output: "s"))
        #expect(MeetingStatus(facts(done) { $0.minutesBy = "Gemini"; $0.minutesOnMac = false }).text == "Minutes by Gemini, online")

        let half = meeting {
            $0.state = .processed
            $0.transcriptID = "cohere-2"
        }
        let only = MeetingStatus(facts(half) { $0.transcriptBy = "Cohere Transcribe 2"; $0.transcriptOnMac = true })
        #expect(only.text == "Transcript by Cohere Transcribe 2 on this Mac · no minutes yet" && only.action == .writeMinutes)
        #expect(MeetingStatus(facts(half) { $0.writerReady = false }).action == .setUpWriter)
    }

    @Test func whatWaitsSaysForWhat() {
        let waiting = [Automation.Reason.call, .power, .models].map { reason in MeetingStatus(facts(meeting()) { $0.waitsFor = reason }) }
        #expect(waiting.map(\.tone) == [.idle, .idle, .idle] && Set(waiting.map(\.text)).count == 3)
        // The user may still start it now, but not without a model.
        #expect(waiting.map(\.action) == [.writeMinutes, .writeMinutes, .setUpSpeech])
        // A transcript of before the app was closed does not hide that the minutes still come.
        let half = meeting { $0.transcriptID = "cohere-2" }
        #expect(MeetingStatus(facts(half) { $0.waitsFor = .call }).text == "The minutes are written when your call is over.")
        #expect(MeetingStatus(facts(half) { $0.waitsFor = .call; $0.stage = "x" }).tone == .working)
    }

    @Test func whatTheRecordingMissesIsSaidInEveryState() {
        let cut = meeting { $0.gaps = [Gap(.crash, at: 90)] }, line = Gap(.crash, at: 90).text
        #expect(MeetingStatus(facts(cut)).detail == line && MeetingStatus(facts(cut) { $0.waitsFor = .power }).detail == line)
        let failed = meeting { m in (m.gaps, m.problems) = ([Gap(.crash, at: 90)], ["Cohere Transcribe 2: no"]) }
        #expect(MeetingStatus(facts(failed)).detail == "no\n\(line)")
        let done = meeting { m in (m.gaps, m.state, m.transcriptID, m.minutesID) = ([Gap(.crash, at: 90)], .processed, "cohere-2", "ollama") }
        #expect(MeetingStatus(facts(done)).tone == .done && MeetingStatus(facts(done)).detail == line)
    }

    @Test func aFailureIsSaidInPlainWordsWithTheButtonThatFixesIt() {
        let noWriter = meeting {
            $0.state = .processed
            $0.transcriptID = "cohere-2"
            $0.problems = ["Ollama: No connection to 127.0.0.1: Could not connect to the server."]
        }
        let status = MeetingStatus(facts(noWriter))
        #expect(status.tone == .problem && status.text == "The minutes could not be written." && status.action == .tryAgain)
        #expect(status.detail == "No connection to 127.0.0.1: Could not connect to the server.")
        #expect(MeetingStatus(facts(noWriter) { $0.writerReady = false }).action == .setUpWriter)

        let noModel = meeting { $0.problems = ["No speech model is ready. Download one in Settings."] }
        let setUp = MeetingStatus(facts(noModel) { $0.speechReady = false })
        #expect(setUp.tone == .problem && setUp.text == "No speech model is ready. Download one in Settings." && setUp.action == .setUpSpeech)

        let noSpeech = meeting { $0.problems = ["Cohere Transcribe 2: No words were recognised."] }
        #expect(MeetingStatus(facts(noSpeech)).text == "The transcript could not be made.")

        // A second writer failed, the first one wrote: the minutes are there, the rest is a detail.
        let partly = meeting {
            $0.state = .processed
            $0.transcriptID = "cohere-2"
            $0.minutesID = "ollama"
            $0.problems = ["Gemini: Gemini says the quota is used up (429)."]
        }
        let fine = MeetingStatus(facts(partly) { $0.minutesBy = "Ollama" })
        #expect(fine.tone == .done && fine.text == "Minutes by Ollama" && fine.detail == "Gemini: Gemini says the quota is used up (429).")
    }

    @Test func theListSaysTheStateInPlaceOfTheNames() {
        let m = meeting()
        #expect(MeetingStatus.brief(m, isRecording: true, stage: nil, fraction: nil)?.text == "recording")
        #expect(MeetingStatus.brief(m, isRecording: false, stage: "Ollama is writing the minutes", fraction: nil)?.tone == .working)
        #expect(MeetingStatus.brief(m, isRecording: false, stage: "Transcribing", fraction: 0.4)?.text == "Transcribing 40%")
        #expect(MeetingStatus.brief(m, isRecording: false, stage: nil, fraction: nil)?.text == "not written up yet")
        #expect(MeetingStatus.brief(meeting { $0.problems = ["x"] }, isRecording: false, stage: nil, fraction: nil)?.text == "not transcribed")
        let done = meeting {
            $0.state = .processed
            $0.transcriptID = "a"
            $0.minutesID = "b"
            $0.speakerNames = ["s2": "Minh", "me": "Kỳ", "s1": "Lan", "s3": ""]
        }
        #expect(MeetingStatus.brief(done, isRecording: false, stage: nil, fraction: nil) == nil && done.namedOthers == ["Lan", "Minh"])
    }

    @Test func aLengthIsSaidInWords() {
        #expect(length(inWords: 42) == "42 s" && length(inWords: 66) == "1 min" && length(inWords: 2520) == "42 min")
        #expect(length(inWords: 3960) == "1 h 6 min" && length(inWords: 7200) == "2 h" && length(inWords: 3590) == "1 h")
    }
}

@Suite struct PaletteTests {
    @Test func textAndWhiteOnFillsReachFourAndAHalfToOne() {
        let text = [Palette.mine, Palette.record, Palette.warning, Palette.done, Palette.quiet] + Palette.voices
        for tone in text {
            #expect(Palette.contrast(tone.light, Palette.paper.light) >= 4.5, "\(String(tone.light, radix: 16)) on white")
            #expect(Palette.contrast(tone.dark, Palette.paper.dark) >= 4.5, "\(String(tone.dark, radix: 16)) on dark")
        }
        for fill in [Palette.fill, Palette.recordFill] {
            #expect(Palette.contrast(0xFFFFFF, fill.light) >= 4.5 && Palette.contrast(0xFFFFFF, fill.dark) >= 4.5)
        }
        #expect(Palette.contrast(Palette.theirBars.light, Palette.paper.light) >= 3)
        #expect(abs(Palette.contrast(0, 0xFFFFFF) - 21) < 0.01)
    }
}
