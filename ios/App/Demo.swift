#if DEBUG
    import QuorumCore
    import SwiftUI

    /// Debug builds only. `QUORUM_SCREEN=` with a name of `view` below opens that page of a made-up library, and
    /// `QUORUM_SCREEN=try` fetches the real models, writes down the bundled clip of two voices and prints what came of it.
    /// `QUORUM_SCREEN=speech` measures the stronger speech model against the small one.
    @MainActor
    enum Demo {
        private static let screen = ProcessInfo.processInfo.environment["QUORUM_SCREEN"]

        /// The pages are only looked at: their models are empty files, which the app would find broken and replace by others from the internet.
        static var isPicture: Bool { screen != nil && screen != "try" && screen != "speech" }

        static var asked: PhoneModel? {
            guard let screen else { return nil }
            if screen == "speech" {
                // The real models stay on the phone.
                let model = PhoneModel()
                SpeechTrial.run(model)
                return model
            }
            let root = URL.temporaryDirectory.appending(path: "demo-\(UUID().uuidString)")
            do {
                let library = try Library(root: root)
                if screen == "try" { try clip(library) } else if screen != "empty" {
                    try fill(library)
                    // As large as the real ones, and empty.
                    for model in LocalModel.all where ModelJob.all.contains(where: { $0.neural == model.id }) {
                        for file in model.files.files {
                            let url = library.models.appending(path: model.folder ?? "").appending(path: file.path)
                            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                            FileManager.default.createFile(atPath: url.path, contents: nil)
                            let handle = try FileHandle(forWritingTo: url)
                            try handle.truncate(atOffset: UInt64(file.bytes))
                            try handle.close()
                        }
                    }
                }
            } catch { fatalError("\(error)") }
            let model = PhoneModel(root: root)
            model.settings = AppSettings()
            model.settings.providers = screen == "empty" ? [] : [.init(id: "gemini", name: "Gemini", kind: .openAI, baseURL: "http://192.168.1.20:8000/v1", model: "gemini-3.5-flash-lite")]
            model.settings.writers = model.settings.providers.map(\.id)
            model.settings.languages = ["vi", "en"]
            model.settings.keywords = [Keyword("go-live"), Keyword("poly")]
            model.settings.liveTranscript = true
            model.settings.outputs = screen == "empty" ? [] : [
                Output(id: "notion", kind: "notion", name: "Notion", events: [.written], config: ["auth": "oauth", "workspace": "Kyng", "place": "x", "placeName": "Biên bản"]),
                Output(id: "reminders", kind: "reminders", name: tr("Apple Reminders"), config: ["list": "Quorum"]),
            ]
            if screen == "recording" { model.pretend("m3") }
            if screen == "island" { model.pretendIsland() }
            if screen == "working" { model.pretend("m2", at: tr("\("Gemini") is writing the minutes"), 0.6) }
            if screen == "try" { attempt(model) }
            return model
        }

        /// The page asked for; nil is the app as it is. Made once, so that it stays where it is when another language draws it anew.
        static let view: AnyView? = screen.map { AnyView(page($0)) }

        @ViewBuilder private static func page(_ screen: String) -> some View {
            switch screen {
            case "minutes", "transcript", "notes": meeting(MeetingView.Page(rawValue: screen)!)
            case "settings": root(.settings)
            case "ai": editor
            case "outputs": SettingsSheet(page: .outputs)
            case "sync": SettingsSheet(page: .sync)
            case "send": Color.clear.sheet(isPresented: .constant(true)) { Sending() }
            case "prompts": SettingsSheet(page: .minutes)
            case "models": SettingsSheet(page: .models)
            case "write": Color.clear.sheet(isPresented: .constant(true)) { Writing() }
            case "tour": Tour { _ in }
            case "tour2", "tour3", "tour4", "tour5", "tour6": tour(Int(screen.suffix(1))! - 1)
            case "notion": OutputDemo()
            case "sample": root(open: Sample.id)
            case "tasks": root(.tasks)
            case "search": root(.search)
            case "working": root(open: "m2")
            case "problem": root(open: "m4")
            case "island": IslandPage()
            case "small": root(isOpen: false)
            default: root()
            }
        }

        private static func root(_ page: Place.Page = .meetings, open: String? = nil, isOpen: Bool = true) -> some View {
            let place = Place(page, open: open)
            place.isOpen = isOpen && page != .search
            return RootView(place: place)
        }

        static var recordingState: MeetingActivity.ContentState {
            .init(start: .now.addingTimeInterval(-754), levels: (0..<40).map { i in UInt8(22 + 70 * abs(sin(Double(i) * 0.7) * sin(Double(i) * 0.23))) },
                  words: "Sân khấu thì mình chỉ đóng bục, đồ trang trí dùng đồ rời, ví dụ như cái cây", stars: 2)
        }

        /// Every state of the Lock Screen, one under the other.
        private struct IslandPage: View {
            var body: some View {
                let recording = Demo.recordingState
                let states: [(MeetingActivity.ContentState, Bool)] = [
                    (recording, false), (with(recording) { $0.asks = true }, false), (with(recording) { $0.warning = tr("Another app has the microphone. Quorum goes on when it is free.") }, false),
                    (recording, true), (with(recording) { ($0.phase, $0.stage, $0.fraction) = (.working, tr("Writing down the words"), 0.42) }, false),
                    (with(recording) { ($0.phase, $0.fraction) = (.waiting, 0.42) }, false),
                ]
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(states.indices, id: \.self) { i in LockScreenMeeting(state: states[i].0, isStale: states[i].1).background(.background.secondary, in: .rect(cornerRadius: 24)) }
                    }
                    .padding(12)
                }
            }

            private func with(_ state: MeetingActivity.ContentState, _ change: (inout MeetingActivity.ContentState) -> Void) -> MeetingActivity.ContentState {
                var new = state
                change(&new)
                return new
            }
        }

        private static func meeting(_ page: MeetingView.Page) -> some View {
            MeetingView.first = page
            return root(open: "m1")
        }

        private static func tour(_ page: Int) -> some View {
            Tour.first = Tour.Page(rawValue: page)!
            return Tour { _ in }
        }

        private struct OutputDemo: View { var body: some View { NavigationStack { OutputPage(id: "notion") } } }

        private static var editor: some View {
            WritersPage.first = .init(name: "Hermes", kind: .openAI, baseURL: "http://192.168.1.20:8000/v1", model: "")
            return SettingsSheet(page: .writers)
        }

        private struct Sending: View {
            @Environment(PhoneModel.self) private var model
            var body: some View { if let meeting = model.meeting("m1") { SendSheet(meeting: meeting) } }
        }

        private struct Writing: View {
            @Environment(PhoneModel.self) private var model
            var body: some View { if let meeting = model.meeting("m1") { WriteSheet(meeting: meeting) } }
        }

        private static func fill(_ library: Library) throws {
            func add(_ id: String, _ title: String, _ hoursAgo: Double, _ minutes: Double, _ change: (inout Meeting) -> Void = { _ in }) throws {
                var m = Meeting(id: id, title: title, startedAt: .now.addingTimeInterval(-hoursAgo * 3600), app: nil)
                (m.duration, m.state) = (minutes * 60, .processed)
                change(&m)
                try library.save(m)
                let peaks = (0..<400).map { i -> UInt8 in
                    let fast = abs(sin((Double(i) + minutes) * 0.37)), slow = abs(sin(Double(i) * (0.013 + minutes * 0.0011)))
                    return UInt8(90 + 80 * fast * slow)
                }
                try Data(peaks).write(to: library.peaks(id, "mic"))
            }
            try add("m1", "Chốt phương án khu vui chơi mới", 3, 17) { m in
                (m.speakerNames, m.transcriptID, m.minutesID) = (["s1": "Tuấn", "s2": "Hùng", "s3": "Kỳ"], "e", "gemini")
                m.notes = "[02:10] hỏi lại giá tấm poly\n[14:45] ★ chốt sân khấu"
            }
            try add("m2", "Go-live app đặt hàng", 27, 42) { $0.speakerNames = ["s1": "Lan"] }
            if screen == "recording" || screen == "island" { try add("m3", "Họp", 0, 3) { $0.notes = "[12:20] ★ chốt dùng poly" } }
            if screen == "sample" { try Sample.make(in: library) }
            try add("m4", "Phỏng vấn trưởng nhóm bán hàng", 52, 25) { $0.problems = ["Gemini: HTTP 429"] }

            // Something to play; how long it is does not matter here.
            if let file = Bundle.main.url(forResource: "two-voices", withExtension: "wav", subdirectory: "SelfCheck") { try FileManager.default.copyItem(at: file, to: library.audio("m1", "mic")) }

            let said: [(String, Double, String)] = [
                ("s1", 12 * 60 + 21, "Đây là mình dựng tấm ốp, một là mica, hai là poly, cho nó trong suốt hết luôn, từ bên ngoài nhìn vào được."),
                ("s3", 12 * 60 + 44, "Công trình này chắc mình phải làm đại lý cho hãng mica nào quá."),
                ("s1", 12 * 60 + 50, "Không, đừng có xài mica. Em thấy hợp lý nhất là xài poly."),
                ("s2", 14 * 60 + 45, "Mình sẽ làm cái phông đằng sau, có logo và thương hiệu của mình. Khách chụp ảnh hay tổ chức tiệc thì lúc nào cũng có những yếu tố đó."),
            ]
            let turns = said.enumerated().map { i, one in
                var turn = Turn(speaker: one.0, words: Turns.words(of: one.2, t0: one.1, t1: one.1 + 12))
                turn.id = i
                return turn
            }
            try library.add(Transcript(engineID: "e", engineName: "Cohere Transcribe 2 Nano", seconds: 40, turns: turns), in: "m1")
            let minutes = Minutes(
                title: "", summary: "Nhóm chốt vật liệu vách hồ bóng và phần sân khấu của khu vui chơi. Vách dùng tấm poly để từ ngoài nhìn xuyên được vào trong.",
                topics: [.init(title: "Vì sao dồn sức cho sân khấu", points: [.init("Khách chụp ảnh và tổ chức tiệc ở đó", t: 888)])],
                decisions: [.init("Vách hồ bóng dùng tấm poly, không dùng mica", t: 770), .init("Sân khấu chỉ đóng bục, đồ trang trí dùng đồ rời", t: 853)],
                actions: [.init(task: "Dựng vách trong để nhìn xuyên vào hồ bóng", owner: "Tuấn", due: "thứ Sáu", t: 741), .init(task: "Làm phông sau sân khấu, có logo thương hiệu", owner: "Hùng", t: 885)])
            try library.add(MinutesRun(providerID: "gemini", name: "Gemini", transcriptID: "e", seconds: 9, inputTokens: nil, outputTokens: nil, minutes: minutes), in: "m1")
        }

        private static func clip(_ library: Library) throws {
            guard let file = Bundle.main.url(forResource: "two-voices", withExtension: "wav", subdirectory: "SelfCheck") else { throw CocoaError(.fileNoSuchFile) }
            var m = Meeting(id: "try", title: "Try", startedAt: .now, app: nil)
            (m.duration, m.state) = (14, .recorded)
            try library.save(m)
            try FileManager.default.copyItem(at: file, to: library.audio("try", "mic"))
        }

        private static func attempt(_ model: PhoneModel) {
            Task {
                model.wanted.forEach { model.models.download($0) }
                while !model.hasModels {
                    print("TRY waiting", model.wanted.map { "\($0.id) \(String(describing: model.models.status[$0.id]))" })
                    try? await Task.sleep(for: .seconds(10))
                }
                model.process("try", write: false)
                while model.jobs["try"] != nil || model.meeting("try")?.state == .recorded && model.meeting("try")?.problems.isEmpty == true {
                    try? await Task.sleep(for: .seconds(1))
                }
                print("TRY problems", model.meeting("try")?.problems ?? [])
                for turn in model.meeting("try").flatMap(model.library.chosenTranscript)?.turns ?? [] { print("TRY", turn.speaker, clock(turn.t0), turn.text) }
                print("TRY done")
                exit(0)
            }
        }
    }
#endif
