import Foundation
import Testing
@testable import QuorumCore

/// The files in `Tests/Version02` were written by the code of version 0.2 itself. They must open as they are.
@Suite struct Version02Tests {
    private static let files = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Version02")
    private let id = "2026-12-30-100640-ab12"

    /// A copy, because opening may write.
    private func library() throws -> Library {
        let root = FileManager.default.temporaryDirectory.appending(path: "quorum-02-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: Self.files, to: root)
        return try Library(root: root)
    }

    @Test func settingsKeepEveryChoiceAndStartNothing() throws {
        let (s, isWhole) = AppSettings.read(try Data(contentsOf: Self.files.appending(path: "settings.json")))
        #expect(isWhole && s.welcomed && s.appLanguage == "vi" && s.languages == ["vi", "en"])
        #expect(s.autoProcess == .onPower && s.quality == .own && s.minutesKind == nil && !s.nothingLeaves && !s.liveTranscript)
        #expect(s.engines == ["cohere-2", "whisper-turbo"] && s.writers == ["ollama", "mine"] && s.localWriter == "qwen3.5:9b")
        #expect(s.keywords.map(\.text) == ["Airflow", "dbt"] && s.keywords[0].heard == ["e flow"])
        #expect(s.providers.last?.sshHost == "gpu" && s.providers.last?.budget == 30_000)
        #expect(s.useCalendar && s.readTabs && s.meetNames && s.detectCalls && s.minutesLanguage == "vi" && s.minutesInstructions == "Ghi mã Jira")
        #expect(s.outputs.map(\.id) == ["notion", "folder", "webhook", "command"] && s.outputs.map(\.isAuto) == [true, false, false, false])
        #expect(s.outputs.allSatisfy(\.isOn) && s.outputs[1].config["folder"] == "/tmp/v" && s.outputs[2].request?.url == "https://example.com/hook")
        #expect(AppSettings.load(try JSONEncoder().encode(s)) == s)
    }

    @Test func aMeetingOpensWithEverythingInIt() throws {
        let library = try library(), all = library.stored()
        #expect(all.map(\.title) == ["Họp lúc 12:00", "Chốt lịch cutover Airflow"])
        let m = try #require(library.meeting(id))
        #expect(m.titleEdited && m.duration == 61 && m.state == .processed && m.app == "Google Meet" && m.notes == "[00:12] hỏi lại vụ billing")
        #expect(m.speakerNames == ["me": "Kỳ", "s1": "Lan", "s2": "Minh"] && m.recognised == ["s2"] && m.problems == ["Gemini: 429"])
        #expect(m.transcriptID == "cohere-2" && m.minutesID == "ollama" && m.transcriptPicked && !m.minutesPicked && !m.stopped && m.kind == nil)
        #expect(m.sent.map(\.destination) == ["notion", "folder"] && m.sent[0].link == "https://www.notion.so/p")

        let transcripts = library.transcripts(id), run = try #require(library.minutes(id).first)
        #expect(transcripts.map(\.id) == ["cohere-2", "whisper-turbo"] && transcripts[0].isEdited && transcripts[0].turns.count == 3)
        #expect(transcripts[0].turns[1].text == "Ổn chị, các model dbt đã pass." && transcripts[0].turns[1].starts.count == 7)
        #expect(run.minutes.actions == [{ var a = Minutes.Action(task: "Viết rollback", owner: "Minh", due: "thứ tư", t: 20); a.done = true; return a }()])
        // They do not say whether the user changed them, so they are treated as if.
        #expect(run.isEdited && run.minutes.kind == nil && run.minutes.topics[0].points[0].t == 11)
        #expect(library.voices(id)?.people == ["Lan", "Minh"] && library.voices(id)?.me == "Kỳ")
        #expect(Markdown.document(m, minutes: run.minutes, transcript: transcripts[0]).contains("## Open questions"))
    }

    @Test func rememberedVoicesStillFindTheirPeople() throws {
        let library = try library(), people = library.people(), samples = library.samples(id)
        #expect(people.map(\.name) == ["Lan", "Minh"] && samples.map(\.speaker) == ["s1", "s2"])
        #expect(people.recognise(samples).mapValues(\.name) == ["s1": "Lan", "s2": "Minh"])
    }
}
