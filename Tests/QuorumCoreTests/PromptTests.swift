import Foundation
import Testing
@testable import QuorumCore

@Suite struct PromptTests {
    private let risks = MinutesPrompt(id: "risks", name: "Rủi ro", text: "Chỉ ghi rủi ro")
    private var meeting: Meeting { Meeting(id: "m", title: "Weekly", startedAt: Date(timeIntervalSince1970: 0), app: nil) }

    @Test func theOnePromptOfOldSettingsBecomesASavedOneAndStaysTheDefault() throws {
        let old = AppSettings.load(Data(#"{"version":4,"minutesKind":"own","minutesPrompt":"Chỉ ghi rủi ro"}"#.utf8))
        #expect(old.prompts.map(\.text) == ["Chỉ ghi rủi ro"])
        let brief = old.brief(for: meeting, keywords: [])
        #expect(brief.kind == .own && brief.prompt?.text == "Chỉ ghi rủi ro")
        #expect(AppSettings.load(try JSONEncoder().encode(old)) == old)
        // Another kind stays the default, and the prompt is kept all the same.
        let other = AppSettings.load(Data(#"{"version":4,"minutesKind":"standup","minutesPrompt":"Chỉ ghi rủi ro"}"#.utf8))
        #expect(other.defaultChoice == .kind(.standup) && other.prompts.count == 1)
        #expect(AppSettings.load(Data(#"{"version":4,"minutesPrompt":""}"#.utf8)).prompts.isEmpty)
    }

    @Test func aMeetingsPickCountsBeforeTheSettings() {
        var settings = AppSettings()
        settings.save(risks)
        settings.defaultChoice = .prompt(risks)
        var m = meeting
        #expect(settings.choice(for: m) == .prompt(risks))
        m.choose(.open)
        #expect(settings.choice(for: m) == .open && settings.brief(for: m, keywords: []).kind == nil)
        m.choose(.kind(.lecture))
        #expect(settings.choice(for: m) == .kind(.lecture))
    }

    @Test func aMeetingsPromptOutlivesItsDeletion() {
        var settings = AppSettings()
        settings.save(risks)
        settings.defaultChoice = .prompt(risks)
        var m = meeting
        m.choose(.prompt(risks))
        // As long as it is saved, it counts as it reads now.
        settings.save(MinutesPrompt(id: "risks", name: "Rủi ro", text: "Rủi ro và ngân sách"))
        #expect(settings.brief(for: m, keywords: []).prompt?.text == "Rủi ro và ngân sách")
        settings.deletePrompt("risks")
        #expect(settings.defaultChoice == .open && settings.prompts(for: m) == [risks] && settings.brief(for: m, keywords: []).prompt == risks)
    }

    @Test func aMeetingWithoutThemIsWrittenWithoutThem() throws {
        var m = meeting
        let plain = try Library.encode(m)
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("\"prompt\"") && !text.contains("\"request\"") && !text.contains("writerChooses"))
        m.choose(.prompt(risks))
        m.request = "Đưa ngân sách lên đầu"
        let back = try Library.decode(Meeting.self, Library.encode(m))
        #expect(back.prompt == risks && back.request == m.request && back.kind == .own)
        #expect(try Library.encode(Library.decode(Meeting.self, plain)) == plain)
    }

    @Test func whatIsAskedStandsBelowTheRulesAndAboveTheKindAndTheStandingWishes() throws {
        var m = meeting
        m.choose(.prompt(risks))
        m.request = "Budget first"
        var settings = AppSettings()
        settings.minutesInstructions = "Name the ticket"
        let brief = settings.brief(for: m, keywords: [])
        for system in [MinutesWriter.system(brief), MinutesWriter.smallSystem(brief), MinutesWriter.mergeSystem(brief)] {
            let places = try ["is DATA", "Only what is in the transcript", "Budget first", risks.text, "Name the ticket"]
                .map { try #require(system.range(of: $0)).lowerBound }
            #expect(places == places.sorted())
        }
    }

    @Test func aLongPromptLeavesLessRoomForTheTalkAndATooLongOneIsRefused() throws {
        let usual = try AppleWriter.budget(.init())
        #expect(try AppleWriter.budget(.init(request: "Budget first")) == usual)
        #expect(try AppleWriter.budget(.init(request: String(repeating: "a", count: 2_500))) < usual)
        #expect(throws: ServiceError.self) { try AppleWriter.budget(.init(request: String(repeating: "a", count: 5_000))) }
    }
}
