#if DEBUG
    import QuorumCore
    import SwiftUI

    /// Every state of the panel on one sheet, over a busy picture and over a plain page.
    @MainActor
    enum PanelSheet {
        static func all(_ model: AppModel) -> [(name: String, view: AnyView, size: CGSize)] {
            for i in 0..<LiveLevels.length {
                let mine = i / 11 % 3 == 1, level = 0.05 + 0.45 * abs(sin(Float(i) * 1.7))
                model.live.push(.init(mic: mine ? level : 0.0004, system: mine ? 0.0004 : level), elapsed: 754)
            }
            let calm = columns(before(model) + after(model)), o = opened(model), open = [[o[0], o[1]], [o[2], o[3], o[4]], [o[5], o[6]]]
            let size = CGSize(width: 1250, height: 760), tall = CGSize(width: 1250, height: 980)
            return [
                ("panel-busy", AnyView(Sheet(columns: calm).background(Busy())), size),
                ("panel-plain", AnyView(Sheet(columns: calm).background(Color(nsColor: .textBackgroundColor))), size),
                ("panel-open-busy", AnyView(Sheet(columns: open).background(Busy())), tall),
                ("panel-open-plain", AnyView(Sheet(columns: open).background(Color(nsColor: .textBackgroundColor))), tall),
                ("menubar", AnyView(MenuBarSheet(model: model, tiles: menus(model)).background(Color(nsColor: .underPageBackgroundColor))), CGSize(width: 1520, height: 720)),
                ("panel-access", AnyView(Sheet(columns: columns(accessible(model))).background(Busy())), size),
            ]
        }

        private static func columns(_ tiles: [Tile]) -> [[Tile]] { (0..<3).map { c in tiles.indices.filter { $0 % 3 == c }.map { tiles[$0] } } }

        struct Tile {
            let model: AppModel
            let panel: PanelModel
            var preview = PanelPreview()
        }

        private static let call = Call(bundleID: "com.google.Chrome", service: "Google Meet", title: say("Weekly review: go-live of the ordering app and the budget of the next quarter", "Họp tuần: go-live app đặt hàng và ngân sách dự kiến cho quý tới"))

        /// Texts of the examples; the app itself has no use for their translation.
        private static func say(_ english: String, _ vietnamese: String) -> String { L10n.locale.language.languageCode == .vietnamese ? vietnamese : english }

        /// A panel whose clock stands still at the last event.
        private static func panel(_ events: [(Double, PanelState.Event)]) -> PanelModel {
            let panel = PanelModel()
            var now = 0.0
            panel.clock = { now }
            panel.send(.show)
            panel.send(.shrink)
            for (time, event) in events {
                now = time
                panel.send(event)
            }
            return panel
        }

        private static func before(_ model: AppModel) -> [Tile] {
            let bare = Call(bundleID: "com.microsoft.teams", service: "Microsoft Teams")
            let small = [panel([(0, .started)]), panel([(0, .started)]), panel([(0, .started)]), panel([(0, .started), (1, .askStop)])]
            small[1].recorderWarning = .init(place: .theirs, text: tr("Nothing heard from the others yet"))
            mute(small[2])
            let tab = panel([(0, .started), (1, .hide(.tab))]), silentTab = panel([(0, .started), (1, .hide(.tab))])
            silentTab.recorderWarning = .init(place: .theirs, text: tr("Nothing heard from the others yet"))
            let offers = [panel([(0, .call(call, nil))]), panel([(0, .call(bare, nil))]), panel([(0, .call(call, nil)), (1, .askAlways)]), panel([(0, .call(call, .always)), (1.5, .tick)])]
            return (offers + small + [tab, silentTab]).map { Tile(model: model, panel: $0) }
        }

        private static func after(_ model: AppModel) -> [Tile] {
            let counting = panel([(0, .call(call, nil)), (0, .started), (1, .call(nil, nil)), (9, .tick), (16, .tick)])
            let talking = panel([(0, .call(call, nil)), (0, .started), (1, .call(nil, nil)), (9, .tick), (10, .speech)])
            var tiles = [counting, talking].map { Tile(model: model, panel: $0) }
            for m in model.meetings.prefix(3) { tiles.append(Tile(model: model, panel: panel([(0, .started), (1, .stopped(m.id))]))) }
            if let m = model.meetings.first {
                let job = AppModel.Job(stage: tr("\("Cohere Transcribe 2, Q8") is transcribing"), fraction: 0.42, isThinking: true)
                tiles.append(Tile(model: model, panel: panel([(0, .started), (1, .stopped(m.id))]), preview: .init(job: job)))
            }
            return tiles
        }

        private static func opened(_ model: AppModel) -> [Tile] {
            func tile(_ state: LiveTranscript.State, _ lines: [LiveTranscript.Line] = [], then events: [(Double, PanelState.Event)] = []) -> Tile {
                let text = LiveTranscript()
                text.state = state
                text.lines = lines
                return Tile(model: model, panel: panel([(0, .started), (0, .open)] + events), preview: .init(transcript: text, title: call.title))
            }
            let tiles = [tile(.on, lines), tile(.off), tile(.off, then: [(1, .askStop)]), tile(.on), tile(.off), tile(.loading), tile(.paused(say("Paused while the Mac is hot. The recording goes on.", "Tạm dừng vì máy đang nóng. Vẫn ghi âm bình thường.")), Array(lines.prefix(3)))]
            tiles[3].panel.recorderWarning = .init(place: .theirs, text: tr("Nothing heard from the others yet"))
            mute(tiles[4].panel)
            tiles[4].panel.note = "Lan gửi lại số liệu quý 3 trước thứ Sáu, nhớ hỏi anh Tuấn về phần thanh toán"
            return tiles
        }

        /// The menu bar while nothing goes on, in a call, and beside a recording.
        private static func menus(_ model: AppModel) -> [Tile] {
            let text = LiveTranscript()
            (text.state, text.lines) = (.on, lines)
            let silent = LiveTranscript()
            silent.state = .on
            return [Tile(model: model, panel: PanelModel()), Tile(model: model, panel: panel([(0, .call(call, nil))])),
                    Tile(model: model, panel: panel([(0, .started), (0, .hide(.menuBar))]), preview: .init(transcript: text, title: call.title)),
                    Tile(model: model, panel: panel([(0, .started), (0, .hide(.menuBar))]), preview: .init(transcript: silent, title: call.title))]
        }

        private static func accessible(_ model: AppModel) -> [Tile] {
            let all = before(model) + after(model) + opened(model).prefix(1)
            return [0, 4, 5, 8, 10, 12, 16].map { i in
                var tile = all[i]
                tile.preview.look = .init(isSolid: true, hasOutline: i != 4, isStill: true)
                return tile
            }
        }

        private static func mute(_ panel: PanelModel) { for i in 0...160 { panel.hear(.init(mic: 0, system: 0.2), at: Double(i) / 10) } }

        private static let lines: [LiveTranscript.Line] = [
            .init(id: 0, speaker: "s1", t0: 702, text: "Hôm nay mình review app đặt hàng, có ba cửa hàng báo lỗi từ tối qua.", settled: 200),
            .init(id: 1, speaker: "s1", t0: 711, text: "Hai nơi là do máy in cũ, nơi còn lại thì thanh toán bị timeout.", settled: 200),
            .init(id: 2, speaker: Speaker.me, t0: 722, text: "Em xử lý phần máy in xong trong chiều nay, còn timeout em cần thêm log.", settled: 200),
            .init(id: 3, speaker: "s1", t0: 734, text: "OK, deadline là thứ Sáu nhé. If the budget is approved we can open the next ten stores next month.", settled: 200),
            .init(id: 4, speaker: Speaker.me, t0: 748, text: "Vâng, vậy em sẽ gửi lại estimate cho chị Lan trước", settled: 33, fresh: 0),
        ]
    }

    /// The signs as the menu bar shows them, and what opens below.
    private struct MenuBarSheet: View {
        let model: AppModel
        let tiles: [PanelSheet.Tile]

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 28) {
                    let signs = [MenuGlyph.idle, MenuGlyph.call, MenuGlyph.working(0.42), MenuGlyph.recording("12:34", isWarning: false),
                                 MenuGlyph.recording("1:12:34", isWarning: true)]
                    ForEach(signs.indices, id: \.self) { Image(nsImage: signs[$0]) }
                    ForEach([0, 1, 3], id: \.self) { Image(nsImage: signs[$0]).scaleEffect(3).padding(.horizontal, 40) }
                }
                .frame(height: 60).padding(.horizontal, 20)
                HStack(alignment: .top, spacing: 20) {
                    ForEach(tiles.indices, id: \.self) { i in
                        MenuBarPanel(model: tiles[i].model, panel: tiles[i].panel, preview: tiles[i].preview)
                            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14)).shadow(radius: 8)
                    }
                }.padding(.horizontal, 20)
                Spacer(minLength: 0)
            }.padding(.top, 40).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct Sheet: View {
        let columns: [[PanelSheet.Tile]]

        var body: some View {
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<3) { column in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(columns[column].indices, id: \.self) { i in
                            let tile = columns[column][i]
                            PanelRoot(model: tile.model, panel: tile.panel, preview: tile.preview).fixedSize()
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.top, 28)
        }
    }

    /// Faces, slides and small text, like a shared screen in a call.
    private struct Busy: View {
        var body: some View {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(.init(colors: [.indigo, .teal, .orange, .pink]), startPoint: .zero, endPoint: .init(x: size.width, y: size.height)))
                for i in 0..<20 {
                    let box = CGRect(x: CGFloat(i % 5) * 260 - 10, y: CGFloat(i / 5) * 250 + 12, width: 280, height: 230)
                    context.fill(Path(roundedRect: box, cornerRadius: 12), with: .color([Color.black, .white, .yellow, .blue, .red, .white][i * 5 % 6].opacity(0.85)))
                    for row in 0..<13 {
                        context.draw(Text("Doanh thu quý 3 tăng 12% so với kế hoạch · row \(row)").font(.system(size: 12, weight: .semibold)).foregroundStyle(i * 5 % 6 == 0 || i * 5 % 6 == 3 ? .white : .black),
                                     at: .init(x: box.minX + 8, y: box.minY + 14 + CGFloat(row) * 17), anchor: .leading)
                    }
                }
            }
        }
    }
#endif
