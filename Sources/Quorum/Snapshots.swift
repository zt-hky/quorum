#if DEBUG
    import AppKit
    import QuorumCore
    import SwiftUI

    /// Debug builds only. With `QUORUM_SNAPSHOT=<folder>` the app draws its main screens to PNG files and quits (`QUORUM_ONLY=minutes,find`
    /// draws only those of the main window, `QUORUM_LOOK=light` or `dark` only that appearance, `QUORUM_SIZE=820x520` all of them in a window of that size, `QUORUM_INSPECTOR=1` all with
    /// the inspector open), and with
    /// `QUORUM_DOWNLOAD=<model id>` it starts that download as if the button was clicked. `QUORUM_PROCESS=<meeting id>` processes that
    /// meeting with the engines and writers of the settings and quits; `QUORUM_JOIN=<id>,<id>` merges those meetings and quits;
    /// `QUORUM_SNAPSHOT_ONLY=panel` draws the floating panel alone and
    /// `QUORUM_SNAPSHOT_ONLY=setup` the set-up and the settings, and `QUORUM_PANEL=<file>` walks the real panel through its states (see
    /// `PanelTour`); `QUORUM_VOICES=<folder>` writes the voiceprint of every WAV there. `QUORUM_LYRICS=<file>` times and checks the transcript page
    /// (see `LyricsTour`), `QUORUM_PAGES=<file>` goes through the pages of a meeting and `QUORUM_COST=<file>` measures what showing a recording costs (see `PagesTour`), `QUORUM_EDITOR=<file>` types into the real editor of the minutes and checks what it made (see `EditorTour`).
    @MainActor
    enum Snapshots {
        static func runIfAsked(_ model: AppModel) -> Bool {
            if let id = ProcessInfo.processInfo.environment["QUORUM_DOWNLOAD"], let wanted = LocalModel.all.first(where: { $0.id == id }) {
                model.models.download(wanted)
            }
            if let folder = ProcessInfo.processInfo.environment["QUORUM_VOICES"] {
                do {
                    var out: [String: [Float]] = [:]
                    for file in try FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: nil) where file.pathExtension == "wav" {
                        let audio = try Wav.read(file), whole = SpeakerSpan(speaker: 1, t0: 0, t1: Double(audio.count) / Double(sampleRate))
                        out[file.lastPathComponent] = try VoiceprintModel().samples(of: ["s1": [whole]], in: audio, meeting: "").first?.vector
                    }
                    try JSONEncoder().encode(out).write(to: URL(filePath: folder).appending(path: "voices.json"))
                } catch { print(error) }
                exit(0)
            }
            if let id = ProcessInfo.processInfo.environment["QUORUM_PROCESS"] {
                Task {
                    model.process(id, engines: model.settings.engines, writers: model.settings.writers)
                    while model.jobs[id] != nil { try? await Task.sleep(for: .milliseconds(300)) }
                    NSApp.terminate(nil)
                }
                return true
            }
            if let ids = ProcessInfo.processInfo.environment["QUORUM_JOIN"] {
                Task {
                    let joined = await model.join(ids.split(separator: ",").map(String.init)).value
                    print(joined ? "joined: \(model.meetings.map(\.id))" : "not joined: \(model.alert ?? "")")
                    exit(joined ? 0 : 1)
                }
                return true
            }
            if let path = ProcessInfo.processInfo.environment["QUORUM_EDITOR"] {
                EditorTour.run(report: URL(filePath: path))
                return true
            }
            if let path = ProcessInfo.processInfo.environment["QUORUM_PANEL"] {
                PanelTour.run(model, report: URL(filePath: path))
                return true
            }
            if let path = ProcessInfo.processInfo.environment["QUORUM_LYRICS"], ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil {
                LyricsTour.run(model, report: URL(filePath: path))
                return true
            }
            if let path = ProcessInfo.processInfo.environment["QUORUM_COST"], ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil {
                PagesTour.recordingCost(model, report: URL(filePath: path))
                return true
            }
            if let path = ProcessInfo.processInfo.environment["QUORUM_PAGES"], ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil {
                PagesTour.run(model, report: URL(filePath: path))
                return true
            }
            guard let path = ProcessInfo.processInfo.environment["QUORUM_SNAPSHOT"] else { return false }
            Task {
                let folder = URL(filePath: path)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // The language asked for on the command line, whatever an earlier debug run left in its settings.
                L10n.use(Bundle.main.preferredLocalizations.first ?? "en")
                NSApp.windows.forEach { $0.orderOut(nil) }
                if ProcessInfo.processInfo.environment["QUORUM_BEHIND"] == nil { NSApp.activate() }
                try? await Task.sleep(for: .seconds(1))
                let only = ProcessInfo.processInfo.environment["QUORUM_ONLY"]?.split(separator: ",").map(String.init)
                let look = ProcessInfo.processInfo.environment["QUORUM_LOOK"]
                for dark in [false, true] where look == nil || (look == "dark") == dark {
                    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    let suffix = dark ? "-dark" : ""
                    func file(_ name: String) -> URL { folder.appending(path: "\(name)\(suffix).png") }
                    let part = ProcessInfo.processInfo.environment["QUORUM_SNAPSHOT_ONLY"]
                    if only == nil, part != "setup" { for (name, view, size) in PanelSheet.all(model) { await shoot(view, size.width, size.height, file(name)) } }
                    if part == "panel" { continue }
                    if part != "setup" { await shootMain(model, file, only) }
                    guard only == nil else { continue }
                    await shootSetup(model, file)
                    await shoot(ExportOptions(choice: ExportChoice(), hasTranscript: true) { _ in }, 340, 90, file("export"))
                    await shootOutputs(model, file)
                }
                // Not `terminate`: with a locked screen AppKit can wait for ever to save the state of windows that are gone.
                exit(0)
            }
            return true
        }

        /// The main window in every state a meeting can be in. `QUORUM_ONLY=name,name` draws just those.
        private static func shootMain(_ model: AppModel, _ file: (String) -> URL, _ only: [String]?) async {
            let environment = ProcessInfo.processInfo.environment
            let fixed = environment["QUORUM_SIZE"]?.split(separator: "x").compactMap { Double($0) }
            let main = fixed.map { CGSize(width: $0[0], height: $0[1]) } ?? CGSize(width: 1180, height: 780)
            func page(_ name: String, _ meeting: Meeting, _ preview: MeetingView.Preview = .init(), search: String = "", width: CGFloat = 1180,
                  height: CGFloat = 780) async {
                guard only?.contains(name) ?? true else { return }
                var preview = preview
                if environment["QUORUM_INSPECTOR"] != nil { preview.inspector = true }
                let detail = MeetingView(model: model, meeting: meeting, preview: preview).id(name)
                let kept = model.selection
                model.selection = meeting.id
                await shoot(MainView(model: model, preview: AnyView(detail), search: search), fixed == nil ? width : main.width, fixed == nil ? height : main.height, file(name))
                model.selection = kept
            }
            func wants(_ name: String) -> Bool { only?.contains(name) ?? true }

            if wants("library-empty"), let empty = try? AppModel(library: Library(root: FileManager.default.temporaryDirectory.appending(path: "quorum-empty-\(UUID().uuidString)"))) {
                await shoot(MainView(model: empty, preview: AnyView(EmptyLibrary(model: empty))), main.width, main.height, file("library-empty"))
                model.keepLedger()
            }
            model.selection = nil
            if wants("home") { await shoot(MainView(model: model, preview: AnyView(Home(model: model))), main.width, main.height, file("home")) }
            await shootHomeStates(model, file, wants, main)
            // Not one of the meetings an earlier run of this left in the library for its pictures.
            guard let m = model.meetings.first(where: { !$0.id.hasPrefix("snap-") }) else { return }
            model.selection = m.id
            let transcripts = model.library.transcripts(m.id)
            // A debug run with settings of its own may change them for the pictures.
            let ownSettings = ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil, saved = model.settings
            if ownSettings, var run = model.library.minutes(m.id).first(where: { $0.id == m.minutesID }) {
                model.settings.localWriter = "qwen3.5:9b"
                run.minutes.kind = .general
                try? model.library.save(run, in: m.id)
            }

            // Ready: the minutes, the transcript, and what is behind them.
            await page("minutes", m)
            await page("transcript", m, .init(page: .transcript))
            await page("notes", m, .init(page: .notes))
            await page("inspector", m, .init(inspector: true), width: 1320)
            await page("find", m, .init(page: .transcript, find: L10n.language == "vi" ? "sân khấu" : "remote"))
            await page("search", m, search: L10n.language == "vi" ? "cua hang" : "stores")
            await page("compare", m, .init(page: .transcript, comparing: true))
            await LyricsTour.pictures(model, file, only)
            if wants("sidebar") { await shootSidebar(model, file("sidebar")) }
            if let transcript = transcripts.first, wants("parts") {
                let cast = Cast(model: model, meeting: m, transcript: transcript, sampler: VoiceSampler(), seen: ["Hoa", "Nguyễn Tuấn"], merge: { _, _ in })
                let lesson = (turn: transcript.turns[0].id, words: [Keyword("go-live", heard: ["gâu lai"])])
                await shoot(TranscriptView(cast: cast, transcript: transcript, save: { _ in }, lesson: lesson), 800, 420, file("lesson"))
                await shoot(SpeakerCard(cast: cast, speaker: "s2") {}, 300, 300, file("speaker"))
                // Drawn alone as well: on a locked screen the column beside the page comes out empty.
                var open = m
                (open.speakerNames["s1"], open.speakerNames["s2"]) = (nil, nil)
                (open.recognised, open.suggested) = ([], ["s2": Person(name: "Minh")])
                let asked = Cast(model: model, meeting: open, transcript: transcript, sampler: VoiceSampler(), seen: ["Hoa", "Nguyễn Tuấn"], merge: { _, _ in })
                await shoot(SpeakerCard(cast: asked, speaker: "s2") {}, 300, 360, file("speaker-asked"))
                let docs = MeetingDocs()
                await docs.load(m.id, from: model.library)
                let kept = model.settings.keywords
                model.settings.keywords = [Keyword("go-live"), Keyword("rollback"), Keyword("staging"), Keyword("load test")]
                await suggesting(model, in: open.id) {
                    await shoot(MeetingInspector(model: model, meeting: open, docs: docs, cast: asked, runAgain: {}, compare: {}).background(Color(nsColor: .windowBackgroundColor)),
                                280, 860, file("inspector-alone"))
                }
                model.settings.keywords = kept
                await shoot(ChooserSheet(model: model, meeting: m, transcripts: transcripts, runs: model.library.minutes(m.id)), 480, 460, file("chooser"))
            }

            // Minutes with every kind of block, and the editor's menus over them.
            if ownSettings, ["blocks", "blocks-slash", "blocks-selection", "blocks-table"].contains(where: wants) {
                let kept = model.selection
                let blocks = EditorSamples.add(to: model)
                model.selection = blocks.id
                await page("blocks", blocks, height: 1650)
                for (name, act) in [("blocks-slash", DocumentController.openSlash), ("blocks-selection", DocumentController.selectSample), ("blocks-table", DocumentController.hoverSample)] {
                    let editor = DocumentController()
                    let acting = Task {
                        try? await Task.sleep(for: .seconds(0.9))
                        if !Task.isCancelled { act(editor)() }
                    }
                    await page(name, blocks, .init(editor: editor))
                    acting.cancel()
                }
                // It opens in a window of its own, so it is drawn alone.
                if wants("blocks-selection") { await shoot(TurnIntoMenu(kind: .heading) { _ in }, 260, 320, file("blocks-turn")) }
                model.selection = kept
            }

            // New, with nothing set up and with everything ready.
            var blank = Meeting(id: "snap-new", title: tr("\("Google Meet") call"), startedAt: .now.addingTimeInterval(-3000), app: "Google Meet")
            blank.state = .recorded
            blank.duration = 2520
            let vi = L10n.language == "vi"
            blank.notes = "[12:11] \(vi ? "hỏi lại giá bán" : "ask about the price again")\n" + Moments.line(at: 1290, vi ? "chốt ngày go-live" : "the go-live day is set")
            model.settings = saved
            await page("new-setup", blank)
            if ownSettings {
                model.settings.localWriter = "qwen3.5:9b"
                model.settings.writers = [LLMProvider.local.id]
            }
            await page("new", blank)
            await page("new-transcript", blank, .init(page: .transcript))
            await page("new-notes", blank, .init(page: .notes))
            await page("new-inspector", blank, .init(inspector: true))
            // Drawn alone as well, like the inspector of a meeting with documents.
            if wants("new-inspector") {
                let docs = MeetingDocs()
                await docs.load(blank.id, from: model.library)
                await shoot(MeetingInspector(model: model, meeting: blank, docs: docs, cast: nil, runAgain: {}, compare: {}).background(Color(nsColor: .windowBackgroundColor)),
                            250, 300, file("new-inspector-alone"))
            }
            if ownSettings {
                // Recorded beside a download that is not done, which is the one kind of waiting a Mac can be put in for a picture.
                model.settings.autoProcess = .afterStop
                model.setup.pretend(0.43, secondsLeft: 760)
                model.waiting.insert(blank.id)
                await page("waiting", blank)
                model.waiting.remove(blank.id)
                model.setup.pretend(nil)
            }

            // Problems, said in the status line with the button that fixes each.
            var failed = blank
            failed.id = "snap-failed"
            failed.problems = [tr("No speech was found in this recording.")]
            failed.gaps = [Gap(.microphone, at: 754, seconds: 32)]
            await page("failed", failed)

            if ownSettings, let transcript = transcripts.first {
                // Recording, with words as they are said.
                var live = Meeting(id: "snap-live", title: vi ? "Chốt kế hoạch go-live" : "Go-live plan", startedAt: .now, app: "Google Meet")
                live.notes = blank.notes
                live.speakerNames = ["s2": "Lan", "s3": "Minh"]
                if model.meeting(live.id) == nil { model.add(live) }
                model.pretend(recording: live.id)
                for i in 0..<LiveLevels.length {
                    let mine = i / 11 % 3 == 1, level = 0.05 + 0.45 * abs(sin(Float(i) * 1.7))
                    model.live.push(.init(mic: mine ? level : 0.0004, system: mine ? 0.0004 : level), elapsed: 754)
                }
                let said = transcript.turns.prefix(5)
                model.liveTranscript.lines = said.enumerated().map { n, turn in
                    .init(id: n, speaker: turn.speaker == Speaker.me ? Speaker.me : n % 2 == 0 ? "s2" : "s3", t0: 700 + turn.t0, text: turn.text,
                          settled: n == said.count - 1 ? turn.text.prefix(turn.text.count / 2).lastIndex(of: " ").map { turn.text.distance(from: turn.text.startIndex, to: $0) } ?? 0 : turn.text.count,
                          fresh: n == said.count - 1 ? turn.text.count / 4 : .max)
                }
                model.liveTranscript.state = .on
                model.settings.liveTranscript = true
                await page("recording", live)
                await page("recording-narrow", live, width: 900)
                // Before anybody spoke, while the engine loads, held back, and without the live transcript.
                model.liveTranscript.lines = []
                await page("recording-no-words", live)
                var unnoted = live
                unnoted.notes = ""
                await page("recording-empty", unnoted)
                model.panel.recorderWarning = .init(place: .theirs, text: tr("Nothing heard from the others yet"))
                await page("recording-warning", live)
                model.panel.recorderWarning = nil
                model.liveTranscript.state = .loading
                await page("recording-loading", live)
                model.liveTranscript.state = .paused(tr("Paused until this device has cooled down"))
                await page("recording-paused", live)
                model.liveTranscript.state = .off
                model.settings.liveTranscript = false
                await page("recording-no-live", live)
                model.settings.liveTranscript = true
                model.pretend(recording: nil)

                // Working: the transcript is there to read while the minutes are written; and the very start.
                var half = m
                half.id = "snap-half"
                half.title = "Rà soát kế hoạch chuyển đổi hệ thống thanh toán và đối soát công nợ quý một năm 2027 với nhóm tài chính"
                half.minutesID = nil
                half.startedAt = m.startedAt.addingTimeInterval(-86400 * 3)
                half.state = .recorded
                try? model.library.save(half)
                try? model.library.save(transcript, in: half.id)
                if model.meeting(half.id) == nil { model.add(half) }
                model.selection = half.id
                model.pretend(recording: nil, job: .init(stage: tr("\("Qwen3.5 9B") is writing the minutes"), fraction: nil, isThinking: true))
                await page("working", half)
                await page("working-transcript", half, .init(page: .transcript))
                await page("working-notes", half, .init(page: .notes))
                await page("working-minutes", half, .init(page: .minutes))
                model.pretend(recording: nil, job: nil)
                // The same meeting after the writer failed: long Vietnamese name, a failure and its button.
                half.problems = ["Ollama: " + tr("No connection to \("127.0.0.1"): \("Could not connect to the server.")")]
                await page("failed-minutes", half)
                var unwritten = half
                unwritten.problems = []
                await page("no-minutes", unwritten)
                await page("no-minutes-notes", unwritten, .init(page: .notes))
                await page("no-minutes-inspector", unwritten, .init(inspector: true))
                await page("long-title", half, .init(page: .transcript, inspector: true), width: 1000)
                model.selection = blank.id
                if model.meeting(blank.id) == nil { model.add(blank) }
                model.pretend(recording: nil, job: .init(stage: tr("\("Cohere Transcribe 2") is transcribing"), fraction: 0.63, isThinking: true))
                await page("working-start", blank)
                await page("working-start-transcript", blank, .init(page: .transcript))
                await page("working-start-notes", blank, .init(page: .notes))
                model.pretend(recording: nil, job: nil)

                // Two sets of minutes to compare, and a meeting that went somewhere.
                if var second = model.library.minutes(m.id).first, wants("compare-minutes") {
                    second.providerID = "gemini"
                    second.name = "Gemini"
                    second.minutes.summary = String(second.minutes.summary.split(separator: ".").first ?? "") + "."
                    second.minutes.decisions = Array(second.minutes.decisions.prefix(1))
                    try? model.library.save(second, in: m.id)
                    await page("compare-minutes", m, .init(comparing: true))
                    try? FileManager.default.removeItem(at: model.library.folder(m.id).appending(path: "minutes/gemini.json"))
                }
                model.selection = m.id
            }
            model.settings = saved
        }

        /// The first page in its other states, from a copy of the library that may be changed.
        private static func shootHomeStates(_ model: AppModel, _ file: (String) -> URL, _ wants: (String) -> Bool, _ size: CGSize) async {
            let names = ["home-new", "home-set-up", "home-quiet", "home-call", "home-recording", "sidebar-recording"]
            guard ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil, names.contains(where: wants) else { return }
            let root = FileManager.default.temporaryDirectory.appending(path: "quorum-home-\(UUID().uuidString)")
            let fresh = FileManager.default.temporaryDirectory.appending(path: "quorum-new-\(UUID().uuidString)")
            try? FileManager.default.copyItem(at: model.library.root, to: root)
            guard let other = try? AppModel(library: Library(root: root)), let new = try? AppModel(library: Library(root: fresh)) else { return }
            let saved = model.settings
            func shot(_ name: String, _ model: AppModel) async {
                if wants(name) { await shoot(MainView(model: model, preview: AnyView(Home(model: model))), size.width, size.height, file(name)) }
            }
            var first = Meeting(id: "snap-first", title: "Stand-up", startedAt: .now.addingTimeInterval(-3600), app: "Google Meet")
            first.state = .recorded
            first.duration = 540
            new.add(first)
            await shot("home-new", new)
            // A set-up with nothing to fetch is a finished one.
            other.settings.quality = .own
            other.settings.engines = []
            other.settings.localWriter = ""
            await shot("home-set-up", other)
            for meeting in other.meetings {
                guard var run = other.library.chosenMinutes(meeting) else { continue }
                for i in run.minutes.actions.indices { run.minutes.finish(i) }
                try? other.library.save(run, in: meeting.id)
            }
            await shot("home-quiet", other)
            other.panel.send(.call(Call(bundleID: "us.zoom.xos", service: "Zoom", title: L10n.language == "vi" ? "Họp kế hoạch tuần" : "Weekly planning"), nil))
            await shot("home-call", other)
            other.panel.send(.call(nil, nil))
            let live = Meeting(id: "snap-live-home", title: L10n.language == "vi" ? "Chốt kế hoạch go-live" : "Go-live plan", startedAt: .now, app: "Google Meet")
            other.add(live)
            other.pretend(recording: live.id)
            other.live.push(.init(mic: 0.2, system: 0.1), elapsed: 754)
            await shot("home-recording", other)
            if wants("sidebar-recording") { await shootSidebar(other, file("sidebar-recording")) }
            other.pretend(recording: nil)
            model.settings = saved
            model.keepLedger()
        }

        /// The rows of the list drawn plainly, over the button below them: on a locked screen the real list comes out empty.
        private static func shootSidebar(_ model: AppModel, _ file: URL) async {
            var failed = Meeting(id: "snap-row-failed", title: "Phỏng vấn ứng viên trưởng nhóm bán hàng khu vực miền Nam, vòng hai", startedAt: .now.addingTimeInterval(-7200), app: nil)
            failed.state = .recorded
            failed.duration = 3960
            failed.problems = ["x"]
            var fresh = failed
            fresh.id = "snap-row-new"
            fresh.title = "Stand-up"
            fresh.problems = []
            fresh.duration = 540
            let word = L10n.language == "vi" ? "cua hang" : "stores"
            let found = await model.spoken.search(word, in: model.meetings, of: model.library)
            let meetings = (model.meetings + [failed, fresh]).sorted { $0.startedAt > $1.startedAt }
            let chosen = model.meetings.first?.id
            let rows = VStack(alignment: .leading, spacing: 0) {
                ForEach(Sidebar.groups(meetings)) { group in
                    DayHeading(title: group.title).padding(.horizontal, Space.l).padding(.top, Space.m).padding(.bottom, Space.xs)
                    ForEach(group.meetings) { meeting in
                        MeetingRow(model: model, meeting: meeting, isChosen: meeting.id == chosen).padding(.horizontal, Space.l).padding(.vertical, Space.xs)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(meeting.id == chosen ? Ink.fill : .clear, in: .rect(cornerRadius: Radius.chip))
                    }
                }
                Text(verbatim: "“\(word)”").font(.small).foregroundStyle(.secondary).padding(Space.l)
                ForEach(model.meetings.filter { found.meetings.contains($0.id) }) { meeting in
                    MeetingRow(model: model, meeting: meeting, hit: found.lines[meeting.id]).padding(.horizontal, Space.l).padding(.vertical, Space.xs)
                }
                Spacer(minLength: 0)
                RecordButton(model: model).padding(Space.m)
            }
            await shoot(rows.background(Color(nsColor: .windowBackgroundColor)), 250, 900, file)
        }

        /// Outputs made up for the pictures; only a debug run with settings of its own may take them.
        private static func shootOutputs(_ model: AppModel, _ file: (String) -> URL) async {
            guard ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil else { return }
            let saved = (model.settings.outputs, model.deliveries)
            // None of them sends by itself: all debug runs share these settings, and another one that processes a meeting would send it.
            model.settings.outputs = [
                Output(id: "s-notes", kind: "notes", name: tr("Apple Notes"), config: ["folder": "Quorum"]),
                Output(id: "s-notion", kind: "notion", name: "Notion", config: ["auth": "oauth", "workspace": "Acme", "place": "p", "placeName": tr("Sample meeting")]),
                Output(id: "s-zalo", kind: "http", name: "Zalo Bot", leftOut: Preset.zalo.leftOut, request: Preset.zalo.request),
                Output(id: "s-hook", kind: "http", name: "Webhook", isOn: false, events: [.recorded, .transcribed, .written],
                       request: RequestTemplate(url: "https://example.com/hook", sign: true, attachesAudio: true)),
                Output(id: "s-folder", kind: "folder", name: tr("Markdown folder"), isOn: false),
            ]
            model.settingsPage = .share
            model.settingsOutput = nil
            await shoot(SettingsView(model: model), 660, 680, file("settings-share"))
            for (content, place, meeting) in [(Ledger.Content.lookup, "api.openai.com", nil), (.transcript, "api.openai.com", nil), (.meeting, "mcp.notion.com", model.selection)] {
                _ = try? Gate.shared.leave(for: place, content, bytes: 48_213, meeting: meeting)
            }
            try? await Task.sleep(for: .milliseconds(200))
            await shoot(Form { PrivacySection(model: model, showsLedger: true) }.formStyle(.grouped), 660, 760, file("settings-privacy"))
            Gate.shared.clearLedger()
            for i in [1, 2, 3] {
                let editor = Form { Section { OutputEditor(model: model, output: .constant(model.settings.outputs[i])) } }.formStyle(.grouped)
                await shoot(editor, 680, i == 3 ? 900 : 640, file("output-\(model.settings.outputs[i].id.dropFirst(2))"))
            }
            if let m = model.meeting(model.selection) {
                var sent = m
                sent.sent = [.init(destination: "s-notion", link: "https://www.notion.so/p")]
                model.record { $0.record(.init(output: "s-zalo", meeting: m.id, error: "bot-api.zaloplatforms.com returned error 401.")) }
                await shoot(Framed(model: model, detail: MeetingView(model: model, meeting: sent)), 1180, 780, file("sent"))
            }
            model.settings.outputs = saved.0
            model.record { $0 = saved.1 }
            model.settingsOutput = nil
        }

        private struct Framed<Detail: View>: View {
            let model: AppModel
            let detail: Detail
            var body: some View { MainView(model: model, preview: AnyView(detail)) }
        }

        /// On a Mac somebody works on (`QUORUM_BEHIND=1`), the windows stay behind everything else.
        static func show(_ window: NSWindow) {
            if ProcessInfo.processInfo.environment["QUORUM_BEHIND"] != nil { window.orderBack(nil) } else { window.makeKeyAndOrderFront(nil) }
        }

        static func shoot(_ view: some View, _ width: CGFloat, _ height: CGFloat, _ file: URL) async {
            let window = NSWindow(contentRect: .init(x: 80, y: 80, width: width, height: height),
                                  styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.toolbarStyle = .unified
            let host = NSHostingController(rootView: view.frame(width: width, height: height))
            host.sceneBridgingOptions = [.toolbars, .title]
            window.contentViewController = host
            window.setContentSize(.init(width: width, height: height))
            show(window)
            try? await Task.sleep(for: .seconds(1.4))
            picture(of: window, file)
            // Taken apart, so that a page that was drawn does not go on animating and loading behind the next ones.
            window.contentViewController = nil
            window.close()
        }

        /// An app may read its own windows without the screen recording permission. Behind the lock screen macOS gives blank pictures;
        /// there the window draws itself, which shows everything but the glass.
        static func picture(of window: NSWindow, _ file: URL) {
            let (image, hasGlass) = image(of: window)
            let file = hasGlass ? file : file.deletingPathExtension().appendingPathExtension("noglass.png")
            guard let png = image?.representation(using: .png, properties: [:]) else { return print("no image for", file.lastPathComponent) }
            try? png.write(to: file)
        }

        static func image(of window: NSWindow) -> (image: NSBitmapImageRep?, hasGlass: Bool) {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let session = CGSessionCopyCurrentDictionary() as? [String: Any]
            if session?["CGSSessionScreenIsLocked"] == nil, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
                return (unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3).map { NSBitmapImageRep(cgImage: $0.takeRetainedValue()) }, true)
            } else if let view = window.contentView?.superview ?? window.contentView, let own = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: own)
                return (own, false)
            }
            return (nil, false)
        }
    }
#endif
