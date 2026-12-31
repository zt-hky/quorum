#if DEBUG
    import AppKit
    import QuorumCore
    import SwiftUI

    /// Debug builds only, with `QUORUM_ROOT` set. `QUORUM_PAGES=<file>` goes through the pages of a meeting as a user does and checks that
    /// nothing else in the window is built or drawn anew: not the buttons, not the list, not the inspector.
    @MainActor
    enum PagesTour {
        static func run(_ model: AppModel, report: URL) {
            Task {
                var lines: [String] = [], failures = 0
                func check(_ name: String, _ ok: Bool) {
                    if !ok { failures += 1 }
                    lines.append("\(ok ? "ok  " : "FAIL") \(name)")
                    try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
                }
                func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

                NSApp.windows.forEach { $0.orderOut(nil) }
                guard let meeting = model.meetings.first(where: { $0.minutesID != nil && $0.transcriptID != nil }) else { exit(1) }
                model.selection = meeting.id
                UserDefaults.quorum.set(true, forKey: "inspector")
                let size = CGSize(width: 1320, height: 780)
                let window = NSWindow(contentRect: .init(origin: .init(x: 80, y: 80), size: size),
                                      styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.toolbarStyle = .unified
                let host = NSHostingController(rootView: MainView(model: model).frame(minWidth: 820, minHeight: 520))
                host.sceneBridgingOptions = [.toolbars, .title]
                window.contentViewController = host
                window.setContentSize(size)
                Snapshots.show(window)
                await pause(2.5)
                model.showsSetup = false
                window.attachedSheet.map(window.endSheet)
                await pause(0.5)

                guard let frame = window.contentView?.superview, let tabs: NSSegmentedControl = find(in: frame), tabs.segmentCount == 3 else {
                    check("the three pages are there to choose", false)
                    exit(1)
                }
                func go(to page: Int) {
                    tabs.selectedSegment = page
                    tabs.sendAction(tabs.action, to: tabs.target)
                }
                // Each page once: from then on it is there.
                for page in [1, 2, 0] {
                    go(to: page)
                    await pause(0.8)
                }
                let buttons = window.toolbar?.items.map(ObjectIdentifier.init) ?? [], pages = scrolls(in: frame)
                for (page, name) in [(1, "transcript"), (2, "notes"), (0, "minutes")] {
                    let before = Snapshots.image(of: window).image
                    let began = CACurrentMediaTime()
                    go(to: page)
                    frame.layoutSubtreeIfNeeded()
                    let took = (CACurrentMediaTime() - began) * 1000
                    var worst = (left: 0.0, right: 0.0)
                    for _ in 0..<12 {
                        await pause(0.03)
                        let now = Snapshots.image(of: window).image
                        // The columns below the bar; the shades of a button under it belong to the page.
                        worst.left = max(worst.left, difference(before, now, x: 0..<200, of: size))
                        worst.right = max(worst.right, difference(before, now, x: 1075..<1320, of: size))
                    }
                    check("\(name): the buttons above are the same", (window.toolbar?.items.map(ObjectIdentifier.init) ?? []) == buttons)
                    check("\(name): the list stands still (\(percent(worst.left)) changed)", worst.left < 0.001)
                    check("\(name): the inspector stands still (\(percent(worst.right)) changed)", worst.right < 0.001)
                    check("\(name): no page is made anew", scrolls(in: frame) == pages)
                    check("\(name): there in \(String(format: "%.1f", took)) ms", took < 100)
                }

                // The inspector opens and closes: afterwards the transcript is drawn once, where it stood before.
                go(to: 1)
                await pause(1)
                let whole = Snapshots.image(of: window).image
                for shown in [false, true] {
                    UserDefaults.quorum.set(shown, forKey: "inspector")
                    await pause(1.2)
                    Snapshots.picture(of: window, report.deletingLastPathComponent().appending(path: "pages-inspector-\(shown ? "on" : "off").png"))
                }
                let changed = difference(whole, Snapshots.image(of: window).image, x: 0..<1320, of: size)
                check("closing and opening the inspector leaves the page as it was (\(percent(changed)) changed)", changed < 0.002)
                // Narrow, the inspector is no column any more, and nothing goes to the overflow.
                for width in [820, size.width] {
                    window.setContentSize(.init(width: width, height: size.height))
                    await pause(3)
                    let bar = window.toolbar
                    let shown = Set((bar?.visibleItems ?? []).map(ObjectIdentifier.init))
                    let hidden = (bar?.items ?? []).filter { !shown.contains(ObjectIdentifier($0)) }.map(\.itemIdentifier.rawValue)
                    check("at \(Int(width)) no button in the overflow \(hidden)", hidden.allSatisfy { $0.contains("Space") || $0.contains("Separator") })
                    let page: TranscriptPane? = find(in: frame)
                    Snapshots.picture(of: window, report.deletingLastPathComponent().appending(path: "pages-\(Int(width)).png"))
                    check("at \(Int(width)) the page is \(Int(page?.bounds.width ?? 0)) points wide", (page?.bounds.width ?? 0) > 500)
                    check("at \(Int(width)) the buttons are the same", (bar?.items.map(ObjectIdentifier.init) ?? []) == buttons)
                    Snapshots.picture(of: window, report.deletingLastPathComponent().appending(path: "pages-\(Int(width)).png"))
                }
                // Three AIs, and the last is removed while its address is being typed: the field saves once more as it goes.
                let rows = Rows()
                window.contentViewController = NSHostingController(rootView: RowsView(rows: rows))
                window.toolbar = nil
                await pause(0.5)
                let fields = all(NSTextField.self, in: window.contentView!).filter(\.isEditable)
                window.makeFirstResponder(fields.last)
                (window.firstResponder as? NSTextView)?.insertText("https://", replacementRange: NSRange(location: 0, length: 0))
                await pause(0.3)
                let typed = fields.last?.stringValue ?? ""
                rows.list.removeLast()
                await pause(0.5)
                check("an AI removed while its address is typed (\(typed)) leaves the others alone", typed == "https://c" && rows.list.map(\.baseURL) == ["a", "b"])
                lines.append("\(failures) failures")
                try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
                exit(failures == 0 ? 0 : 1)
            }
        }

        /// The share of one core that the page, the floating panel and the menu bar take while a recording runs, without any sound or model.
        static func recordingCost(_ model: AppModel, report: URL) {
            Task {
                NSApp.windows.forEach { $0.orderOut(nil) }
                model.showsSetup = false
                let meeting = Meeting(id: "snap-cost", title: "Cost", startedAt: .now, app: "Google Meet")
                model.add(meeting)
                model.pretend(recording: meeting.id)
                model.selection = meeting.id
                model.panel.send(.started)
                let window = NSWindow(contentRect: .init(x: 80, y: 80, width: 1180, height: 780), styleMask: [.titled, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let host = NSHostingController(rootView: MainView(model: model).frame(minWidth: 820, minHeight: 520))
                host.sceneBridgingOptions = [.toolbars, .title]
                window.contentViewController = host
                window.setContentSize(.init(width: 1180, height: 780))
                Snapshots.show(window)
                var pushes = 0
                let ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        pushes += 1
                        let level = 0.02 + 0.4 * abs(sin(Float(pushes) * 1.7)), mine = pushes / 25 % 2 == 0
                        model.live.push(.init(mic: mine ? level : 0.0004, system: mine ? 0.0004 : level), elapsed: Double(pushes) / 10)
                    }
                }
                func used() -> Double {
                    var usage = rusage()
                    getrusage(RUSAGE_SELF, &usage)
                    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
                }
                try? await Task.sleep(for: .seconds(4))
                let before = used()
                try? await Task.sleep(for: .seconds(20))
                let share = (used() - before) / 20
                ticker.invalidate()
                try? "\(share < 0.15 ? "ok  " : "FAIL") a recording on screen takes \(percent(share)) of a core".write(to: report, atomically: true, encoding: .utf8)
                exit(share < 0.15 ? 0 : 1)
            }
        }

        @Observable final class Rows { var list = ["a", "b", "c"].map { LLMProvider(name: $0, kind: .openAI, baseURL: $0, model: "") } }

        private struct RowsView: View {
            @Bindable var rows: Rows
            var body: some View { VStack { EditableRows($rows.list) { $one in AddressField(title: one.name, text: $one.baseURL) } }.frame(width: 400, height: 300) }
        }

        private static func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] { ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) } }

        private static func percent(_ part: Double) -> String { String(format: "%.3f%%", part * 100) }

        private static func find<T: NSView>(in view: NSView) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { find(in: $0) }.first
        }

        private static func scrolls(in view: NSView) -> Set<ObjectIdentifier> {
            view.subviews.reduce(into: view is NSScrollView ? [ObjectIdentifier(view)] : []) { $0.formUnion(scrolls(in: $1)) }
        }

        /// Share of the points of a column, below the bar and above the player, that look different.
        private static func difference(_ a: NSBitmapImageRep?, _ b: NSBitmapImageRep?, x: Range<Int>, of size: CGSize) -> Double {
            guard let a, let b, a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh, let one = a.bitmapData, let two = b.bitmapData else { return 1 }
            let scale = Double(a.pixelsWide) / size.width, bytes = a.bitsPerPixel / 8
            var changed = 0, all = 0
            for y in stride(from: Int(60 * scale), to: a.pixelsHigh - Int(60 * scale), by: 2) {
                for x in stride(from: Int(Double(x.lowerBound) * scale), to: Int(Double(x.upperBound) * scale), by: 2) {
                    let at = y * a.bytesPerRow + x * bytes
                    all += 1
                    if (0..<3).contains(where: { abs(Int(one[at + $0]) - Int(two[at + $0])) > 12 }) { changed += 1 }
                }
            }
            return Double(changed) / Double(max(all, 1))
        }
    }
#endif
