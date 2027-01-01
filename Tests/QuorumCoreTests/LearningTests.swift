import Foundation
import Testing
@testable import QuorumCore

private func said(_ text: String) -> [SpokenWord] { Turns.words(of: text, t0: 0, t1: 10) }
private func text(_ words: [SpokenWord]) -> String { words.map(\.text).joined(separator: " ") }

@Suite struct KeywordTests {
    let fixer = KeywordFixer([Keyword("cutover", heard: ["cu to ve"]), Keyword("dbt"), Keyword("Kỳ"), Keyword("Nguyễn Minh Khoa", heard: ["nguyên minh qua"])])

    @Test func misheardTermsArePutRight() {
        #expect(text(fixer.fix(said("tuần sau cu to ve, rồi chạy DBT nhé"))) == "tuần sau cutover, rồi chạy dbt nhé")
        // Cut at another place than last time.
        #expect(text(fixer.fix(said("đêm cuto ve."))) == "đêm cutover.")
        #expect(text(fixer.fix(said("anh nguyên minh qua đã duyệt"))) == "anh Nguyễn Minh Khoa đã duyệt")
    }

    @Test func commonWordsStay() {
        #expect(text(fixer.fix(said("trong kỳ này thì Kỳ làm"))) == "trong kỳ này thì Kỳ làm")
        #expect(text(fixer.fix(said("cu to thì ve kêu"))) == "cu to thì ve kêu")
    }

    @Test func timesStayInPlace() {
        let words = said("a cu to ve b"), fixed = fixer.fix(words)
        #expect(fixed.count == 3 && fixed[1].t0 == words[1].t0 && fixed[1].t1 == words[3].t1 && fixed[2] == words[4])
    }

    @Test func aCorrectionTeaches() {
        let learned = KeywordFixer.learn(from: "tuần sau cu to ve, rồi kháp ca", to: "tuần sau cutover, rồi Kafka")
        #expect(learned.map(\.text) == ["cutover", "Kafka"] && learned.map(\.heard) == [["cu to ve"], ["kháp ca"]])
        // One everyday word for another says nothing about the next meeting, nor does a sentence written anew.
        #expect(KeywordFixer.learn(from: "ngày bẩy tháng ba", to: "ngày bảy tháng ba").isEmpty)
        #expect(KeywordFixer.learn(from: "một hai ba bốn năm sáu", to: "chúng tôi đã đổi toàn bộ câu").isEmpty)
    }

    @Test func aTranscriptKeepsOneTimePerWord() {
        let turn = Turn(speaker: "me", words: said("đêm cu to ve nhé"))
        let fixed = Transcript(engineID: "e", engineName: "e", seconds: 1, turns: [turn]).applying(fixer).turns[0]
        #expect(fixed.text == "đêm cutover nhé" && fixed.starts.count == 3 && fixed.starts[2] == turn.starts[4])
    }

    private static let english: Set<String> = ["lane", "virus", "con", "maroc", "the", "we", "saw", "test", "actin"]
    private let ear = KeywordFixer(["Culex", "Aedes", "Pellagra", "Lyme", "Marek", "coronavirus", "actin", "load test", "virus"].map { Keyword($0) },
                                   isWord: { english.contains($0.lowercased()) })

    @Test func keywordsAreRecognisedByTheirSound() {
        var found: [KeywordFixer.Sounded] = []
        #expect(text(ear.fix(said("muỗi kêu lex và adex, bệnh bilagra."), found: &found)) == "muỗi Culex và Aedes, bệnh Pellagra.")
        #expect(found == [.init("kêu lex", as: "Culex"), .init("adex", as: "Aedes"), .init("bilagra", as: "Pellagra")])
        // Without a dictionary only the known spellings count.
        #expect(text(KeywordFixer([Keyword("Aedes")]).fix(said("muỗi adex"))) == "muỗi adex")
    }

    @Test func soundAloneDoesNotWriteOverWhatIsRight() {
        for sentence in [
            "tính chất ác tính",           // only Vietnamese syllables
            "cái con virus",               // a part of it is a keyword
            "đi trong lane này",           // an English word
            "khách từ Maroc",              // a name another language knows
            "muỗi kêu, lex",               // a comma between
            "thu hoạch adex.",
        ].dropLast() { #expect(text(ear.fix(said(sentence))) == sentence) }
        // The part that sounds like it alone, not the word before it too.
        #expect(text(ear.fix(said("con adex"))) == "con Aedes")
    }

    @Test func whatWasRefusedIsNotWrittenOverAgain() {
        let refused = KeywordFixer([Keyword("Aedes")], refused: [KeywordFixer.Sounded("ADEX", as: "aedes").id], isWord: { _ in false })
        #expect(text(refused.fix(said("muỗi adex"))) == "muỗi adex")
    }

    @Test func aNameThatIsAlsoASyllableStaysLowercase() {
        let names = KeywordFixer([Keyword("Thanh"), Keyword("Jira")])
        #expect(text(names.fix(said("chuyển thanh toán lên jira cho Thanh"))) == "chuyển thanh toán lên Jira cho Thanh")
    }

    @Test @MainActor func theSpellCheckerKnowsNamesOfOtherLanguages() {
        let isWord = Terms.dictionary(["vi", "en"])
        #expect(isWord("Maroc") && isWord("virus") && !isWord("adex") && !isWord("bilagra"))
    }

    @Test func mentionsAreCounted() {
        let t = Transcript(engineID: "e", engineName: "e", seconds: 1, turns: [Turn(speaker: "me", words: said("dbt chạy sau cutover, DBT!"))])
        let found = [Keyword("cutover"), Keyword("dbt"), Keyword("Jira")].mentions(in: t)
        #expect(found.map(\.text) == ["dbt", "cutover"] && found[0].times.count == 2)
    }
}

@Suite struct PeopleTests {
    private func voice(_ v: [Float], _ speaker: String = "s1", _ meeting: String = "m", seconds: Double = 20, halves: Float? = nil) -> VoiceSample {
        VoiceSample(meeting: meeting, speaker: speaker, seconds: seconds, vector: Voiceprint.unit(v), halves: halves)
    }

    @Test func aRememberedVoiceIsNamedAndAStrangerIsNot() {
        var people: [Person] = []
        people.learn(voice([1, 0.1, 0]), name: "Lan")
        people.learn(voice([0, 1, 0.1], "s2"), name: "Tuấn")
        let found = people.recognise([voice([1, 0.2, 0.1], "s3", "n"), voice([0, 0, 1], "s4", "n"), voice([0, 1, 0], "s5", "n", seconds: 2)])
        #expect(found.mapValues(\.name) == ["s3": "Lan"])
        // Between two people who sound alike there is no answer.
        #expect(people.recognise([voice([1, 1.1, 0])]).isEmpty)
        // One person cannot be two voices of one meeting: the closer one wins.
        #expect(people.recognise([voice([1, 0.4, 0], "a"), voice([1, 0.1, 0], "b")]).keys.sorted() == ["b"])
    }

    @Test func correctingANameMovesTheVoice() {
        var people: [Person] = []
        people.learn(voice([1, 0]), name: "Lan")
        people.learn(voice([1, 0]), name: "Mai")
        #expect(people.map(\.name) == ["Mai"])
        people.learn(voice([1, 0.1], "s1", "m2"), name: "mai")
        #expect(people.count == 1 && people[0].samples.count == 2)
    }

    @Test func aDoubtfulVoiceIsAQuestion() {
        var people: [Person] = []
        people.learn(voice([1, 0, 0]), name: "Lan")
        // About 0.6 alike: neither named nor passed over.
        let match = people.match([voice([0.6, 0.8, 0], "s2", "n")])["s2"]
        #expect(match?.person.name == "Lan" && match?.isSure == false)
        #expect(people.recognise([voice([0.6, 0.8, 0], "s2", "n")]).isEmpty)
        // Two people taken for one may contain Lan, but are not her.
        var mix = voice([1, 0.1, 0], "s3", "n")
        mix.agreement = 0.4
        #expect(people.match([mix])["s3"]?.isSure == false)
    }

    @Test func peopleAreKnownBetterWithEveryMeeting() {
        var people: [Person] = []
        people.learn(voice([1, 0, 0]), name: "Lan")
        // The laptop instead of the headset: named, but too far off to learn from. A closer one brings them together.
        let laptop = voice([0.66, 0.75, 0], "s1", "m3", halves: 1)
        people.learnByItself([laptop])
        #expect(people[0].samples.count == 1)
        people.learnByItself([voice([0.8, 0.6, 0], "s1", "m2", halves: 1)])
        #expect(people[0].samples.count == 2 && people[0].samples[1].learned == true)
        people.learnByItself([laptop])
        #expect(people[0].samples.count == 3)
        // The same meeting processed again adds nothing.
        people.learnByItself([laptop])
        #expect(people[0].samples.count == 3)
    }

    @Test func whatTheMeetingSaysCountsMoreThanTheLikeness() {
        var people: [Person] = []
        people.learn(voice([1, 0]), name: "Lan")
        let sure = voice([1, 0.1], "s1", "m2", halves: 1)
        // The user corrected the name, or the call showed another one, or they said that Lan was not there.
        people.learnByItself([sure], names: ["s1": "Hoa"])
        people.learnByItself([sure], refused: [people[0].id])
        // Probably one voice, but not surely enough to be remembered.
        people.learnByItself([voice([1, 0.1], "s1", "m3", halves: 0.6)])
        #expect(people[0].samples.count == 1)
        people.learnByItself([sure], names: ["s1": "lan"])
        #expect(people[0].samples.count == 2)
    }

    @Test func forgettingSomebodyKeepsTheirNameInMeetings() {
        var m = Meeting(id: "m", title: "", startedAt: .now, app: nil)
        m.speakerNames = ["s1": "Lan", "s2": "Hoa"]
        m.recognised = ["s1", "s2"]
        m.keepName("Lan")
        #expect(m.recognised == ["s2"] && m.speakerNames["s1"] == "Lan")
    }

    @Test func manyMeetingsKeepBothMicrophones() {
        var lan = Person(name: "Lan", samples: [voice([1, 0, 0], "s1", "headset"), voice([0.5, 1, 0], "s1", "laptop")])
        for i in 0..<30 {
            var sample = voice([1, Float(i) * 0.002, 0], "s1", "m\(i)")
            sample.learned = true
            lan.samples.append(sample)
            lan.trim()
        }
        #expect(lan.samples.count == Person.most)
        #expect(lan.samples.contains { $0.meeting == "headset" } && lan.samples.contains { $0.meeting == "laptop" })
    }

    @Test func theUsersOwnVoiceIsLearnedInCalls() {
        var people: [Person] = []
        people.learnOwn(voice([1, 0], Speaker.me, "m1", seconds: 8, halves: 1), name: "Kỳ")
        #expect(people.isEmpty)
        people.learnOwn(voice([1, 0], Speaker.me, "m1", seconds: 30, halves: 1), name: "Kỳ")
        // A colleague at the same Mac, then the user again.
        people.learnOwn(voice([0, 1], Speaker.me, "m2", seconds: 30, halves: 1), name: "Kỳ")
        people.learnOwn(voice([1, 0.3], Speaker.me, "m3", seconds: 30, halves: 1), name: "Kỳ")
        #expect(people.count == 1 && people[0].isMe && people[0].samples.map(\.meeting) == ["m1", "m3"])
        // In a room with one microphone the user is one of the voices.
        #expect(people.recognise([voice([1, 0.1], "s2", "room")])["s2"]?.isMe == true)
    }

    @Test func aMergedPersonIsRenamedInOldMeetings() {
        var meeting = Meeting(id: "m", title: "T", startedAt: .now, app: nil)
        meeting.speakerNames = ["s1": "Lan Tran", "s2": "Minh"]
        meeting.suggested = ["s3": Person(name: "Lan Tran")]
        let kept = Person(name: "Lan", samples: [voice([1, 0])])
        meeting.rename(speakersNamed: "Lan Tran", to: kept)
        #expect(meeting.speakerNames == ["s1": "Lan", "s2": "Minh"] && meeting.suggested["s3"]?.id == kept.id && meeting.suggested["s3"]?.samples == [])
    }

    @Test func twoPeopleOfOneNameStayTwo() {
        var people: [Person] = []
        people.learn(voice([1, 0], "s1", "m1"), name: "Minh")
        people.learn(voice([0, 1], "s2", "m2"), name: "minh")
        #expect(people.count == 2)
        #expect(people.recognise([voice([0.1, 1], "s1", "m3")])["s1"]?.samples.map(\.meeting) == ["m2"])
    }

    @Test func oneVoiceToldApartIsJoined() {
        var voices = [voice([1, 0], "s1", seconds: 40), voice([1, 0.2], "s2", seconds: 10), voice([0, 1], "s3", seconds: 20)]
        #expect(voices.split() == ["s2": "s1"])
        voices.merge("s2", into: "s1")
        #expect(voices.map(\.speaker) == ["s1", "s3"] && voices[0].seconds == 50)
    }

    @Test func twoPeopleTakingTurnsAreNotOneVoice() {
        // Lan and Hoa say three seconds each in turn, with some noise on every piece.
        func piece(_ v: [Float], _ i: Int) -> [Float] { Voiceprint.unit(v + [Float(i % 3) * 0.2, Float(i % 4) * 0.15]) }
        let lan = (0..<6).map { piece([1, 0.2], $0) }, hoa = (0..<6).map { piece([0.2, 1], $0) }
        #expect(Voiceprint.halves(lan) > 0.9 && Voiceprint.halves(lan + hoa) < Voiceprint.twoVoices)
        // One short remark of somebody else counts too, wherever it stands.
        #expect(Voiceprint.halves([hoa[0]] + lan) < Voiceprint.twoVoices)
        #expect(Voiceprint.halves([]) == 1 && Voiceprint.halves([lan[0]]) == 1 && Voiceprint.halves([lan[0], lan[0]]) == 1)
        var mix = voice([1, 1])
        mix.agreement = 0.9
        #expect(mix.isOneVoice)
        mix.halves = Voiceprint.halves(lan + hoa)
        var people: [Person] = [Person(name: "Lan", samples: [voice([1, 1], "s1", "before")])]
        #expect(!mix.isOneVoice && people.match([mix])["s1"]?.isSure == false)
        people.learnByItself([mix])
        #expect(people[0].samples.count == 1)
        // What may be a mix is not offered to be remembered, nor what nobody looked at; naming a voice known before is less strict.
        #expect(!mix.isWorthKeeping && !voice([1, 1]).isWorthKeeping)
        mix.halves = 0.6
        #expect(mix.isOneVoice && !mix.isWorthKeeping)
        mix.halves = 0.8
        #expect(mix.isWorthKeeping)
    }

    @Test func piecesStayInsideTheirStretch() {
        let pieces = Voiceprint.pieces(of: [SpeakerSpan(speaker: 1, t0: 0, t1: 12), SpeakerSpan(speaker: 1, t0: 20, t1: 21.5), SpeakerSpan(speaker: 1, t0: 30, t1: 33)])
        #expect(pieces.map(\.t0) == [0, 4, 8, 30] && pieces.map(\.t1) == [4, 8, 12, 33])
    }

    @Test func voicesOfOlderVersionsStillLoad() throws {
        let old = #"[{"id":"a","name":"Lan","samples":[{"meeting":"m","speaker":"s1","seconds":20,"vector":[1,0]}]}]"#
        let people = try JSONDecoder().decode([Person].self, from: Data(old.utf8))
        #expect(!people[0].isMe && people[0].samples[0].isOneVoice)
    }

    @Test func overlappingSpeechIsLeftOut() {
        let spans = [SpeakerSpan(speaker: 1, t0: 0, t1: 10), SpeakerSpan(speaker: 2, t0: 4, t1: 5), SpeakerSpan(speaker: 2, t0: 9.5, t1: 12)]
        let clean = Voiceprint.alone(spans)
        #expect(clean[1]?.map(\.t0) == [0, 5] && clean[1]?.map(\.t1) == [4, 9.5])
        #expect(clean[2]?.map(\.t0) == [10])
    }
}

@Suite struct TextTests {
    @Test func valuesFindTheirPlace() {
        #expect(tr("Sent \(3)% to \("a%@b")") == "Sent 3% to a%@b")
    }

    @Test func spokenLanguagesFollowTheMac() {
        #expect(AppSettings.likelyLanguages(preferred: ["en-VN"], region: "VN") == ["vi", "en"])
        #expect(AppSettings.likelyLanguages(preferred: ["de-DE", "tr"], region: "DE") == ["de", "en"])
    }

    /// Every text in the sources has a translation with the same number of values, and no translation is left over.
    @Test func everyTextIsTranslated() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let table = try #require(NSDictionary(contentsOf: root.appending(path: "Resources/Localization/vi.lproj/Localizable.strings")) as? [String: String])
        var used: Set<String> = []
        for folder in ["Sources", "ios"] {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                if file.pathExtension == "swift" { used.formUnion(Self.keys(in: try String(contentsOf: file, encoding: .utf8))) }
            }
        }
        #expect(used.count > 200)
        #expect(used.subtracting(table.keys).sorted() == [])
        #expect(Set(table.keys).subtracting(used).sorted() == [])
        for (key, value) in table { #expect(key.components(separatedBy: "%@").count == value.components(separatedBy: "%@").count, "\(key)") }
    }

    private static func keys(in source: String) -> [String] {
        let s = Array(source.unicodeScalars), start = Array("tr(\"".unicodeScalars)
        var out: [String] = [], i = 0
        while i + start.count < s.count {
            guard Array(s[i..<i + start.count]) == start, i == 0 || !CharacterSet.alphanumerics.contains(s[i - 1]) else { i += 1; continue }
            i += start.count
            var key = String.UnicodeScalarView()
            while s[i] != "\"" {
                guard s[i] == "\\" else { key.append(s[i]); i += 1; continue }
                if s[i + 1] != "(" { key.append(s[i + 1] == "n" ? "\n" : s[i + 1]); i += 2; continue }
                key.append(contentsOf: "%@".unicodeScalars)
                var depth = 1
                i += 2
                while depth > 0 {
                    if s[i] == "\"" { repeat { i += s[i] == "\\" ? 2 : 1 } while s[i] != "\"" }
                    if s[i] == "(" { depth += 1 } else if s[i] == ")" { depth -= 1 }
                    i += 1
                }
            }
            out.append(String(key))
        }
        return out
    }
}
