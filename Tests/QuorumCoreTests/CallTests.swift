import Foundation
import Testing
@testable import QuorumCore

struct CallTests {
    private let chrome = "com.google.Chrome.helper", teams = "com.microsoft.teams2"

    @Test func browserHelperStartsACall() {
        var t = CallTracker()
        #expect(t.update(inputs: [], outputs: [chrome]) == nil)
        #expect(t.update(inputs: [chrome], outputs: [])?.name == "Google Chrome")
    }

    @Test func mutingInMeetIsNotTheEnd() {
        var t = CallTracker()
        _ = t.update(inputs: [chrome], outputs: [chrome])
        #expect(t.update(inputs: [], outputs: [chrome])?.name == "Google Chrome")
        #expect(t.update(inputs: [], outputs: []) == nil)
        #expect(t.update(inputs: [], outputs: [chrome]) == nil)
    }

    @Test func dictationIsNotACall() {
        var t = CallTracker()
        #expect(t.update(inputs: ["com.apple.SpeechRecognitionCore", "vn.io.kyng.quorum"], outputs: []) == nil)
    }

    @Test func callAppWinsOverBrowser() {
        var t = CallTracker()
        #expect(t.update(inputs: [chrome, teams], outputs: [])?.name == "Microsoft Teams")
        var next = CallTracker()
        _ = next.update(inputs: [chrome], outputs: [chrome])
        #expect(next.update(inputs: [teams], outputs: [chrome, teams])?.name == "Microsoft Teams")
    }

    @Test func meetingTabs() {
        func find(_ url: String, _ title: String) -> (service: String, title: String?)? {
            MeetingTab.find([("https://mail.google.com/", "Inbox"), (url, title)])
        }
        #expect(find("https://meet.google.com/abc-defg-hij?authuser=0", "Meet – Review tuần")?.title == "Review tuần")
        #expect(find("https://meet.google.com/abc-defg-hij", "Meet - abc-defg-hij")?.service == "Google Meet")
        #expect(find("https://meet.google.com/abc-defg-hij", "Meet - abc-defg-hij")?.title == nil)
        #expect(find("https://meet.google.com/landing", "Google Meet") == nil)
        #expect(find("https://teams.microsoft.com/v2/", "(2) Cuộc họp | Data sync | Microsoft Teams")?.title == "Data sync")
        #expect(find("https://us02web.zoom.us/wc/123/join", "Zoom")?.service == "Zoom")
        #expect(find("https://example.com/meet.google.com", "x") == nil)
    }

    @Test func aMeetingsOwnAddressBeatsAChatLeftOpen() {
        let tabs = [("https://teams.microsoft.com/v2/", "Chat | Microsoft Teams"), ("https://meet.google.com/abc-defg-hij", "Meet – Review")]
        #expect(MeetingTab.find(tabs)?.service == "Google Meet")
        #expect(MeetingTab.find(Array(tabs.prefix(1)))?.service == "Microsoft Teams")
    }

    /// Safari records through WebKit, which has no tabs to ask for.
    @Test func safariIsAskedForItsTabs() {
        #expect(CallApp.of("com.apple.WebKit.GPU")?.scriptID == "com.apple.Safari")
        #expect(CallApp.of("company.thebrowser.browser.helper")?.scriptID == "company.thebrowser.Browser")
        #expect(CallApp.of("com.microsoft.edgemac.helper")?.scriptID == "com.microsoft.edgemac")
    }

    @Test func recordingMeetByItselfSwitchesOnWhatItNeeds() {
        var s = AppSettings()
        s.detectCalls = false
        s.setRule(.always, for: "Google Meet")
        #expect(s.detectCalls && s.readTabs && s.recordsMeet(withExtension: false) && s.callRules == ["Google Meet": .always])
        s.readTabs = false
        #expect(!s.recordsMeet(withExtension: true))
        s.meetNames = true
        #expect(s.recordsMeet(withExtension: true) && !s.recordsMeet(withExtension: false))
        s.detectCalls = false
        #expect(!s.recordsMeet(withExtension: true))
        s.setRule(.never, for: "Zoom")
        #expect(!s.detectCalls && s.callRules["Zoom"] == .never)
        s.setRule(nil, for: "Zoom")
        #expect(s.callRules["Zoom"] == nil && CallApp.services.contains("Zoom") && !CallApp.services.contains("Google Chrome"))
    }
}

struct VoiceTests {
    private func log(me: String? = nil, _ spans: [NamedSpan]) -> VoiceLog {
        var log = VoiceLog()
        log.me = me
        log.spans = spans
        return log
    }

    @Test func logClosesSpans() {
        var log = VoiceLog()
        log.speaking(["Lan"], at: 1)
        log.speaking(["Lan", "Tuấn"], at: 3)
        log.speaking(["Tuấn"], at: 4)
        log.finish(at: 6)
        #expect(log.spans == [NamedSpan("Lan", 1, 4), NamedSpan("Tuấn", 3, 6)])
    }

    @Test func voicesTakeTheNameShownOnThePage() {
        let heard = [SpeakerSpan(speaker: 1, t0: 0, t1: 5), SpeakerSpan(speaker: 2, t0: 5, t1: 9), SpeakerSpan(speaker: 1, t0: 20, t1: 20.3)]
        let (spans, names) = Voices.name(heard, from: log(me: "Kỳ", [NamedSpan("Lan", 0.5, 5.6), NamedSpan("Tuấn", 5.5, 9.4), NamedSpan("Kỳ", 10, 12)]))
        #expect(spans.map { names[Speaker.remote($0.speaker)] } == ["Lan", "Tuấn", "Lan"])
        #expect(spans.map(\.t0) == [0, 5, 20])
        #expect(!names.values.contains("Kỳ"))
    }

    @Test func oneVoiceSharedByTwoPeopleIsSplit() {
        // More people than the model can tell apart.
        let heard = [SpeakerSpan(speaker: 1, t0: 0, t1: 5), SpeakerSpan(speaker: 1, t0: 6, t1: 10)]
        let (spans, names) = Voices.name(heard, from: log([NamedSpan("Lan", 0.4, 5.4), NamedSpan("Mai", 6.4, 10.4)]))
        #expect(spans.map { names[Speaker.remote($0.speaker)] } == ["Lan", "Mai"])
    }

    @Test func worksWithoutAModelAndWithoutThePage() {
        let (spans, names) = Voices.name([], from: log([NamedSpan("Lan", 1.4, 3.4)]))
        #expect(spans.count == 1 && names == ["s1": "Lan"])
        let heard = [SpeakerSpan(speaker: 3, t0: 0, t1: 1)]
        #expect(Voices.name(heard, from: log([])).spans == heard)
    }

    @Test func theOnlyOtherPersonIsEveryVoice() {
        // Told apart too finely by sound, and the page never showed a meter: still one person.
        var log = VoiceLog()
        log.present(["Kỳ", "Duy"], me: "Kỳ")
        let heard = [SpeakerSpan(speaker: 1, t0: 0, t1: 30), SpeakerSpan(speaker: 2, t0: 31, t1: 34)]
        let (spans, names) = Voices.name(heard, from: log)
        #expect(spans.map(\.speaker) == [1, 1] && names == ["s1": "Duy"])
        // Somebody sitting beside them says too much to be a mistake.
        #expect(Voices.name(heard + [SpeakerSpan(speaker: 3, t0: 40, t1: 65)], from: log).spans.map(\.speaker) == [1, 1, 2])
    }

    @Test func theLiveSpeakerIsTheOneShown() {
        var log = VoiceLog()
        log.present(["Lan", "Tuấn"], me: "Kỳ")
        log.speaking(["Lan"], at: 1.4)
        log.speaking(["Lan", "Kỳ"], at: 4)
        log.speaking(["Tuấn"], at: 5.4)
        #expect(log.speaker(from: 1, to: 5) == "Lan")
        // Still talking: the page has not said that it ended.
        #expect(log.speaker(from: 5.2, to: 9) == "Tuấn")
        #expect(log.speaker(from: 0, to: 0.9) == nil)
    }

    @Test func speakersKeepTheirNumbersInASecondRun() {
        func turn(_ speaker: String, _ t0: Double, _ t1: Double) -> Turn { Turn(speaker: speaker, words: [SpokenWord("a", t0, t1)]) }
        let old = [turn("s1", 0, 10), turn("me", 10, 12), turn("s2", 12, 20), turn("s1", 20, 30)]
        // Another model counts the other way round and finds a third voice.
        let new = [SpeakerSpan(speaker: 2, t0: 0, t1: 10), .init(speaker: 1, t0: 12, t1: 20), .init(speaker: 2, t0: 20, t1: 26), .init(speaker: 3, t0: 26, t1: 30)]
        #expect(Voices.numbers(new, like: old) == [2: 1, 1: 2, 3: 3])
        // The user said that these two are one person.
        #expect(Voices.numbers(new, like: old, merged: ["s1"]) == [2: 1, 1: 2, 3: 1])
        #expect(Voices.numbers(new, like: []) == [1: 1, 2: 2, 3: 3])
    }

    @Test func mergedSpeakersShareTheirTurns() {
        var t = Transcript(engineID: "e", engineName: "e", seconds: 1, turns: [Turn(speaker: "s1", words: [SpokenWord("một", 0, 1)]),
                                                                               Turn(speaker: "s2", words: [SpokenWord("hai", 1.5, 2)])])
        t.merge("s2", into: "s1")
        #expect(t.turns.count == 1 && t.turns[0].text == "một hai" && t.turns[0].starts == [0, 1.5])
    }

    @Test func aBlinkOfThePageIsNotAVoice() {
        var log = VoiceLog()
        log.present(["Kỳ", "Duy"], me: nil)
        log.speaking(["Kỳ"], at: 0)
        log.finish(at: 0.2)
        #expect(Voices.name([SpeakerSpan(speaker: 1, t0: 0, t1: 30)], from: log).names.isEmpty)
    }

    @Test func withoutTheUsersNameTwoPeopleAreNotNamed() {
        // Either of the two may be the user, who is not one of the others' voices.
        var log = VoiceLog()
        log.present(["Kỳ", "Duy"], me: nil)
        log.speaking(["Kỳ"], at: 0)
        log.finish(at: 10)
        #expect(Voices.name([SpeakerSpan(speaker: 1, t0: 0, t1: 10)], from: log).names.isEmpty)
    }

    @Test func aRenamedPersonKeepsWhatTheySaid() {
        var log = VoiceLog()
        log.present(["iPhone", "Mai", "Kỳ"], me: "Kỳ")
        log.speaking(["iPhone"], at: 0)
        log.speaking([], at: 4)
        log.speaking(["iPhone"], at: 5)
        log.rename("iPhone", to: "Lan")
        log.speaking(["Lan"], at: 7)
        log.finish(at: 9)
        #expect(log.spans == [NamedSpan("Lan", 0, 4), NamedSpan("Lan", 5, 9)])
        #expect(log.people == ["Lan", "Mai"])
    }

    @Test func aVoiceNeverShownStaysNumbered() {
        let heard = [SpeakerSpan(speaker: 1, t0: 0, t1: 4), SpeakerSpan(speaker: 2, t0: 30, t1: 34)]
        let (spans, names) = Voices.name(heard, from: log([NamedSpan("Lan", 0, 4)]))
        #expect(spans[0].speaker != spans[1].speaker)
        #expect(names.count == 1)
    }
}

struct ExtensionTests {
    private func decode(_ json: String) throws -> MeetEvent { try JSONDecoder().decode(MeetEvent.self, from: Data(json.utf8)) }

    @Test func messagesOfBothExtensionVersionsAreRead() throws {
        let old = try decode(#"{"v":1,"at":10,"room":"abc-defg-hij","kind":"call","title":"Meet","me":"","people":["Lan"]}"#)
        #expect(old.people == ["Lan"] && old.service == nil && old.health == nil && old.lost == nil)
        let new = try decode(#"""
        {"v":1,"at":10,"room":"r","kind":"call","service":"Zoom","me":"Kỳ","people":["Lan"],"renamed":{"iPhone":"Lan"},
         "version":"1.2.0","health":{"tiles":2,"self":1}}
        """#)
        #expect(new.service == "Zoom" && new.renamed == ["iPhone": "Lan"] && new.health?["tiles"] == 2)
    }

    @Test func healthNamesWhatIsWrong() {
        func problem(_ counts: [String: Int], people: Int, version: String? = "1.2.0", knowsMe: Bool = false) -> CallHealth.Problem? {
            CallHealth(service: "Google Meet", version: version, counts: counts, people: people).problem(knowsMe: knowsMe)
        }
        #expect(problem([:], people: 2, version: nil) == .oldExtension)
        #expect(problem(["tiles": 0], people: 0) == .noPeople)
        #expect(problem(["tiles": 3], people: 0) == .noNames)
        #expect(problem(["self": 0], people: 3) == .noSelf)
        #expect(problem(["self": 0, "seconds": 30], people: 3, knowsMe: true) == nil)
        #expect(problem(["self": 1, "seconds": 90], people: 3) == .noVoices)
        #expect(problem(["self": 1, "seconds": 90, "sound": 4], people: 3) == nil)
    }

    @Test func meetingTitlesFromTheTab() {
        #expect(MeetingTab.title("Meet – Review tuần", service: "Google Meet") == "Review tuần")
        #expect(MeetingTab.title("(3) Data sync | Microsoft Teams", service: "Microsoft Teams") == "Data sync")
        #expect(MeetingTab.title("Zoom Meeting", service: "Zoom") == nil)
    }
}

struct PhraseTests {
    private let s = sampleRate

    @Test func everyPauseEndsAPhrase() {
        // 0-3 s, pause 0.5 s, 3.5-6 s, silence cut out, 20-24 s.
        let map = SpeechMap(speech: [0..<3 * s, 7 * s / 2..<6 * s, 20 * s..<24 * s], total: 30 * s)
        let phrases = map.phrases()
        #expect(phrases.count == 3)
        #expect(phrases.first?.lowerBound == 0 && phrases.last?.upperBound == map.count)
        #expect(zip(phrases, phrases.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(abs(phrases[0].upperBound - 13 * s / 4) < s / 100)
    }

    @Test func breathsAndSingleWordsStayWithTheirSentence() {
        let map = SpeechMap(speech: [0..<2 * s, 2 * s + s / 5..<5 * s, 6 * s..<6 * s + s / 4], total: 10 * s)
        #expect(map.phrases().count == 1)
        #expect(SpeechMap(speech: [], total: s).phrases().isEmpty)
        #expect(SpeechMap(speech: [0..<s / 4], total: s).phrases().count == 1)
    }
}
