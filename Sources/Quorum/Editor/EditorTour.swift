#if DEBUG
    import AppKit
    import QuorumCore
    import SwiftUI

    /// `QUORUM_EDITOR=<file>` puts the editor of the minutes in a window, types into it and presses its keys through the responder
    /// chain, compares the blocks that come out, writes what it found to the file, and quits. It uses a pasteboard of its own and
    /// leaves the user's alone.
    @MainActor
    enum EditorTour {
        @Observable
        final class Paper {
            var minutes = Minutes(title: "", summary: "")
            var saves = 0
        }

        private struct Stage: View {
            @Bindable var paper: Paper
            let editor: DocumentController
            let player = Player()

            var body: some View {
                ScrollView {
                    MinutesView(player: player, minutes: Binding(get: { paper.minutes }, set: { paper.minutes = $0; paper.saves += 1 }),
                                people: [.init(name: "Kỳ", speaker: Speaker.me), .init(name: "Lan", speaker: "s1")], version: "tour", editor: editor)
                        .padding(40)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }

        static func run(report: URL) {
            let paper = Paper(), editor = DocumentController()
            let window = NSWindow(contentRect: .init(x: 120, y: 120, width: 760, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: Stage(paper: paper, editor: editor).frame(width: 760, height: 700))
            window.orderFrontRegardless()
            let board = NSPasteboard(name: .init("vn.io.kyng.quorum.tour"))
            var log: [String] = [], failures = 0

            func pause(_ milliseconds: Int = 40) async {
                // An event of the run loop, as every real key brings one: it ends the step that undo takes back.
                if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                  context: nil, subtype: 0, data1: 0, data2: 0) {
                    NSApp.postEvent(event, atStart: false)
                }
                try? await Task.sleep(for: .milliseconds(milliseconds))
            }
            var view: EditorTextView { editor.view! }
            func show(_ blocks: [Minutes.Block]) -> String {
                blocks.map { block in
                    let text = block.kind == .table ? block.rows.map { $0.map(\.plain).joined(separator: ",") }.joined(separator: ";") : block.text.plain
                    return "\(block.kind.rawValue)\(block.indent > 0 ? ">\(block.indent)" : "")\(block.done ? "✓" : "")(\(text))"
                }.joined(separator: " ")
            }
            func check(_ name: String, _ wanted: String) async {
                await pause(80)
                let got = show(editor.document), ok = got == wanted
                if !ok { failures += 1 }
                log.append("\(ok ? "ok  " : "FAIL") \(name)\(ok ? "" : ":\n      wanted \(wanted)\n      got    \(got)")")
            }
            func expect(_ name: String, _ ok: Bool, _ more: @autoclosure () -> String = "") {
                if !ok { failures += 1 }
                log.append("\(ok ? "ok  " : "FAIL") \(name)\(ok ? "" : ": \(more())")")
            }
            func press(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) async {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, characters: characters,
                                             charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
                if modifiers.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
                await pause()
            }
            func type(_ text: String) async {
                for c in text {
                    view.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0))
                    await pause(25)
                }
            }
            func enter() async { await press(36, "\r") }
            func tab(_ back: Bool = false) async { await press(48, back ? "\u{19}" : "\t", back ? .shift : []) }
            func backspace() async { await press(51, "\u{7f}") }
            func select(_ words: String) {
                let range = (view.string as NSString).range(of: words)
                view.setSelectedRange(range)
            }
            func caret(after words: String) {
                let range = (view.string as NSString).range(of: words)
                view.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
            }

            Task {
                await pause(800)
                guard editor.view != nil else {
                    try? "FAIL no editor view".write(to: report, atomically: true, encoding: .utf8)
                    exit(1)
                }
                window.makeFirstResponder(view)
                await check("empty", "")

                await type("Plan")
                await press(4, "H", [.command, .shift])
                await check("⇧⌘H makes a heading", "heading(Plan)")
                await enter()
                await type("Hello world")
                await check("return after a heading gives body text", "heading(Plan) paragraph(Hello world)")
                await enter()
                await type("- one")
                await check("'- ' starts a list", "heading(Plan) paragraph(Hello world) bullet(one)")
                await enter()
                await type("two")
                await tab()
                await check("tab indents", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two)")
                await enter()
                await enter()
                await check("return on an empty item outdents", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) bullet()")
                await enter()
                await type("[] do it")
                await check("'[] ' starts a checklist", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task(do it)")
                await enter()
                await type("second")
                await press(32, "U", [.command, .shift])
                await check("⇧⌘U ticks", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task(do it) task✓(second)")
                await press(126, String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .control, .numericPad, .function])
                await check("⌃⌘↑ moves the paragraph", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it)")
                caret(after: "do it")
                await enter()
                await type("x")
                view.setSelectedRange(NSRange(location: view.selectedRange().location - 1, length: 0))
                await backspace()
                await check("backspace at the start makes body text", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) paragraph(x)")
                caret(after: "x")
                await backspace()
                await press(17, "t", [.command, .option])
                await check("⌥⌘T makes a table", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(,;,)")
                await type("a")
                await tab()
                await type("b")
                await tab()
                await type("c")
                await tab()
                await type("d")
                await tab()
                await type("e")
                await check("tab moves through cells and adds a row", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b;c,d;e,)")
                await tab(true)
                await type("D")
                await check("shift-tab goes back a cell", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b;c,D;e,)")
                await enter()
                await type("2")
                await backspace()
                await backspace()
                await backspace()
                await backspace()
                await check("return breaks a line in a cell; backspace stops at its start", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b;c,;e,)")
                editor.edit(table: .columnAfter, at: editor.line(at: view.selectedRange().location, in: editor.lines))
                await check("add a column", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b,;c,,;e,,)")
                editor.edit(table: .deleteRow, at: editor.line(at: view.selectedRange().location, in: editor.lines))
                await check("delete a row", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b,;e,,)")

                view.setSelectedRange(NSRange(location: (view.string as NSString).length - 1, length: 0))
                await type("/quo")
                expect("'/' opens the menu and typing narrows it", editor.slash?.choices == [.quote], "\(String(describing: editor.slash))")
                await enter()
                await type("said")
                await check("'/' turns the line into a quote", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b,;e,,) quote(said)")
                await enter()
                await enter()
                await type("---")
                await check("--- makes a divider", "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b,;e,,) quote(said) divider()")

                select("world")
                await press(11, "b", .command)
                expect("⌘B makes bold", editor.document[1].text.runs == [.init("Hello "), .init("world", .bold)], "\(editor.document[1].text)")

                view.setSelectedRange(NSRange(location: view.string.utf16.count - 1, length: 0))
                // As a Vietnamese input method types: text that is still being composed.
                view.setMarkedText("tie", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                await pause(80)
                view.setMarkedText("tiê", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                await pause(80)
                expect("marked text stays marked", view.hasMarkedText() && view.string.hasSuffix("tiê\n"), view.string.suffix(20).debugDescription)
                view.setMarkedText("tiế", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                await pause(80)
                view.insertText("tiếng ", replacementRange: NSRange(location: NSNotFound, length: 0))
                await type("Việt")
                let full = "heading(Plan) paragraph(Hello world) bullet(one) bullet>1(two) task✓(second) task(do it) table(a,b,;e,,) quote(said) divider() paragraph(tiếng Việt)"
                await check("composed text arrives", full)
                let final = editor.document

                // Back to the start, then forward again.
                var steps = 0
                while view.undoManager?.canUndo == true, steps < 400 {
                    view.undoManager?.undo()
                    steps += 1
                    await pause(10)
                }
                log.append("     \(steps) steps of undo")
                await check("undo goes back to the start text", "")
                steps = 0
                while view.undoManager?.canRedo == true, steps < 400 {
                    view.undoManager?.redo()
                    steps += 1
                    await pause(10)
                }
                expect("redo gives everything again", editor.document == final, "\(steps) steps: \(show(editor.document))")

                await pause(900)
                expect("saved when typing paused", paper.minutes.blocks == final, show(paper.minutes.blocks ?? []))
                expect("the fields follow the document", paper.minutes.actions.map(\.task) == ["second", "do it"] && paper.minutes.actions.map(\.done) == [true, false],
                       "\(paper.minutes.actions)")

                // A tick made elsewhere replaces the text.
                var outside = paper.minutes.body
                if let i = outside.firstIndex(where: { $0.kind == .task && !$0.done }) { outside[i].done = true }
                paper.minutes.body = outside
                await pause(200)
                expect("a change from outside is shown", editor.document == outside, show(editor.document))
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: view.string.utf16.count - 1, length: 0))
                await type("!")
                NotificationCenter.default.post(name: .quorumSaves, object: nil)
                expect("quorumSaves writes at once", paper.minutes.blocks?.last?.text.plain == "tiếng Việt!", show(paper.minutes.blocks ?? []))

                // Copy everything, and paste it into an empty document.
                let before = editor.document
                view.selectAll(nil)
                _ = view.writeSelection(to: board, types: DocumentController.copyTypes)
                expect("copy offers every form", DocumentController.copyTypes.allSatisfy { board.data(forType: $0) != nil }, "\(board.types ?? [])")
                await backspace()
                await check("select all and delete", "")
                editor.paste(board)
                await pause(80)
                expect("paste of our own copy gives the same blocks", editor.document == before, show(editor.document))
                view.undoManager?.undo()
                await check("undo the paste", "")

                // From other apps.
                board.clearContents()
                board.setString("<meta charset='utf-8'><h2>Từ web</h2><ul><li>một<ul><li>hai</li></ul></li></ul><table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>", forType: .html)
                editor.paste(board)
                await check("paste HTML", "heading(Từ web) bullet(một) bullet>1(hai) table(A,B;1,2)")
                view.undoManager?.undo()
                await check("undo", "")
                board.clearContents()
                board.setString("# Title\n- [x] done\n1. first", forType: .string)
                editor.paste(board)
                await check("paste Markdown", "title(Title) task✓(done) numbered(first)")
                view.undoManager?.undo()
                board.clearContents()
                board.setString("# not a title", forType: .string)
                editor.paste(board, plain: true)
                await check("paste and match style", "paragraph(# not a title)")
                view.undoManager?.undo()
                await check("undo", "")

                // The other keys for styles, on the last line.
                view.undoManager?.removeAllActions()
                view.selectAll(nil)
                await backspace()
                await type("word")
                for (code, key, flags, wanted) in [(UInt16(17), "T", NSEvent.ModifierFlags.shift, "title"), (38, "J", .shift, "subheading"), (11, "B", .shift, "paragraph"),
                                                    (37, "L", .shift, "task"), (26, "&", .shift, "bullet"), (25, "(", .shift, "numbered"), (11, "B", .shift, "paragraph")] {
                    await press(code, key, flags.union(.command))
                    await check("key makes \(wanted)", "\(wanted)(word)")
                }
                await enter()
                await type("below")
                editor.duplicate(unit: 0)
                await check("duplicate", "paragraph(word) paragraph(word) paragraph(below)")
                editor.delete(unit: 1)
                await check("delete a block", "paragraph(word) paragraph(below)")

                // With the pointer: the circle ticks, the handle drags.
                caret(after: "below")
                await enter()
                await type("[] ticked")
                await pause(100)
                func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
                }
                if let circle = view.point(check: true, line: 2) {
                    view.mouseDown(with: mouse(.leftMouseDown, circle))
                    await check("a click on the circle ticks", "paragraph(word) paragraph(below) task✓(ticked)")
                } else {
                    expect("circle found", false)
                }
                if let handle = view.point(check: false, line: 2), let first = editor.lines.first {
                    let top = view.lineRect(first).minY
                    NSApp.postEvent(mouse(.leftMouseDragged, CGPoint(x: handle.x, y: top)), atStart: false)
                    NSApp.postEvent(mouse(.leftMouseUp, CGPoint(x: handle.x, y: top)), atStart: false)
                    view.mouseDown(with: mouse(.leftMouseDown, handle))
                    await check("dragging the handle moves the block", "task✓(ticked) paragraph(word) paragraph(below)")
                } else {
                    expect("handle found", false)
                }

                // Find has its bar in the page's scroll view.
                await press(3, "f", [.command, .option])
                await pause(300)
                expect("⌥⌘F opens the find bar", view.enclosingScrollView?.isFindBarVisible == true)

                log.append(failures == 0 ? "all ok" : "\(failures) failed")
                try? log.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
                board.releaseGlobally()
                Snapshots.picture(of: window, report.deletingPathExtension().appendingPathExtension("png"))
                exit(failures == 0 ? 0 : 1)
            }
        }
    }
#endif
