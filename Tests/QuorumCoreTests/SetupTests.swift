import Foundation
import Testing
@testable import QuorumCore

@Suite struct PresetTests {
    private func mac(_ memory: Int, _ chip: String = "Apple M4") -> Capability { Capability(memory: memory, chip: chip) }

    @Test(arguments: [8, 16, 18, 24, 32, 36, 64, 128]) func everyModelFitsTheMac(_ memory: Int) {
        for quality in Quality.allCases {
            let choice = ModelChoice(quality, on: mac(memory))
            #expect(choice.writer.memory <= memory)
            #expect(choice.wait >= 1)
        }
        let fast = ModelChoice(.fast, on: mac(memory)), balanced = ModelChoice(.balanced, on: mac(memory)), best = ModelChoice(.best, on: mac(memory))
        #expect(fast.writer.bytes <= balanced.writer.bytes && balanced.writer.bytes <= best.writer.bytes)
        #expect(fast.wait <= balanced.wait && balanced.wait <= best.wait)
    }

    @Test func automaticFollowsTheMemoryOfTheMac() {
        #expect(ModelChoice(.automatic, on: mac(8)) == ModelChoice(.balanced, on: mac(8)))
        #expect([8, 16, 24].map { ModelChoice(.automatic, on: mac($0)).engine } == ["cohere-2-compact", "cohere-2-compact", "cohere-2"])
        #expect(ModelChoice(.automatic, on: mac(16)) == ModelChoice(.balanced, on: mac(16)))
        #expect(ModelChoice(.automatic, on: mac(32)) == ModelChoice(.best, on: mac(32)))
        #expect(ModelChoice(.automatic, on: mac(32)).writer.id != ModelChoice(.automatic, on: mac(16)).writer.id)
    }

    /// Somebody of 0.2 has the full model, which the compact one does not beat.
    @Test func aModelThatIsHereIsNotExchangedForItsEqual() {
        #expect(ModelChoice(.automatic, on: mac(16), having: ["cohere-2"]).engine == "cohere-2")
        #expect(ModelChoice(.fast, on: mac(16), having: ["cohere-2"]).engine == "cohere-2-nano")
        for quality in [Quality.automatic, .balanced] {
            let promise = ModelChoice(quality, on: mac(16), having: ["cohere-2"]).promise(for: quality, on: mac(16), having: ["cohere-2"])
            #expect(promise == ModelChoice(quality, on: mac(16)).promise(for: quality, on: mac(16)))
        }
        #expect(ModelChoice(.automatic, on: mac(16), having: ["cohere-2-nano", "sortformer"]).engine == "cohere-2-compact")
    }

    @Test func bestIsOfferedOnlyWhereItIsBetter() {
        #expect([8, 16, 18].allSatisfy { ModelChoice.levels(on: mac($0)) == [.automatic, .fast, .balanced] })
        #expect([24, 32, 64].allSatisfy { ModelChoice.levels(on: mac($0)).last == .best })
        // With the full speech model here already, a Mac of 24 GB has nothing more to get.
        #expect(!ModelChoice.levels(on: mac(24), having: ["cohere-2"]).contains(.best) && ModelChoice.levels(on: mac(32), having: ["cohere-2"]).contains(.best))
    }

    @Test func fasterChipsWaitLess() {
        #expect(mac(16, "Apple M1").speed < mac(16, "Apple M4").speed)
        #expect(mac(16, "Apple M4").speed == 1)
        #expect(mac(48, "Apple M4 Pro").speed < mac(48, "Apple M4 Max").speed)
        #expect(mac(16, "Apple M9").speed > 1)
        #expect(mac(16, "").speed == 1)
        #expect(ModelChoice(.balanced, on: mac(16, "Apple M1")).wait > ModelChoice(.balanced, on: mac(16)).wait)
    }

    @Test func thisMacIsRead() {
        let here = Capability.here(onPower: true)
        #expect(here.memory > 0 && here.chip.hasPrefix("Apple"))
    }

    @Test func aNewUserStartsWithAutomaticMinutesAndAnOldOneKeepsTheirs() {
        let new = AppSettings.load(nil)
        #expect(new.autoProcess == .afterStop && new.quality == .automatic && new.minutesKind == nil && new.shortcut == .standard)
        // As 0.2 saved it, and as 0.1 did, which knew no such setting.
        let old = AppSettings.load(Data(#"{"welcomed":true,"autoProcess":"never","engines":["cohere-2-nano"],"writers":["gemini"]}"#.utf8))
        #expect(old.autoProcess == .never && old.quality == .own && old.engines == ["cohere-2-nano"] && old.writers == ["gemini"])
        #expect(AppSettings.load(Data(#"{"language":"vi"}"#.utf8)).autoProcess == .never)
        #expect(AppSettings.load(Data(#"{"autoProcess":"onPower"}"#.utf8)).autoProcess == .onPower)
    }

    @Test func settingsComeBackAsTheyWereSaved() throws {
        var s = AppSettings()
        s.quality = .best
        s.prompts = [MinutesPrompt(name: "Rủi ro", text: "Chỉ ghi rủi ro")]
        s.defaultChoice = .prompt(s.prompts[0])
        s.shortcut = Shortcut(code: 46, modifiers: [.command, .shift], key: "M")
        #expect(AppSettings.load(try JSONEncoder().encode(s)) == s)
        #expect(AppSettings.load(Data(#"{"welcomed":true,"quality":"cosmic"}"#.utf8)).welcomed)
    }

    @Test func theWriterOnThisMacIsSetInOnePlace() {
        var s = AppSettings()
        let choice = ModelChoice(.balanced, on: mac(16))
        #expect(s.localWriter.isEmpty && !s.uses(choice))
        s.localWriter = choice.writer.id
        s.engines = [choice.engine]
        #expect(s.uses(choice))
        s.providers.removeAll { $0.id == "ollama" }
        s.localWriter = "a"
        #expect(s.localWriter == "a" && s.providers.first?.id == "ollama")
    }

    @Test func goingOnlineNeverStartsSendingByItself() {
        var s = AppSettings()
        s.write(with: "gemini")
        #expect(s.writers == ["gemini"] && s.autoProcess == .never)
        // The user's own yes stays when they change the service, and going back to the Mac needs none.
        s.autoProcess = .afterStop
        s.write(with: "openai")
        #expect(s.autoProcess == .afterStop)
        s.write(with: "ollama")
        #expect(s.writers == ["ollama"] && s.autoProcess == .afterStop)
        s.write(with: "nobody")
        #expect(s.writers == ["ollama"])
    }
}

@Suite struct AutomationTests {
    private func verdict(_ when: AppSettings.AutoProcess, inCall: Bool = false, ready: Bool = true, power: Bool = true, saves: Bool = false) -> Automation.Verdict {
        Automation.verdict(when, inCall: inCall, modelsReady: ready, on: Capability(memory: 16, chip: "Apple M4", onPower: power, savesEnergy: saves))
    }

    @Test func nothingRunsDuringACall() {
        #expect(verdict(.afterStop) == .start)
        #expect(verdict(.afterStop, inCall: true) == .wait(.call))
        #expect(verdict(.onPower, inCall: true) == .wait(.call))
        #expect(verdict(.never, inCall: true) == .never && verdict(.never) == .never)
    }

    @Test func batteryAndModelsAreWaitedFor() {
        #expect(verdict(.onPower, power: false) == .wait(.power) && verdict(.onPower) == .start)
        #expect(verdict(.afterStop, power: false) == .start)
        #expect(verdict(.afterStop, power: false, saves: true) == .wait(.power))
        #expect(verdict(.afterStop, power: true, saves: true) == .start)
        #expect(verdict(.afterStop, ready: false) == .wait(.models))
    }

    @Test func paceForgetsAPauseAndAnotherDownload() {
        var pace = Pace()
        let t = Date(timeIntervalSince1970: 0)
        #expect(pace.seconds(for: 100) == nil)
        pace.add(0, at: t)
        pace.add(50, at: t + 2)
        #expect(pace.seconds(for: 100) == nil)
        pace.add(100, at: t + 5)
        #expect(pace.seconds(for: 200) == 10)
        // Asleep for an hour, then twice as fast.
        pace.add(100, at: t + 3600)
        #expect(pace.seconds(for: 200) == nil)
        pace.add(300, at: t + 3605)
        #expect(pace.seconds(for: 200) == 5)
        pace.add(10, at: t + 3606)
        #expect(pace.seconds(for: 200) == nil)
    }

    @Test func aClickIsNotAVoice() {
        var ear = Hearing()
        for level in [0.001, 0.5, 0.001, 0.002, 0.4, 0.001] as [Float] { ear.add(level) }
        #expect(!ear.isHeard)
        for _ in 0..<4 { ear.add(0.05) }
        #expect(ear.isHeard)
        for _ in 0..<50 { ear.add(0) }
        #expect(ear.isHeard)
    }
}

@Suite struct KindTests {
    private var meeting: Meeting {
        var m = Meeting(id: "m", title: "Lan / Minh", startedAt: Date(timeIntervalSince1970: 0), app: nil)
        m.duration = 100
        return m
    }

    @Test func theWriterChoosesUnlessTheUserDid() {
        let open = MinutesWriter.system(.init(language: "vi"))
        for kind in MinutesKind.guessed { #expect(open.contains("\(kind.rawValue): \(kind.sign)")) }
        #expect(!open.contains("\"own\"") && open.contains(#""kind": "general | oneOnOne"#))
        let lecture = MinutesWriter.system(.init(language: "vi", kind: .lecture))
        #expect(lecture.contains(MinutesKind.lecture.guide) && !lecture.contains(MinutesKind.standup.sign) && !lecture.contains("\"kind\""))
    }

    @Test func theUsersOwnPromptAndNotesReachTheWriter() {
        let brief = MinutesWriter.Brief(language: "en", instructions: "Name the ticket", kind: .own, prompt: .init(name: "Risks", text: "Only risks, worst first"))
        #expect(MinutesWriter.system(brief).contains("Only risks, worst first") && MinutesWriter.system(brief).contains("Name the ticket"))
        #expect(MinutesWriter.mergeSystem(brief).contains("Only risks, worst first"))
        var m = meeting
        m.notes = "[00:12] ★ giá"
        let user = MinutesWriter.user(lines: ["[00:01] Lan: a"], meeting: m)
        #expect(user.contains(m.startedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))) && user.components(separatedBy: "Friday ").count == 3)
        #expect(user.contains("“Lan / Minh”") && user.contains("[00:12] ★ giá") && user.contains("★ marks"))
    }

    @Test func theSchemaIsJSONInTheOrderOfTheShape() throws {
        for brief in [MinutesWriter.Brief(), .init(kind: .standup)] {
            let text = MinutesWriter.schema(brief)
            let schema = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let fields = try #require(schema["required"] as? [String])
            #expect(fields == (brief.kind == nil ? ["kind"] : []) + ["title", "summary", "topics", "decisions", "actions", "questions", "terms"])
            #expect(Set(fields) == Set((schema["properties"] as? [String: Any] ?? [:]).keys))
            let places = fields.map { text.range(of: "\"\($0)\":")!.lowerBound }
            #expect(places == places.sorted())
        }
    }

    @Test func kindsAreReadFromTheAnswerAndFromDisk() throws {
        let m = try MinutesWriter.parse(#"{"kind":"standup","title":"T","summary":"S","topics":[]}"#, duration: 10)
        #expect(m.kind == .standup)
        #expect(try MinutesWriter.parse(#"{"kind":"party","title":"T","summary":"S"}"#, duration: 10).kind == nil)
        // Minutes and meetings of 0.2 know no kind; one of a later version does not lose them.
        let old = try JSONDecoder().decode(Minutes.self, from: Data(#"{"title":"T","summary":"S","topics":[],"decisions":[],"actions":[],"questions":[]}"#.utf8))
        #expect(old.kind == nil)
        let later = try JSONDecoder().decode(Minutes.self, from: Data(#"{"title":"T","summary":"S","topics":[],"decisions":[],"actions":[],"questions":[],"kind":"podcast"}"#.utf8))
        #expect(later.kind == .general)
        var asked = meeting
        asked.kind = .lecture
        #expect(try JSONDecoder().decode(Meeting.self, from: JSONEncoder().encode(asked)).kind == .lecture)
    }

    @Test func aLectureHasQuestionsToReview() {
        let minutes = Minutes(title: "", summary: "S", questions: [.init("TLB là gì?")], kind: .lecture)
        #expect(Markdown.document(meeting, minutes: minutes, transcript: nil).contains("## Questions to review"))
    }
}

@Suite struct PriceAndShortcutTests {
    private func provider(_ id: String, _ model: String) -> LLMProvider { LLMProvider(id: id, name: id, kind: .openAI, baseURL: "https://x", model: model) }

    @Test func onlyKnownPricesAreShown() throws {
        let cheap = try #require(Prices.hour(provider("openai", "gpt-6-luna"))), good = try #require(Prices.hour(provider("anthropic", "claude-sonnet-5-6-20261101")))
        #expect(cheap < 0.01 && good > cheap && good < 0.2)
        // The longest name counts, not the first that fits.
        #expect(Prices.hour(provider("gemini", "gemini-3.5-flash-lite")) != Prices.hour(provider("gemini", "gemini-3.8-flash")))
        // The same model has another price at another service.
        #expect(Prices.hour(provider("openrouter", "openai/gpt-oss-120b")) == nil && Prices.hour(provider("openai", "gpt-9")) == nil && Prices.hour(provider("openai", "")) == nil)
    }

    @Test func aFirstModelIsTakenFromTheServicesList() {
        #expect(Prices.suggested("openai", from: ["gpt-5", "gpt-6-luna-2026-10-01", "gpt-6-luna"]) == "gpt-6-luna")
        #expect(Prices.suggested("anthropic", from: ["claude-haiku-5-5-20261001"]) == "claude-haiku-5-5-20261001")
        #expect(Prices.suggested("openai", from: ["gpt-5"]) == nil && Prices.suggested("mine", from: ["a"]) == nil)
    }

    @Test func shortcutsReadLikeMenusAndLeaveTypingAlone() {
        #expect(Shortcut.standard.label == "⌃⌥R" && Shortcut.standard.isUsable)
        #expect(Shortcut(code: 46, modifiers: [.command, .shift, .control, .option], key: "M").label == "⌃⌥⇧⌘M")
        #expect(!Shortcut(code: 15, modifiers: [], key: "R").isUsable && !Shortcut(code: 15, modifiers: [.shift, .option], key: "R").isUsable)
        #expect(Shortcut(code: 96, modifiers: [], key: "F5").isUsable && !Shortcut(code: 3, modifiers: [], key: "F").isUsable)
        #expect(Shortcut.name(ofKey: 49) == "Space" && Shortcut.name(ofKey: 15) == nil)
    }
}
