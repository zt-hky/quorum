#if DEBUG
    import AppKit
    import QuorumCore

    /// `QUORUM_PANEL=<file>` walks the real window through every state without recording anything, clicks and drags it with events of
    /// its own (the pointer of the user stays where it is), writes the frames it reads back to the file, and quits.
    @MainActor
    enum PanelTour {
        static func run(_ model: AppModel, report: URL) {
            for key in ["panelForm", "panelSpots", "panelHeight"] { UserDefaults.quorum.removeObject(forKey: key) }
            model.settings.callRules = [:]
            model.settings.hidesToTab = true
            model.panel.transcriptHeight = 170
            let window = FloatingPanel(model: model), panel = model.panel, area = NSScreen.main!.visibleFrame
            var lines: [String] = [], failures = 0
            var pointer = CGPoint(x: area.midX, y: area.midY)
            panel.pointer = { pointer }
            panel.act = { lines.append("  action: \($0)") }
            let isLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] != nil
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            func text(_ r: CGRect) -> String { "x \(Int(r.minX)) y \(Int(r.minY)) w \(Int(r.width)) h \(Int(r.height))" }

            /// Waits for the motion to end, then compares.
            func check(_ name: String, _ expected: @autoclosure () -> Bool = true) async {
                try? await Task.sleep(for: .seconds(0.9))
                let card = window.frame.insetBy(dx: FloatingPanel.shadow, dy: FloatingPanel.shadow)
                let isPlaced = !window.isVisible || abs(card.minX - window.card.minX) < 1 && abs(card.minY - window.card.minY) < 1 && card.size == window.card.size
                let isInside = !window.isVisible || area.insetBy(dx: -1, dy: -1).contains(card)
                let ok = expected() && isPlaced && isInside && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front
                if !ok { failures += 1 }
                lines.append("\(ok ? "ok  " : "FAIL") \(name): \(window.isVisible ? text(card) : "no window"), form \(panel.state.form), key \(window.isKeyWindow)")
                let picture = report.deletingPathExtension().path + "-\(lines.count).png"
                if window.isVisible { Snapshots.picture(of: window, URL(filePath: picture)) }
            }
            func event(_ type: NSEvent.EventType, _ at: CGPoint) {
                pointer = at
                let e = NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: at), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
                window.sendEvent(e)
            }
            func click(_ at: CGPoint) async {
                event(.leftMouseDown, at)
                try? await Task.sleep(for: .milliseconds(60))
                event(.leftMouseUp, at)
            }
            func drag(_ from: CGPoint, _ to: CGPoint) async {
                event(.leftMouseDown, from)
                for i in 1...12 {
                    try? await Task.sleep(for: .milliseconds(16))
                    event(.leftMouseDragged, .init(x: from.x + (to.x - from.x) * Double(i) / 12, y: from.y + (to.y - from.y) * Double(i) / 12))
                }
                try? await Task.sleep(for: .milliseconds(16))
                event(.leftMouseUp, to)
            }
            func away() { pointer = CGPoint(x: area.midX, y: area.midY) }
            var card: CGRect { window.card }
            /// What the menu bar shows and offers now.
            func menuBar(_ name: String) {
                // macOS keeps copies without a menu for the other spaces.
                for bar in NSApp.windows where bar.className == "NSStatusBarWindow" {
                    guard let menu = (bar.value(forKey: "statusItem") as? NSStatusItem)?.menu else { continue }
                    menu.delegate?.menuNeedsUpdate?(menu)
                    menu.update()
                    lines.append("     menu bar, \(name): width \(Int(bar.frame.width)); " + menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))
                    Snapshots.picture(of: bar, URL(filePath: report.deletingPathExtension().path + "-bar-\(name).png"))
                }
            }

            Task {
                let call = Call(bundleID: "com.google.Chrome", service: "Google Meet", title: "Weekly sync")
                lines.append("screen \(text(area)), sharing \(window.sharingType.rawValue)")
                panel.send(.show)
                panel.send(.shrink)
                panel.send(.call(call, nil))
                await check("offer", window.isVisible && card.maxX == area.maxX - 12 && card.maxY == area.maxY - 112)
                panel.send(.cancel)
                await check("offer skipped", !window.isVisible && panel.state.callToRecord == call)
                menuBar("call")
                panel.send(.started)
                await check("recording, small", window.isVisible && panel.state.form == .small)
                let small = card

                pointer = CGPoint(x: small.minX + 40, y: small.midY)
                event(.mouseMoved, pointer)
                await check("pointer passes over: nothing opens", card == small && panel.state.form == .small)
                await click(pointer)
                await check("click opens", panel.state.form == .open && card.maxX == small.maxX && card.maxY == small.maxY)
                panel.send(.shrink)
                await check("small again", card == small)

                let stop = CGPoint(x: small.maxX - 6 - 28 - 2 - 14, y: small.midY)
                await click(stop)
                await click(stop)
                await check("double click on stop: no stop", !lines.contains("  action: stop"))
                panel.send(.cancel)
                await click(stop)
                await check("stop asks", panel.state.isConfirming)
                panel.send(.stop)
                await check("second click stops", lines.contains("  action: stop"))
                away()

                await drag(.init(x: card.minX + 60, y: card.midY), .init(x: area.minX + 90, y: area.minY + 60))
                await check("dragged to the lower left: snaps to the corner, does not open", card.minX == area.minX + 12 && card.minY == area.minY + 12 && panel.state.form == .small)
                panel.send(.open)
                await check("opens upwards from there", card.minY == area.minY + 12)
                panel.send(.shrink)
                await check("small again")
                await drag(.init(x: card.minX + 60, y: card.midY), .init(x: area.minX + 2, y: area.midY))
                await check("dragged into the left edge: tab", panel.state.form == .tab && card.minX == area.minX)
                away()
                await click(.init(x: card.midX, y: card.midY))
                await check("click on the tab: back", panel.state.form == .small && card.minX == area.minX + 12)
                await click(.init(x: card.maxX - 6 - 14, y: card.midY))
                await check("hide button: tab", panel.state.form == .tab)
                await drag(.init(x: card.midX, y: card.midY), .init(x: area.maxX - 300, y: area.maxY - 200))
                await check("tab pulled out", panel.state.form == .small && card.minX > area.midX)
                model.liveTranscript.state = .on
                model.liveTranscript.lines = (0..<12).map { .init(id: $0, speaker: $0 % 3 == 0 ? Speaker.me : "s1", t0: Double($0) * 5, text: "Line \($0) of what is said in this meeting.", settled: 99) }
                panel.send(.open)
                await check("live transcript", panel.transcriptHeight == 170)
                let tall = card
                await drag(.init(x: tall.midX, y: tall.minY + 10), .init(x: tall.midX, y: tall.minY - 90))
                await check("handle pulled down 100: taller, the top stays", abs(card.height - tall.height - 100) < 2 && card.maxY == tall.maxY)
                panel.send(.shrink)
                await check("small again")
                panel.send(.hide(.menuBar))
                await check("only the menu bar", !window.isVisible && panel.state.isRecording)
                menuBar("recording")
                panel.send(.show)
                await check("show panel", window.isVisible)

                panel.send(.open)
                panel.takeKeyboard()
                // The lock screen keeps the keyboard from every app.
                await check("open for a note\(isLocked ? ", keyboard not checked: locked" : ": takes the keyboard")", (isLocked || window.isKeyWindow) && panel.state.form == .open)
                window.cancelOperation(nil)
                await check("escape: gives it back", !window.isKeyWindow && panel.state.form == .small)
                NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
                await check("screens changed: same place")

                away()
                panel.send(.call(call, nil))
                panel.send(.call(nil, nil))
                try? await Task.sleep(for: .seconds(8.4))
                await check("8 s of silence after the call: asks", panel.state.face == .ended && panel.state.countdown != nil)
                panel.send(.speech)
                await check("speech holds the countdown", panel.state.countdown == nil)
                panel.send(.cancel)
                await check("keep recording", panel.state.face == .recording)
                panel.send(.stopped(model.meetings.first?.id ?? ""))
                await check("saved")
                pointer = CGPoint(x: card.midX, y: card.midY)
                try? await Task.sleep(for: .seconds(8))
                await check("saved stays under the pointer", window.isVisible)
                away()
                try? await Task.sleep(for: .seconds(7.5))
                await check("saved leaves by itself", !window.isVisible)
                lines.append(failures == 0 ? "all ok" : "\(failures) failed")
                try? lines.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
        }
    }
#endif
