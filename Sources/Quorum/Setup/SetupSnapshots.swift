#if DEBUG
    import QuorumCore
    import SwiftUI

    extension Snapshots {
        /// Every step of the set-up and every page of the settings, with made-up states; the settings are put back afterwards.
        static func shootSetup(_ model: AppModel, _ file: (String) -> URL) async {
            guard ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil else { return }
            let saved = model.settings
            defer { model.settings = saved }
            var fresh = AppSettings()
            fresh.appLanguage = saved.appLanguage
            fresh.languages = ["vi", "en"]
            model.settings = fresh
            func sheet(_ step: SetupSheet.Step, _ check: SoundCheck, online: Bool = false) -> SetupSheet {
                SetupSheet(model: model, step: step, check: check, online: online)
            }
            await shoot(sheet(.sound, SoundCheck()), 600, 470, file("setup-1-start"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, mine: true)), 600, 470, file("setup-1-half"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, mine: true, others: true)), 600, 470, file("setup-1-heard"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, mine: true, isDeaf: true)), 600, 470, file("setup-1-deaf"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, others: true)), 600, 470, file("setup-1-mute"))
            await shoot(sheet(.sound, SoundCheck(showing: .refused)), 600, 470, file("setup-1-refused"))
            await shoot(sheet(.sound, SoundCheck(showing: .done, mine: true, others: true)), 600, 470, file("setup-1-done"))
            await shoot(sheet(.sound, SoundCheck(showing: .failed("The audio device is busy."))), 600, 470, file("setup-1-failed"))
            model.setup.choose(.best)
            await shoot(sheet(.models, SoundCheck()), 600, 470, file("setup-2-start"))
            model.setup.pretend(0.43, secondsLeft: 760)
            await shoot(sheet(.models, SoundCheck()), 600, 470, file("setup-2-loading"))
            model.setup.pretend(nil)
            model.setup.choose(.automatic)
            model.settings.write(with: "gemini")
            await shoot(sheet(.models, SoundCheck(), online: true), 600, 470, file("setup-2-online"))
            model.settings = fresh
            await shoot(sheet(.calls, SoundCheck()), 600, 470, file("setup-3"))
            model.settings.meetNames = true
            await shoot(sheet(.calls, SoundCheck()), 600, 470, file("setup-3-extension"))
            model.settings = fresh

            func page(_ page: SettingsView.Page, _ name: String) async {
                model.settingsPage = page
                await shoot(SettingsView(model: model), 660, 680, file(name))
            }
            await page(.general, "settings-general")
            // The pages scroll; these show what is below the fold.
            await shoot(GeneralSettings(model: model), 660, 1000, file("settings-general-full"))
            model.settings.setRule(.always, for: MeetingTab.googleMeet)
            model.settings.setRule(.never, for: "Zoom")
            await shoot(Form { Section { CallRows(model: model, isOpen: true) } }.formStyle(.grouped), 660, 760, file("settings-calls"))
            model.settings = fresh
            await page(.minutes, "settings-minutes")
            model.settings.write(with: "gemini")
            let prompts = [PromptStarter.standard, .customer].map { MinutesPrompt(name: $0.name, text: $0.text) }
            model.settings.prompts = prompts
            model.settings.defaultChoice = .prompt(prompts[0])
            await page(.minutes, "settings-minutes-online")
            await shoot(PromptEditor(prompt: prompts[0]) { _ in }, 520, 420, file("prompt-editor"))
            if let meeting = model.meetings.first {
                await shoot(MeetingPromptForm(model: model, meeting: meeting, writer: "gemini") {}, 420, 320, file("meeting-prompt-empty"))
                var asked = meeting
                asked.request = L10n.language == "vi" ? "Đưa ngân sách lên đầu, ghi rõ ai duyệt." : "Put the budget first, and say who approves it."
                await shoot(MeetingPromptForm(model: model, meeting: asked, writer: "gemini") {}, 420, 320, file("meeting-prompt"))
            }
            await shoot(MinutesSettings(model: model), 660, 1100, file("settings-minutes-full"))
            model.settings.providers.append(.init(id: "own", name: "vLLM", kind: .anthropic, baseURL: "http://192.168.1.10:8000/v1", model: "qwen3.8-27b"))
            model.settings.write(with: "own")
            await page(.minutes, "settings-minutes-own")
            await shoot(sheet(.models, SoundCheck(), online: true), 600, 470, file("setup-2-own"))
            model.settings = fresh
            model.settings.keywords = [Keyword("go-live", heard: ["gâu lai", "go lai"]), Keyword("rollback"), Keyword("Culex", heard: ["kêu lex"])]
            await suggesting(model) {
                for meeting in ["a", "b", "c"] { model.suggestions.said(["go-live", "Culex"], in: meeting) }
                await page(.keywords, "settings-keywords")
            }
            let people = model.people
            model.pretend(people: [])
            await page(.people, "settings-people-empty")
            func voice(_ meeting: String, _ seconds: Double) -> VoiceSample { VoiceSample(meeting: meeting, speaker: "s1", seconds: seconds, vector: [1]) }
            model.pretend(people: [Person(name: "Kỳ Nguyễn", samples: [voice("a", 95), voice("b", 40)], isMe: true),
                                   Person(name: "Lan Trần", samples: [voice("a", 63)]), Person(name: "Nguyễn Tuấn", samples: [voice("b", 212), voice("c", 30)])])
            if let meeting = model.meetings.first {
                model.update(meeting.id) { $0.suggested["s2"] = Person(name: "Lan Trần") }
                await page(.people, "settings-people")
                model.update(meeting.id) { $0.suggested = meeting.suggested }
            }
            model.pretend(people: (1...12).map { Person(name: "Người \($0)", samples: [voice("a", Double($0) * 10)]) })
            await page(.people, "settings-people-many")
            model.pretend(people: people)
            await shoot(Form { AdvancedModels(model: model) }.formStyle(.grouped), 660, 1000, file("settings-advanced"))
        }

        /// Draws with made-up suggestions, of which nothing is saved.
        static func suggesting(_ model: AppModel, in meeting: String = "a", _ draw: () async -> Void) async {
            let kept = model.suggestions
            model.suggestions = Suggestions()
            model.suggestions.meet(["Hoa Lê", "Nguyễn Tuấn"], in: meeting)
            model.suggestions.correct([Keyword("staging", heard: ["sờ tây ging"])], in: meeting, languages: ["vi", "en"])
            for id in [meeting, "other"] { model.suggestions.read([Keyword("Metabase"), Keyword("VNPay")], in: Transcript(engineID: "", engineName: "", seconds: 0, turns: []), of: id, languages: ["vi", "en"]) }
            await draw()
            model.suggestions = kept
        }
    }
#endif
