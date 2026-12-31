#if DEBUG
    import AppKit
    import QuorumCore
    import SwiftUI

    /// Debug builds only, with `QUORUM_ROOT` set. `QUORUM_LYRICS=<file>` opens the transcript page with 1,500 made-up turns, times how
    /// it shows, scrolls and follows the sound, clicks in it with events of its own, writes what it found to the file and quits.
    @MainActor
    enum LyricsTour {
        static func run(_ model: AppModel, report: URL) {
            Task {
                var lines: [String] = [], failures = 0
                @MainActor func note(_ text: String) {
                    lines.append(text)
                    try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
                }
                @MainActor func check(_ name: String, _ ok: Bool) {
                    if !ok { failures += 1 }
                    note("\(ok ? "ok  " : "FAIL") \(name)")
                }
                func ms(_ seconds: Double) -> String { String(format: "%.2f ms", seconds * 1000) }
                func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

                L10n.use(Bundle.main.preferredLocalizations.first ?? "en")
                let (meeting, transcript) = make(model, id: "lyrics-long", turns: 1500, words: 40000)
                NSApp.windows.forEach { $0.orderOut(nil) }
                NSApp.activate()
                await pause(1)
                note("\(transcript.turns.count) turns, \(transcript.wordCount) words, \(clock(meeting.duration))")
                var clockStart = CACurrentMediaTime()
                let made = TranscriptLayout.make(transcript.turns, width: 600, font: .preferredFont(forTextStyle: .title2), cache: [:])
                note("lines and sentences of all turns: \(ms(CACurrentMediaTime() - clockStart)); index alone:")
                clockStart = CACurrentMediaTime()
                _ = Lyrics(transcript.turns)
                note("  \(ms(CACurrentMediaTime() - clockStart)), \(made.lyrics.sentences.reduce(0) { $0 + $1.count }) sentences")

                let meter = Meter()
                // The window is there with a short meeting first, so that what is timed is opening a page and not starting an app.
                let short = make(model, id: "lyrics-short", turns: 6, words: 100).0
                let window = window(model, short, isFree: true)
                await pause(2)
                clockStart = CACurrentMediaTime()
                model.selection = meeting.id
                var found: TranscriptPane?, stages: [String] = []
                while CACurrentMediaTime() - clockStart < 20 {
                    found = find(in: window.contentView).flatMap { $0.content?.cast.meeting.id == meeting.id ? $0 : nil }
                    if found != nil, stages.isEmpty { stages.append("page \(ms(CACurrentMediaTime() - clockStart))") }
                    if found?.layout_ != nil, stages.count == 1 { stages.append("lines \(ms(CACurrentMediaTime() - clockStart))") }
                    if let found, found.turnsView.draws > 0 { break }
                    await pause(0.002)
                }
                let first = CACurrentMediaTime() - clockStart
                guard let pane = found, pane.turnsView.draws > 0 else {
                    note("FAIL the page did not show")
                    exit(1)
                }
                note("window \(window.occlusionState.contains(.visible) ? "visible" : "NOT VISIBLE: locked or display off, no motion"); \(stages.joined(separator: ", "))")
                check("first show \(ms(first)) (target 300 ms)", first < 0.3)
                await pause(1)

                // Scrolling: the main thread's time for each frame, drawing included.
                var times: [Double] = []
                let height = pane.turnsView.frame.height, step = max((height - 800) / 600, 40)
                let drawn = pane.turnsView.draws
                for i in 0..<600 {
                    meter.total = 0
                    pane.scroll.contentView.scroll(to: CGPoint(x: 0, y: Double(i) * step))
                    pane.scroll.reflectScrolledClipView(pane.scroll.contentView)
                    await pause(0.016)
                    times.append(meter.total)
                }
                times.sort()
                let average = times.reduce(0, +) / Double(times.count)
                note("scrolled \(Int(height)) pt in 600 frames of \(Int(step)) pt, \(pane.turnsView.draws - drawn) draws")
                check("scroll frame: average \(ms(average)), median \(ms(times[300])), 95% \(ms(times[570])), worst \(ms(times.last!)) (target < 4 / < 12 ms)",
                      average < 0.004 && times.last! < 0.012)
                // The pace of a finger, not of a fling.
                var slow: [Double] = []
                for i in 0..<300 {
                    meter.total = 0
                    pane.scroll.contentView.scroll(to: CGPoint(x: 0, y: height / 2 + Double(i) * 40))
                    pane.scroll.reflectScrolledClipView(pane.scroll.contentView)
                    await pause(0.016)
                    slow.append(meter.total)
                }
                slow.sort()
                note("300 frames of 40 pt: average \(ms(slow.reduce(0, +) / 300)), 95% \(ms(slow[285])), median \(ms(slow[150])), worst \(ms(slow.last!))")
                // The same with all that is seen drawn anew in every frame.
                var whole: [Double] = []
                for i in 0..<200 {
                    meter.total = 0
                    pane.scroll.contentView.scroll(to: CGPoint(x: 0, y: Double(i) * step * 3))
                    pane.scroll.reflectScrolledClipView(pane.scroll.contentView)
                    pane.turnsView.setNeedsDisplay(pane.turnsView.visibleRect)
                    await pause(0.016)
                    whole.append(meter.total)
                }
                note("whole page drawn anew: average \(ms(whole.reduce(0, +) / 200)), worst \(ms(whole.max()!)); inside draw(): average \(ms(pane.turnsView.drawTime / Double(max(pane.turnsView.draws, 1))))")

                // Seeking.
                let player = model.player, lyrics = Lyrics(transcript.turns)
                @MainActor func current(_ time: Double) -> Bool {
                    guard let place = pane.now, place == lyrics.place(at: time), let line = pane.rects(of: place).first else { return false }
                    let seen = pane.turnsView.visibleRect
                    return seen.minY + (pane.content?.inset ?? 0) <= line.minY && line.maxY <= seen.maxY - (pane.content?.bottom ?? 0)
                }
                @MainActor func part() -> Double {
                    guard let place = pane.now, let line = pane.rects(of: place).first, let content = pane.content else { return -1 }
                    let clip = pane.scroll.contentView.bounds
                    return (line.midY - clip.minY - content.inset) / (clip.height - content.inset - content.bottom)
                }
                let target = transcript.turns[900].starts[0] + 0.1
                player.seek(target)
                await pause(1)
                check("seek to \(clock(target)): the right sentence, on screen at \(Int(part() * 100))% of the height", current(target) && abs(part() - 0.38) < 0.03)

                var seeks: [Double] = [], calls: [Double] = []
                player.isScrubbing = true
                var isRight = true
                for i in 0..<60 {
                    let time = meeting.duration * Double((i * 37) % 60 + 1) / 62
                    meter.total = 0
                    let began = CACurrentMediaTime()
                    player.seek(time)
                    calls.append(CACurrentMediaTime() - began)
                    await pause(0.03)
                    seeks.append(meter.total)
                    isRight = isRight && current(time)
                }
                player.isScrubbing = false
                check("60 seeks while dragging, each at once on its sentence", isRight)
                note("  main thread per dragged seek: average \(ms(seeks.reduce(0, +) / 60)), worst \(ms(seeks.max()!)); of that in Player.seek itself \(ms(calls.reduce(0, +) / 60))")

                // Playing.
                player.play(from: transcript.turns[400].t0)
                await pause(1.5)
                meter.total = 0
                await pause(4)
                let busy = meter.total
                check("playing: the right sentence, others dimmed (\(pane.dim))", pane.now == lyrics.place(at: player.time) && abs(pane.dim - 1) < 0.01)
                note("  main thread while playing: \(ms(busy / 40)) per tick on average, player bar and fades included")

                // The user scrolls away, then seeks.
                let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 900, wheel2: 0, wheel3: 0)!
                pane.scroll.scrollWheel(with: NSEvent(cgEvent: wheel)!)
                await pause(0.6)
                let away = pane.scroll.contentView.bounds.minY
                await pause(1.5)
                check("a scroll of the user stops following and offers the way back",
                      !pane.isFollowing && !pane.back.isHidden && pane.scroll.contentView.bounds.minY == away)
                player.seek(transcript.turns[402].starts[0] + 0.1)
                await pause(1)
                check("a seek follows again", pane.isFollowing && pane.back.isHidden && current(player.time))
                player.pause()
                await pause(0.6)
                check("paused: nothing is dimmed", pane.dim == 0)

                // Double click, split, join.
                @MainActor func click(_ at: CGPoint, _ count: Int) {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        let event = NSEvent.mouseEvent(with: type, location: pane.turnsView.convert(at, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
                        if type == .leftMouseDown { pane.turnsView.mouseDown(with: event) } else { pane.turnsView.mouseUp(with: event) }
                    }
                }
                let turn = pane.now!.turn
                let line = pane.rects(of: pane.now!)[0], point = CGPoint(x: line.minX + 8, y: line.midY)
                let before = player.time
                click(point, 1)
                check("click on a sentence: the position goes there, no sound starts", !player.isPlaying && abs(player.time - lyrics[pane.now!].t0) < 0.01)
                click(point, 2)
                await pause(0.6)
                check("double click edits that turn (was at \(clock(before)))", pane.editing == transcript.turns[turn].id && pane.editor != nil)
                pane.endEditing()
                await pause(0.3)
                let text = transcript.turns[turn].text
                pane.content?.split(transcript.turns[turn].id, text, text.count / 2)
                await pause(0.6)
                check("split in two", pane.content?.transcript.turns.count == 1501 && pane.rows.count == 1501)
                if let menu = pane.menu(for: turn + 1), let join = menu.items.first(where: { $0.title == tr("Join with the turn above") }) {
                    NSApp.sendAction(join.action!, to: join.target, from: join)
                }
                await pause(0.6)
                check("join with the turn above", pane.content?.transcript.turns.count == 1500 && pane.content?.transcript.turns[turn].text == text && pane.rows.count == 1500)

                note(failures == 0 ? "all checks passed" : "\(failures) FAILED")
                exit(0)
            }
        }

        /// Snapshot pages: the transcript while playing, after scrolling away, and a very long one.
        static func pictures(_ model: AppModel, _ file: (String) -> URL, _ only: [String]?) async {
            guard ProcessInfo.processInfo.environment["QUORUM_ROOT"] != nil, ["lyrics", "lyrics-away", "lyrics-long"].contains(where: { only?.contains($0) ?? true }) else { return }
            let kept = model.selection
            func shoot(_ name: String, turns: Int, words: Int, width: CGFloat = 1180, _ act: (TranscriptPane, Transcript) async -> Void) async {
                guard only?.contains(name) ?? true else { return }
                let (meeting, transcript) = make(model, id: "snap-\(name)", turns: turns, words: words)
                let window = window(model, meeting, width: width)
                try? await Task.sleep(for: .seconds(1))
                if let pane = find(in: window.contentView) { await act(pane, transcript) }
                try? await Task.sleep(for: .seconds(1.2))
                Snapshots.picture(of: window, file(name))
                model.player.pause()
                window.contentViewController = nil
                window.close()
                model.player.close()
            }
            await shoot("lyrics", turns: 80, words: 2000) { _, transcript in
                model.player.play(from: transcript.turns[31].starts[transcript.turns[31].starts.count / 3] + 0.1)
            }
            await shoot("lyrics-away", turns: 80, words: 2000) { pane, transcript in
                model.player.play(from: transcript.turns[20].t0 + 0.1)
                try? await Task.sleep(for: .seconds(1))
                let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -900, wheel2: 0, wheel3: 0)!
                pane.scroll.scrollWheel(with: NSEvent(cgEvent: wheel)!)
                try? await Task.sleep(for: .seconds(0.5))
                // The pointer on the map.
                let on = pane.map.convert(CGPoint(x: TranscriptMap.width - 4, y: pane.map.bounds.height * 0.62), to: nil)
                if let event = NSEvent.mouseEvent(with: .mouseMoved, location: on, modifierFlags: [], timestamp: 0, windowNumber: pane.window!.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { pane.map.mouseMoved(with: event) }
            }
            await shoot("lyrics-long", turns: 1500, words: 40000) { _, transcript in
                model.player.seek(transcript.turns[700].t0 + 0.1)
            }
            model.selection = kept
        }

        /// `isFree` lets the list choose the meeting, instead of showing this one for good.
        private static func window(_ model: AppModel, _ meeting: Meeting, width: CGFloat = 1180, isFree: Bool = false) -> NSWindow {
            model.selection = meeting.id
            let window = NSWindow(contentRect: .init(x: 80, y: 80, width: width, height: 780),
                                  styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.toolbarStyle = .unified
            let detail = MeetingView(model: model, meeting: meeting, preview: .init(page: .transcript)).id(meeting.id)
            let host = NSHostingController(rootView: MainView(model: model, preview: isFree ? nil : AnyView(detail)).frame(width: width, height: 780))
            host.sceneBridgingOptions = [.toolbars, .title]
            window.contentViewController = host
            window.setContentSize(.init(width: width, height: 780))
            window.makeKeyAndOrderFront(nil)
            return window
        }

        private static func find(in view: NSView?) -> TranscriptPane? {
            guard let view else { return nil }
            if let pane = view as? TranscriptPane { return pane }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }

        /// A meeting with a long transcript of made-up talk and silent sound of its length.
        private static func make(_ model: AppModel, id: String, turns count: Int, words total: Int) -> (Meeting, Transcript) {
            let vi = L10n.language == "vi"
            let said = vi ? [
                "Mình chốt ngày go-live là thứ Sáu tuần sau nhé.", "Phần thanh toán còn lỗi khi khách đổi thẻ giữa chừng.", "Để em kiểm tra lại log rồi báo anh trong chiều nay.",
                "Đội bán hàng cần bản hướng dẫn trước thứ Năm, nếu không thì họ không kịp tập.", "Ừ, đúng rồi.", "Chi phí máy chủ tháng này tăng 3.5 lần so với dự kiến, chủ yếu do phần lưu trữ ảnh, video, v.v. nên mình cần xem lại cách nén.",
                "Có ai phản đối không?", "Nếu test tải không đạt thì mình lùi một tuần, không cố.",
            ] : [
                "Let's ship on Friday next week.", "Payment still fails when the customer changes card halfway through.", "I will check the logs and tell you this afternoon.",
                "Sales need the guide before Thursday, or they will not have time to practise.", "Yes, exactly.",
                "The servers cost 3.5 times what we planned this month, mostly storing photos, video and so on, so we should look at how we compress them.",
                "Does anybody disagree?", "If the load test does not pass we move by a week rather than push it.",
            ]
            var random = Dice(seed: 7)
            var turns: [Turn] = [], time = 0.0, left = total
            var speaker = Speaker.me
            for i in 0..<count {
                let mean = left / (count - i)
                var words = max(min(Int(random.next() % UInt64(mean * 2)), left - (count - i - 1)), 2)
                if i == count - 1 { words = left }
                left -= words
                var text: [Substring] = []
                while text.count < words { text += said[Int(random.next() % UInt64(said.count))].split(separator: " ") }
                let spoken = text.prefix(words).enumerated().map { n, word in SpokenWord(String(word), time + Double(n) * 0.32, time + Double(n + 1) * 0.32) }
                speaker = [Speaker.me, "s1", "s2", "s3"].filter { $0 != speaker }[Int(random.next() % 3)]
                turns.append(Turn(id: i, speaker: speaker, words: spoken))
                time += Double(words) * 0.32 + 0.7
            }
            let transcript = Transcript(engineID: "cohere-2", engineName: "Cohere Transcribe 2", seconds: 40, turns: turns)
            var meeting = Meeting(id: id, title: vi ? "Chốt kế hoạch go-live hệ thống thanh toán" : "Go-live plan for the payment system", startedAt: .now.addingTimeInterval(-86400), app: "Google Meet")
            meeting.state = .processed
            meeting.duration = time
            meeting.transcriptID = transcript.id
            meeting.speakerNames = ["s1": "Lan", "s2": "Minh", "s3": "Hoa"]
            meeting.notes = [0.12, 0.34, 0.41, 0.77].map { Moments.line(at: time * $0) }.joined(separator: "\n")
            try! model.library.save(meeting)
            try! model.library.save(transcript, in: id)
            // Silence of the meeting's length, as holes in the file: 16-bit zeros are silent.
            let rate = 8000, frames = Int(time) * rate
            for track in ["mic", "system"] {
                // The header of a mono 16-bit WAV.
                var header = Data("RIFF".utf8)
                func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
                put(UInt32(36 + frames * 2))
                header.append(contentsOf: "WAVEfmt ".utf8)
                put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
                header.append(contentsOf: "data".utf8)
                put(UInt32(frames * 2))
                FileManager.default.createFile(atPath: model.library.audio(id, track).path, contents: header)
                if let file = try? FileHandle(forWritingTo: model.library.audio(id, track)) {
                    try? file.truncate(atOffset: UInt64(header.count + frames * 2))
                    try? file.close()
                }
                var peaks = [UInt8](repeating: 0, count: Int(time) * peakRate)
                for turn in turns where (turn.speaker == Speaker.me) == (track == "mic") {
                    for i in Int(turn.t0) * peakRate..<min(Int(turn.t1) * peakRate, peaks.count) { peaks[i] = UInt8(30 + random.next() % 190) }
                }
                try? Data(peaks).write(to: model.library.peaks(id, track))
            }
            if model.meeting(id) == nil { model.add(meeting) } else { model.update(id) { $0 = meeting } }
            return (meeting, transcript)
        }

        /// How long the main thread was busy, from the outside: what runs between waking and sleeping, drawing included.
        private final class Meter {
            var total = 0.0
            private var woke = CACurrentMediaTime()

            init() {
                for (activity, order) in [(CFRunLoopActivity.afterWaiting, CFIndex.min), (.beforeWaiting, CFIndex.max)] {
                    let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { [unowned self] _, activity in
                        if activity == .afterWaiting { woke = CACurrentMediaTime() } else { total += CACurrentMediaTime() - woke }
                    }
                    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
                }
            }
        }
    }

    /// The same made-up talk in every run.
    private struct Dice {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return seed >> 33
        }
    }
#endif
