#if DEBUG
    import AppKit
    import CoreML
    import Foundation
    import QuorumCore
    import SwiftUI
    import TranscribeCpp
    import os

    /// Debug builds only: measures the speech side without a window. `QUORUM_BENCH=<job>` and the paths as arguments; one JSON line per
    /// clip on standard output, the cost of the whole run at the end.
    enum SpeechBench {
        static var job: String? { ProcessInfo.processInfo.environment["QUORUM_BENCH"] }

        static func run(_ job: String) {
            Transcribe.disableLogging()
            let args = Array(CommandLine.arguments.dropFirst())
            do {
                switch job {
                case "asr": try transcribe(model: args[0], folder: args[1], language: args.count > 2 && args[2] != "auto" ? args[2] : nil)
                case "diarize": try diarize(model: args[0], folder: args[1])
                case "detect": try detect(folder: args[0], backend: args.count > 1 && args[1] == "metal" ? .metal : .cpu)
                case "voices": try voices(folder: args[0], units: args.count > 1 ? args[1] : "all")
                case "live": try live(model: args[0], mic: args[1], system: args[2], speed: args.count > 3 ? Double(args[3])! : 1)
                case "soak": try MainActor.assumeIsolated { try soak(model: args[0], mic: args[1], system: args[2], hours: Double(args[3])!, speed: Double(args[4])!) }
                case "words": MainActor.assumeIsolated { words(hours: Double(args[0])!) }
                case "check": try check()
                case "renew": MainActor.assumeIsolated { renew(whileRecording: args.first == "recording") }
                case "record": MainActor.assumeIsolated { record() }
                case "labels": MainActor.assumeIsolated { labels() }
                case "process": MainActor.assumeIsolated { process(ids: Array(args.prefix { !$0.hasPrefix("-") })) }
                case "spans": try spans(model: args[0], folder: args[1])
                case "stretches": try stretches(folder: args[0])
                default: print("unknown job \(job)")
                }
            } catch {
                print(error)
                exit(1)
            }
            exit(0)
        }

        // MARK: Cost

        /// What this process has used so far.
        struct Cost {
            var wall = ProcessInfo.processInfo.systemUptime, cpu = 0.0, gpu = 0.0, joules = 0.0, footprint = 0.0, peak = 0.0

            static var now: Cost {
                var c = Cost(), usage = rusage_info_v6()
                withUnsafeMutablePointer(to: &usage) { p in
                    _ = p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0) }
                }
                var base = mach_timebase_info()
                mach_timebase_info(&base)
                c.cpu = Double(usage.ri_user_time + usage.ri_system_time) * Double(base.numer) / Double(base.denom) / 1e9
                c.joules = Double(usage.ri_energy_nj) / 1e9
                c.footprint = Double(usage.ri_phys_footprint) / 1e6
                c.peak = Double(usage.ri_lifetime_max_phys_footprint) / 1e6
                var power = task_power_info_v2(), count = mach_msg_type_number_t(MemoryLayout<task_power_info_v2>.size / MemoryLayout<natural_t>.size)
                _ = withUnsafeMutablePointer(to: &power) { p in
                    p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO_V2), $0, &count) }
                }
                c.gpu = Double(power.gpu_energy.task_gpu_utilisation) / 1e9
                return c
            }
        }

        static func emit(_ value: [String: Any]) {
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
            FileHandle.standardOutput.write(data + Data("\n".utf8))
        }

        static func total(_ name: String, since a: Cost, audio: Double) {
            let b = Cost.now, wall = b.wall - a.wall
            func round(_ x: Double) -> Double { (x * 1000).rounded() / 1000 }
            emit(["total": name, "audio": round(audio), "wall": round(wall), "speed": round(audio / wall), "cpu": round(b.cpu - a.cpu), "gpu": round(b.gpu - a.gpu),
                  "cpuJoules": round(b.joules - a.joules), "footprintMB": round(b.footprint), "peakMB": round(b.peak)])
        }

        private static func clips(_ folder: String) throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }

        // MARK: Jobs

        private static func transcribe(model path: String, folder: String, language: String?) throws {
            let clips = try clips(folder), load = Cost.now, phrases = try LocalSpeech.phrases(URL(filePath: path))
            let start = Cost.now
            emit(["load": start.wall - load.wall])
            var audio = 0.0
            for clip in clips {
                let samples = try Wav.read(clip), t = Cost.now.wall, text = try phrases.text(of: samples, in: language)
                audio += Double(samples.count) / Double(sampleRate)
                emit(["clip": clip.lastPathComponent, "text": text, "wall": Cost.now.wall - t, "audio": Double(samples.count) / Double(sampleRate)])
            }
            total("asr \(URL(filePath: path).lastPathComponent)", since: start, audio: audio)
        }

        private static func diarize(model: String, folder: String) throws {
            let start = Cost.now
            var audio = 0.0
            for clip in try clips(folder) {
                let samples = try Wav.read(clip), t = Cost.now.wall
                let spans = try LocalSpeech.diarize(samples, model: URL(filePath: model))
                audio += Double(samples.count) / Double(sampleRate)
                emit(["clip": clip.lastPathComponent, "wall": Cost.now.wall - t, "audio": Double(samples.count) / Double(sampleRate),
                      "spans": spans.map { [$0.speaker, $0.t0, $0.t1] as [Any] }])
            }
            total("diarize \(URL(filePath: model).lastPathComponent)", since: start, audio: audio)
        }

        private static func detect(folder: String, backend: Backend) throws {
            let file = Bundle.main.url(forResource: "silero-vad-v6.2-F32", withExtension: "gguf")!
            let session = try Model(path: file.path, options: ModelOptions(backend: backend)).vadSession()
            let clips = try clips(folder).map { Wav.floats(try Wav.read($0)) }
            let start = Cost.now
            var audio = 0.0
            for samples in clips {
                // As the live transcript does it: a quarter of a second at a time.
                for from in stride(from: 0, to: samples.count, by: 4096) { _ = try session.streamFeed(Array(samples[from..<min(from + 4096, samples.count)])) }
                audio += Double(samples.count) / Double(sampleRate)
            }
            total("detect \(backend)", since: start, audio: audio)
            let whole = Cost.now
            for samples in clips { _ = try session.run(samples) }
            total("detect \(backend) at once", since: whole, audio: audio)
        }

        /// The live path from two files as if they were recorded now: pieces of a tenth of a second on both sides at once.
        private static func live(model: String, mic: String, system: String, speed: Double) throws {
            let tracks = [true: try Wav.read(URL(filePath: mic)), false: try Wav.read(URL(filePath: system))]
            let start = Cost.now, length = Double(tracks.values.map(\.count).max()!) / Double(sampleRate)
            let clock: @Sendable () -> Double = { (ProcessInfo.processInfo.systemUptime - start.wall) * speed }
            struct Log {
                var board = LiveBoard(), delays: [Double] = [], first: [Double] = [], seen: Set<String> = [], states: [String] = [], names: [[Any]] = []
                /// Words on the screen by line, and how many of them were changed or taken back after they had been shown.
                var shown: [Int: [Substring]] = [:], changed = 0
            }
            let log = OSAllocatedUnfairLock(uncheckedState: Log())
            let people = ProcessInfo.processInfo.environment["QUORUM_ROOT"].flatMap { try? Library(root: URL(filePath: $0)).people() } ?? []
            let engine = LiveEngine(.init(model: URL(filePath: model), languages: ["vi", "en"], fixer: KeywordFixer([]), people: people), clock: clock) { event in
                log.withLock { log in
                    guard case .heard(let phrases) = event else { return log.states.append("\(event) at \(Int(clock()))") }
                    for p in phrases {
                        log.board.put(p.text, mine: p.mine, speaker: p.mine ? Speaker.me : "s1", t0: p.t0, t1: p.t1, ended: p.ended)
                        if log.seen.insert("\(p.mine)\(p.t0)").inserted { log.first.append(clock() - p.t0) }
                        if p.ended { log.delays.append(clock() - p.t1) }
                        if let name = p.name { log.names.append([name, p.t0, p.t1]) }
                    }
                    for line in log.board.lines {
                        let words = line.text.split(separator: " "), before = log.shown.updateValue(words, forKey: line.id) ?? []
                        log.changed += before.count - zip(before, words).prefix { $0 == $1 }.count
                    }
                }
            }
            engine.start()
            let step = sampleRate / 10
            var at = 0, lastReport = start
            while Double(at) / Double(sampleRate) < length {
                for (mine, samples) in tracks where at < samples.count {
                    engine.feed.put(Array(samples[at..<min(at + step, samples.count)]), mine: mine, at: Double(at) / Double(sampleRate))
                }
                at += step
                Thread.sleep(forTimeInterval: max(0, Double(at) / Double(sampleRate) - clock()) / speed)
                if at % (sampleRate * 30) == 0 {
                    let now = Cost.now
                    emit(["at": at / sampleRate, "footprintMB": now.footprint, "cpuShare": (now.cpu - lastReport.cpu) / (now.wall - lastReport.wall)])
                    lastReport = now
                }
            }
            Thread.sleep(forTimeInterval: 3)
            engine.stop()
            Thread.sleep(forTimeInterval: 1)
            func part(_ share: Double, _ list: [Double]) -> Double { list.sorted()[min(Int(Double(list.count) * share), list.count - 1)] }
            let end = log.withLock { $0 }
            for line in end.board.lines { emit(["speaker": line.speaker, "t0": line.t0, "text": line.text]) }
            emit(["phrases": end.delays.count, "finalDelayP50": part(0.5, end.delays), "finalDelayP95": part(0.95, end.delays), "firstTextP50": part(0.5, end.first),
                  "firstTextP95": part(0.95, end.first),
                  "words": end.board.lines.reduce(0) { $0 + $1.text.split(separator: " ").count }, "changedAfterShown": end.changed, "states": end.states, "names": end.names])
            total("live", since: start, audio: length)
        }

        /// The words of a live transcript as on the page of the recording and as in the panel.
        @MainActor private static func liveWindow(_ live: LiveTranscript) -> NSWindow {
            struct Screen: View {
                let live: LiveTranscript
                var body: some View {
                    HStack {
                        LiveWords(lines: live.lines, names: [:]).frame(width: 600)
                        LiveWords(lines: live.lines, names: [:], size: .card).frame(width: 300)
                    }
                }
            }
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 920, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: Screen(live: live))
            return window
        }

        /// Points of text below what each scroll view in `view` shows.
        @MainActor private static func below(_ view: NSView) -> [Double] {
            if let scroll = view as? NSScrollView, let page = scroll.documentView { return [(page.frame.height - scroll.contentView.bounds.maxY).rounded()] }
            return view.subviews.flatMap(below)
        }

        /// Made-up words of a call of `hours` in a window on the screen, many times faster than anybody speaks: does the end stay in sight,
        /// and what does it cost when there are thousands of lines?
        @MainActor private static func words(hours: Double) {
            let live = LiveTranscript(), window = liveWindow(live), start = Cost.now
            NSApplication.shared.setActivationPolicy(.accessory)
            window.orderFrontRegardless()
            var board = LiveBoard(), t = 0.0, n = 0, slowest = 0.0, lost = 0, last = start
            while t < hours * 3600 {
                let mine = n / 3 % 2 == 0, said = (0..<(5 + n * 7 % 23)).map { "từ\(($0 * 31 + n) % 997)" }
                for part in 1...4 {
                    let words = said.prefix(said.count * part / 4).joined(separator: " ")
                    board.put(words, mine: mine, speaker: mine ? Speaker.me : "s\(1 + n / 6 % 3)", t0: t, t1: t + Double(part), ended: part == 4)
                    live.lines = board.lines
                    let before = Cost.now.wall
                    RunLoop.main.run(until: .now + 0.02)
                    slowest = max(slowest, Cost.now.wall - before - 0.02)
                }
                (t, n) = (t + 5, n + 1)
                guard n % 120 == 0 else { continue }
                RunLoop.main.run(until: .now + 1)
                let now = Cost.now, left = below(window.contentView!)
                if left.contains(where: { $0 > 24 }) { lost += 1 }
                emit(["minute": Int(t / 60), "lines": live.lines.count, "below": left, "footprintMB": now.footprint.rounded(), "slowestDrawMS": (slowest * 1000).rounded(),
                      "cpuShare": (now.cpu - last.cpu) / (now.wall - last.wall), "isVisible": window.occlusionState.contains(.visible)])
                (slowest, last) = (0, now)
            }
            emit(["survived": hours, "lines": live.lines.count, "lost": lost])
            total("words", since: start, audio: hours * 3600)
        }

        /// The live transcript of a very long call, with the words drawn as on the page and in the panel, in a window nobody sees. The two
        /// files are played over and over, each time cut at another sample. Every ten minutes of the call one side falls silent without a
        /// word, and half an hour before the end the words are switched off and on. A crash ends it; one line a minute tells what it costs.
        @MainActor private static func soak(model: String, mic: String, system: String, hours: Double, speed: Double) throws {
            let tracks = [true: try Wav.read(URL(filePath: mic)), false: try Wav.read(URL(filePath: system))]
            let whole = tracks.values.map(\.count).min()!, start = Cost.now, step = sampleRate / 10
            let clock: @Sendable () -> Double = { (ProcessInfo.processInfo.systemUptime - start.wall) * speed }
            let live = LiveTranscript(), setup = LiveEngine.Setup(model: URL(filePath: model), languages: ["vi", "en"], fixer: KeywordFixer([]), people: [])
            func begin() -> LiveFeed { live.start(setup, clock: clock, speaking: { _, _ in nil }, named: { _, _ in }) }
            NSApplication.shared.setActivationPolicy(.prohibited)
            Motion.isStill = true
            let window = liveWindow(live)
            (window.alphaValue, window.ignoresMouseEvents) = (0, true)
            window.orderBack(nil)

            var feed = begin(), at = 0, last = start, slowest = 0.0, states: [String: Int] = [:], words = 0
            while Double(at) < hours * 3600 * Double(sampleRate) {
                let second = at / sampleRate, round = at / whole
                for (mine, samples) in tracks {
                    let isGone = second % 600 < 8 && (second / 600) % 2 == (mine ? 0 : 1), from = at % whole + round * 137
                    if !isGone, from < samples.count { feed.put(Array(samples[from..<min(from + step, samples.count)]), mine: mine, at: Double(at) / Double(sampleRate)) }
                }
                at += step
                if at == Int((hours - 0.5) * 3600) * sampleRate {
                    live.stop()
                    RunLoop.main.run(until: .now + 1)
                    feed = begin()
                }
                let wait = (Double(at) / Double(sampleRate) - clock()) / speed, before = Cost.now.wall
                if wait > 0 { RunLoop.main.run(until: .now + wait) }
                window.contentView!.layoutSubtreeIfNeeded()
                slowest = max(slowest, Cost.now.wall - before - max(wait, 0))
                guard at % (sampleRate * 60) == 0 else { continue }
                let now = Cost.now
                states["\(live.state)", default: 0] += 1
                words = live.lines.reduce(0) { $0 + $1.text.split(separator: " ").count }
                emit(["minute": at / sampleRate / 60, "lines": live.lines.count, "words": words, "state": "\(live.state)", "footprintMB": now.footprint.rounded(), "below": below(window.contentView!),
                      "cpuShare": (now.cpu - last.cpu) / (now.wall - last.wall), "slowestDrawMS": (slowest * 1000).rounded(), "late": (clock() - Double(at) / Double(sampleRate)).rounded()])
                (last, slowest) = (now, 0)
            }
            live.stop()
            RunLoop.main.run(until: .now + 2)
            if let path = ProcessInfo.processInfo.environment["QUORUM_PICTURE"], let view = window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: picture)
                try picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            }
            emit(["survived": hours, "lines": live.lines.count, "words": words, "states": states])
            total("soak", since: start, audio: hours * 3600)
        }

        /// A real recording of 50 seconds in the library at `QUORUM_ROOT`, during which both devices break. Prints numbers only and deletes
        /// the sound. Does nothing when the microphone is not allowed yet, so it never asks.
        @MainActor private static func record() {
            guard Permissions.microphone == .authorized else { return emit(["skipped": "the microphone is not allowed"]) }
            let library = try! Library(root: URL(filePath: ProcessInfo.processInfo.environment["QUORUM_ROOT"]!)), models = ModelStore(folder: library.models)
            let meeting = try! library.create(title: "bench", app: nil), recorder = try! Recorder(library: library, id: meeting.id)
            Task { try! await recorder.openDevices() }
            let counts = OSAllocatedUnfairLock(initialState: ["mic": 0, "system": 0])
            // The live transcript listens along; of what it hears only the amount is told.
            let live = LiveTranscript()
            let feed = live.start(.init(model: models.path(models.serving(.live) ?? models.wanted(.live)), languages: ["vi", "en"], fixer: KeywordFixer([]), people: []),
                                  clock: { [weak recorder] in recorder?.elapsed ?? 0 }, speaking: { _, _ in nil }, named: { _, _ in })
            recorder.listen { track, samples, time in
                counts.withLock { $0[track]! += samples.count }
                // The test sound is played too quietly to disturb anybody, and made loud again here.
                feed.put(track == "mic" ? samples : samples.map { Int16(clamping: Int($0) * 60) }, mine: track == "mic", at: time)
            }
            var worst = 0.0
            for second in 1...50 {
                let before = Cost.now.wall
                RunLoop.main.run(until: .now + 1)
                worst = max(worst, Cost.now.wall - before - 1)
                if second == 10 { recorder.breakDown("mic", refusing: 3) }
                if second == 30 { recorder.breakDown("system", refusing: 0) }
                if second % 5 == 0 { emit(["at": second, "warning": recorder.warning ?? "", "heard": counts.withLock { $0 }, "silent": recorder.systemIsSilent,
                                             "live": "\(live.state)", "linesOfOthers": live.lines.count { $0.speaker != Speaker.me }]) }
            }
            live.stop(recorder)
            let asked = Cost.now.wall
            let seconds = recorder.stop(library: library, id: meeting.id)
            emit(["stopTook": Cost.now.wall - asked])
            let files = ["mic", "system"].map { (try? Data(contentsOf: library.audio(meeting.id, $0), options: .alwaysMapped).count) ?? 0 }
            emit(["seconds": seconds, "bytes": files, "gaps": recorder.gaps.map(\.text), "lateMain": worst])
            for track in ["mic", "system"] { try? FileManager.default.removeItem(at: library.audio(meeting.id, track)) }
        }

        /// Every model for the Neural Engine in the library at `QUORUM_ROOT` against the self-check: loaded twice, then asked.
        private static func check() throws {
            let folder = URL(filePath: ProcessInfo.processInfo.environment["QUORUM_ROOT"]!).appending(path: "models")
            for model in ModelJob.all.map({ LocalModel.with($0.neural) }) {
                let first = Cost.now, isRight = try LocalSpeech.isRight(model, at: folder.appending(path: model.folder!)), second = Cost.now
                _ = try LocalSpeech.isRight(model, at: folder.appending(path: model.folder!))
                emit(["model": model.id, "isRight": isRight, "first": second.wall - first.wall, "again": Cost.now.wall - second.wall])
            }
        }

        /// The library at `QUORUM_ROOT` as the app finds it at its start, with the live transcript switched on: users of the old models get
        /// the new ones, those are tried, and the old ones go. Says what is in use at every change until nothing changes any more. With
        /// `whileRecording` nothing heavy may run, and after three seconds somebody asks for live words.
        @MainActor private static func renew(whileRecording: Bool) {
            let model = try! AppModel(library: Library(root: URL(filePath: ProcessInfo.processInfo.environment["QUORUM_ROOT"]!)))
            model.settings.liveTranscript = true
            let start = Cost.now
            var last = "", quiet = 0, asks = whileRecording
            if whileRecording { Task { await ModelQueue.shared.pause(true) } }
            RunLoop.main.run(until: .now + 0.2)
            model.renewModels()
            while quiet < 100 {
                if asks, Cost.now.wall - start.wall > 3 {
                    asks = false
                    emit(["asked for live words at": Cost.now.wall - start.wall])
                    model.models.check(.live, atOnce: true)
                }
                let store = model.models
                func name(_ job: ModelJob, now: Bool = false) -> String { store.serving(job, now: now)?.id ?? "nothing" }
                let trouble = LocalModel.all.compactMap { m in store.trouble(m).map { "\(m.id): \($0)" } }
                let state = "live \(name(.live, now: true)), speakers \(name(.speakers)), has \(store.downloaded.sorted()), \(trouble)"
                let isBusy = !whileRecording && LocalModel.all.contains { if case .downloading = store.status[$0.id] { true } else { false } } || trouble.contains { $0.hasSuffix("…") && (!whileRecording || $0.hasPrefix(ModelJob.live.neural)) }
                quiet = state == last && !isBusy ? quiet + 1 : 0
                if state != last { emit(["at": Cost.now.wall - start.wall, "state": state]) }
                last = state
                RunLoop.main.run(until: .now + 0.05)
            }
        }

        /// Do names stick? Processes the calls of the library at `QUORUM_ROOT` one after the other. In the first, the user names everybody;
        /// `truth.json` in each folder tells who spoke when.
        @MainActor private static func labels() {
            let model = library()
            func truth(_ id: String, _ t0: Double, _ t1: Double) -> String {
                let spans = (try? JSONSerialization.jsonObject(with: Data(contentsOf: model.library.folder(id).appending(path: "truth.json")))) as? [[Any]] ?? []
                return spans.max { a, b in
                    func both(_ s: [Any]) -> Double { min(s[2] as! Double, t1) - max(s[1] as! Double, t0) }
                    return both(a) < both(b)
                }?[0] as? String ?? ""
            }
            func run(_ id: String) {
                model.process(id, engines: ["cohere-2-nano"], writers: [])
                while model.jobs[id] != nil { RunLoop.main.run(until: .now + 0.1) }
            }
            func show(_ step: String, _ id: String) {
                let m = model.meeting(id)!, turns = model.library.transcripts(id).first?.turns ?? []
                var who: [String: [String: Int]] = [:]
                for t in turns { who[t.speaker, default: [:]][truth(id, t.t0, t.t1), default: 0] += t.words.count }
                let samples = model.library.samples(id)
                emit(["step": step, "problems": m.problems, "speakers": who.keys.sorted().map { s -> [String: Any] in
                    ["speaker": s, "words by": who[s]!, "named": m.speakerNames[s] ?? "", "byVoice": m.recognised.contains(s), "asked": m.suggested[s]?.name ?? "",
                     "oneVoice": samples.first { $0.speaker == s }?.isOneVoice ?? false]
                }])
            }
            let ids = model.meetings.map(\.id).sorted()
            run(ids[0])
            show("first call", ids[0])
            for speaker in Set(model.library.transcripts(ids[0]).first?.turns.map(\.speaker) ?? []) where speaker != Speaker.me {
                let turns = model.library.transcripts(ids[0])[0].turns.filter { $0.speaker == speaker }
                let names = Dictionary(turns.map { (truth(ids[0], $0.t0, $0.t1), $0.words.count) }, uniquingKeysWith: +)
                model.name(speaker, names.max { $0.value < $1.value }!.key, in: ids[0], remember: true)
            }
            run(ids[0])
            show("first call again, names kept", ids[0])
            for id in ids.dropFirst() {
                run(id)
                show(id, id)
            }
            emit(["people": model.people.map { ["name": $0.name, "isMe": $0.isMe, "samples": $0.samples.map(\.meeting)] as [String: Any] }])
        }

        /// The library at `QUORUM_ROOT`. Whatever outputs earlier debug runs left in the settings, a bench hands nothing over.
        @MainActor private static func library() -> AppModel {
            let model = try! AppModel(library: Library(root: URL(filePath: ProcessInfo.processInfo.environment["QUORUM_ROOT"]!)))
            model.settings.outputs = []
            model.settings.nothingLeaves = true
            return model
        }

        /// Meetings of the library at `QUORUM_ROOT` through the whole pipeline, with the settings given as `-settings`.
        @MainActor private static func process(ids: [String]) {
            let model = library()
            for id in ids {
                let start = Cost.now
                model.process(id, engines: model.settings.engines, writers: model.settings.writers)
                while model.jobs[id] != nil { RunLoop.main.run(until: .now + 0.05) }
                emit(["meeting": id, "wall": Cost.now.wall - start.wall, "problems": model.meeting(id)?.problems ?? []])
            }
        }

        /// Who spoke when, as the pipeline finds it: speech is looked for first and the silence cut out.
        private static func spans(model: String, folder: String) throws {
            for clip in try clips(folder) {
                let samples = try Wav.read(clip), map = try LocalSpeech.speech(in: samples)
                var speech = samples
                map.cut(&speech)
                let found = map.count == 0 ? [] : map.original(try LocalSpeech.diarize(speech, model: URL(filePath: model)))
                let rate = Double(sampleRate)
                emit(["clip": clip.lastPathComponent, "audio": Double(samples.count) / rate, "heard": Double(map.count) / rate, "phrases": map.phrases().count,
                      "longest": Double(map.phrases().map(\.count).max() ?? 0) / rate, "spans": found.map { [$0.speaker, $0.t0, $0.t1] as [Any] }])
            }
        }

        /// The voiceprint of every stretch in `refs.json` (clip: [[who, from, to]]), at most ten seconds of each.
        private static func stretches(folder: String) throws {
            let refs = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: folder).appending(path: "refs.json"))) as! [String: [[Any]]]
            let voices = try VoiceprintModel()
            for (clip, spans) in refs.sorted(by: { $0.key < $1.key }) {
                let samples = try Wav.read(URL(filePath: folder).appending(path: clip))
                for s in spans {
                    let t0 = s[1] as! Double, t1 = min(s[2] as! Double, t0 + 10), from = Int(t0 * Double(sampleRate)), to = min(Int(t1 * Double(sampleRate)), samples.count)
                    guard to - from >= sampleRate / 2, let vector = try voices.vector(of: Array(samples[from..<to])) else { continue }
                    emit(["clip": clip, "who": "\(s[0])", "t0": t0, "t1": s[2], "vector": vector])
                }
            }
        }

        private static func voices(folder: String, units: String) throws {
            let kind: [String: MLComputeUnits] = ["cpu": .cpuOnly, "gpu": .cpuAndGPU, "ane": .cpuAndNeuralEngine, "all": .all]
            let model = try VoiceprintModel(units: kind[units] ?? .all)
            let clips = try clips(folder)
            _ = try model.vector(of: Wav.read(clips[0]))
            let start = Cost.now
            var audio = 0.0, out: [String: [Float]] = [:]
            for clip in clips {
                let samples = try Wav.read(clip)
                out[clip.lastPathComponent] = try model.vector(of: samples)
                audio += Double(samples.count) / Double(sampleRate)
            }
            total("voices \(units)", since: start, audio: audio)
            try JSONEncoder().encode(out).write(to: URL(filePath: folder).appending(path: "voices-\(units).json"))
        }
    }
#endif
