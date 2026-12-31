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
            await shoot(sheet(.sound, SoundCheck()), 600, 560, file("setup-1-start"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, mine: true)), 600, 560, file("setup-1-half"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, mine: true, others: true)), 600, 560, file("setup-1-heard"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, mine: true, isDeaf: true)), 600, 560, file("setup-1-deaf"))
            await shoot(sheet(.sound, SoundCheck(showing: .running, others: true)), 600, 560, file("setup-1-mute"))
            await shoot(sheet(.sound, SoundCheck(showing: .refused)), 600, 560, file("setup-1-refused"))
            model.setup.choose(.best)
            await shoot(sheet(.models, SoundCheck()), 600, 560, file("setup-2-start"))
            model.setup.pretend(0.43, secondsLeft: 760)
            await shoot(sheet(.models, SoundCheck()), 600, 560, file("setup-2-loading"))
            model.setup.pretend(nil)
            model.setup.choose(.automatic)
            model.settings.write(with: "gemini")
            await shoot(sheet(.models, SoundCheck(), online: true), 600, 560, file("setup-2-online"))
            model.settings = fresh
            await shoot(sheet(.calls, SoundCheck()), 600, 560, file("setup-3"))

            func page(_ page: SettingsView.Page, _ name: String) async {
                model.settingsPage = page
                await shoot(SettingsView(model: model), 660, 680, file(name))
            }
            await page(.general, "settings-general")
            await page(.minutes, "settings-minutes")
            model.settings.write(with: "gemini")
            model.settings.minutesKind = .own
            await page(.minutes, "settings-minutes-online")
            model.settings.providers.append(.init(id: "own", name: "vLLM", kind: .anthropic, baseURL: "http://192.168.1.10:8000/v1", model: "qwen3.8-27b"))
            model.settings.write(with: "own")
            await page(.minutes, "settings-minutes-own")
            await shoot(sheet(.models, SoundCheck(), online: true), 600, 640, file("setup-2-own"))
            model.settings = fresh
            model.settings.keywords = [Keyword("dbt"), Keyword("BigQuery")]
            await suggesting(model) { await page(.people, "settings-people") }
            await shoot(Form { AdvancedModels(model: model) }.formStyle(.grouped), 660, 1000, file("settings-advanced"))
        }

        /// Draws with made-up suggestions, of which nothing is saved.
        static func suggesting(_ model: AppModel, in meeting: String = "a", _ draw: () async -> Void) async {
            let kept = model.suggestions
            model.suggestions = Suggestions()
            model.suggestions.meet(["Hoa Lê", "Nguyễn Tuấn"], in: meeting)
            model.suggestions.correct([Keyword("Snowflake", heard: ["sờ nâu phờ lếch"])], in: meeting, languages: ["vi", "en"])
            for id in [meeting, "other"] { model.suggestions.read([Keyword("Metabase"), Keyword("VNPay")], in: Transcript(engineID: "", engineName: "", seconds: 0, turns: []), of: id, languages: ["vi", "en"]) }
            await draw()
            model.suggestions = kept
        }
    }
#endif
