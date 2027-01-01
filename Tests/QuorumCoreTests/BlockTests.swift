import Foundation
import PDFKit
import Testing
@testable import QuorumCore

private func meeting() -> Meeting {
    var meeting = Meeting(id: "b", title: "Họp", startedAt: Date(timeIntervalSince1970: 1_790_000_000), app: nil)
    meeting.duration = 600
    return meeting
}

private let writers = Minutes(title: "T", summary: "Chốt lịch.\nCòn một việc.",
                              topics: [.init(title: "Giá", points: [.init("So ba gói", t: 20)], table: [["Gói", "Giá"], ["A", "10"]])],
                              decisions: [.init("Dời sang thứ năm", t: 65)],
                              actions: [.init(task: "Gửi biên bản", owner: "Đức", due: "thứ sáu", dueDate: "2027-01-08", t: 70)],
                              questions: [.init("Ai trực?")], kind: .general)

/// Every block and every style once.
private func everything() -> [Minutes.Block] {
    let styled = RichText(runs: [.init("đậm", .bold), .init(" "), .init("nghiêng", .italic), .init(" "), .init("gạch", .underline), .init(" "),
                                 .init("xoá", .strikethrough), .init(" "), .init("vàng", .highlight), .init(" "), .init("trang", link: "https://example.com/a")])
    return [
        .init(.title, "Tiêu đề"), .init(.heading, "Mục lớn"), .init(.subheading, "Mục nhỏ"), .init(.paragraph, styled, t: 5),
        .init(.bullet, "chấm"), .init(.bullet, "chấm con", indent: 1), .init(.numbered, "một"), .init(.numbered, "hai"),
        .init(.numbered, "hai con", indent: 1), .init(.numbered, "ba"), .init(.task, "việc", done: true, owner: "Lan", due: "thứ hai"),
        .init(.quote, "lời dẫn"), .init(.divider), .table([["Cột | một", "Hai"], ["a", RichText(runs: [.init("b", .bold)])]]),
    ]
}

private func edited() -> Minutes {
    var minutes = Minutes(title: "", summary: "")
    minutes.body = everything()
    return minutes
}

@Suite struct BlockTests {
    @Test func theWritersFieldsSurviveBeingADocument() {
        var minutes = writers
        minutes.body = writers.body
        var same = minutes
        same.blocks = nil
        #expect(same == writers)
        #expect(writers.body.map(\.kind) == [.heading, .paragraph, .paragraph, .heading, .bullet, .heading, .task, .heading, .subheading, .bullet, .table,
                                             .heading, .bullet])
        #expect(Minutes(title: "", summary: "").body.isEmpty)
    }

    @Test func whatTheUserWroteIsFoundInTheFields() {
        var minutes = Minutes(title: "", summary: "old")
        minutes.body = [
            .init(.paragraph, "Mở đầu"), .init(.heading, "Quyết định", part: .decisions), .init(.numbered, "Chốt", t: 9),
            .init(.task, "Việc trong quyết định"), .init(.task, ""), .init(.heading, "Hạ tầng"), .init(.paragraph, "Máy chủ"),
            .init(.subheading, "Mạng"), .init(.bullet, "Đứt cáp"), .init(.heading, "Câu hỏi", part: .questions), .init(.bullet, "Bao giờ?"),
        ]
        #expect(minutes.summary == "Mở đầu" && minutes.decisions == [.init("Chốt", t: 9)])
        #expect(minutes.actions.map(\.task) == ["Việc trong quyết định"])
        #expect(minutes.topics == [.init(title: "Hạ tầng", points: [.init("Máy chủ")]), .init(title: "Mạng", points: [.init("Đứt cáp")])])
        #expect(minutes.questions == [.init("Bao giờ?")])
    }

    @Test func savedDocumentsAreReadAgainAndOldOnesStillAre() throws {
        let minutes = edited()
        let data = try JSONEncoder().encode(minutes)
        #expect(try JSONDecoder().decode(Minutes.self, from: data) == minutes)
        // Plain text stays a string in the file.
        #expect(String(decoding: try JSONEncoder().encode(RichText("a")), as: UTF8.self) == "\"a\"")
        let old = try JSONDecoder().decode(Minutes.self, from: Data(#"{"title":"T","summary":"S","topics":[{"title":"x","points":[]}],"decisions":[],"actions":[],"questions":[]}"#.utf8))
        #expect(old.blocks == nil && old.topics[0].table == nil)
        let later = try JSONDecoder().decode([Minutes.Block].self, from: Data(#"[{"kind":"callout","text":["a",{"t":"b","s":1,"x":2}],"part":"mood","indent":99}]"#.utf8))
        #expect(later == [.init(.paragraph, RichText(runs: [.init("a"), .init("b", .bold)]), indent: 4)])
    }

    @Test func numbersStartAgainAfterAnythingElse() {
        let blocks: [Minutes.Block] = [.init(.numbered), .init(.numbered, indent: 1), .init(.numbered, indent: 1), .init(.numbered), .init(.numbered, indent: 1),
                                       .init(.paragraph), .init(.numbered)]
        #expect(Minutes.Block.numbers(blocks) == [1, 1, 2, 2, 1, 0, 1])
    }

    @Test func markdownHoldsEveryBlockAndStyle() {
        let plain = Markdown.document(meeting(), minutes: edited(), transcript: nil)
        #expect(plain.contains("""
            # Tiêu đề

            ## Mục lớn

            ### Mục nhỏ

            **đậm** *nghiêng* <u>gạch</u> ~~xoá~~ <mark>vàng</mark> [trang](https://example.com/a) (00:05)

            - chấm
                - chấm con
            1. một
            2. hai
                1. hai con
            3. ba
            - [x] việc (Lan, due thứ hai)

            > lời dẫn

            ---

            | Cột \\| một | Hai |
            | --- | --- |
            | a | **b** |
            """))
        let notion = Markdown.document(meeting(), minutes: edited(), transcript: nil, flavor: .notion)
        #expect(notion.contains("<u>gạch</u>") && notion.contains("<span color=\"yellow_bg\">vàng</span>") && notion.contains("| Cột \\| một | Hai |"))
        #expect(!notion.contains("<mark>"))
    }

    @Test func htmlTextAndNotesHoldEveryBlockAndStyle() {
        let document = MeetingDocument(meeting(), minutes: edited(), transcript: nil, notes: false)
        let html = document.html
        for wanted in ["<b>đậm</b>", "<i>nghiêng</i>", "<u>gạch</u>", "<s>xoá</s>", "background-color:#fff2a8\">vàng", "<a href=\"https://example.com/a\">trang</a>",
                       "<ul>\n<li>chấm<ul>\n<li>chấm con</li>\n</ul>\n</li>\n</ul>", "<li>một</li>\n<li>hai<ol>\n<li>hai con</li>\n</ol>\n</li>\n<li>ba</li>\n</ol>",
                       "<blockquote", "<hr>", "<th style", "<b>b</b></td>", "☑"] {
            #expect(html.contains(wanted), "\(wanted)")
        }
        let text = document.text
        for wanted in ["trang (https://example.com/a) (00:05)", "  • chấm con", "2. hai", "☑ việc — Lan, due thứ hai", "> lời dẫn", "———", "a | b"] {
            #expect(text.contains(wanted), "\(wanted)")
        }
        let notes = NotesHTML.document(meeting(), minutes: edited(), transcript: nil)
        for wanted in ["<h1>Tiêu đề</h1>", "<h3>Mục nhỏ</h3>", "<b>đậm</b>", "<ol><li>một</li><li>hai<ol><li>hai con</li></ol></li><li>ba</li></ol>",
                       "<div>☑ việc (Lan, due thứ hai)</div>", "<table><tbody><tr><td><div><b>Cột | một</b></div></td>", "(00:05)</div>"] {
            #expect(notes.contains(wanted), "\(wanted)")
        }
        // What the writer returned goes to Notes without times, as it always did.
        #expect(!NotesHTML.document(meeting(), minutes: writers, transcript: nil).contains("(01:05)"))
    }

    @Test func wordGetsValidPartsWithNumberingAndTables() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "a.docx")
        var minutes = Minutes(title: "", summary: "")
        minutes.body = everything() + [.init(.paragraph, "xen giữa"), .init(.numbered, "lại từ đầu"), .table([["x", "y"]]), .table([["z", "t"]])]
        try ExportFormat.docx.data(meeting(), minutes: minutes, transcript: nil, notes: false).write(to: file)
        func part(_ name: String) throws -> String {
            let unzip = Process(), pipe = Pipe()
            unzip.executableURL = URL(filePath: "/usr/bin/unzip")
            unzip.arguments = ["-p", file.path, name]
            unzip.standardOutput = pipe
            try unzip.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            unzip.waitUntilExit()
            #expect(unzip.terminationStatus == 0 && XMLParser(data: data).parse(), "\(name)")
            return String(decoding: data, as: UTF8.self)
        }
        let document = try part("word/document.xml"), numbering = try part("word/numbering.xml")
        let relations = try part("word/_rels/document.xml.rels")
        _ = try part("word/styles.xml")
        for wanted in ["<w:b/>", "<w:i/>", "<w:u w:val=\"single\"/>", "<w:strike/>", "<w:highlight w:val=\"yellow\"/>", "<w:hyperlink r:id=\"rId4\">",
                       "Quote", "Divider", "<w:tblHeader/>", "</w:tbl><w:p/><w:tbl>"] {
            #expect(document.contains(wanted), "\(wanted)")
        }
        #expect(relations.contains("Id=\"rId4\"") && relations.contains("https://example.com/a") && relations.contains("TargetMode=\"External\""))
        // Two numbered lists, each from one.
        #expect(numbering.components(separatedBy: "<w:startOverride").count == 3)
        #expect(document.contains("<w:numId w:val=\"2\"/>") && document.contains("<w:numId w:val=\"3\"/>"))
    }

    @Test func pdfHoldsTheTextAndBreaksLongTables() throws {
        var minutes = Minutes(title: "", summary: "")
        minutes.body = everything() + [.table([["Số", "Nội dung"]] + (1...90).map { [RichText("\($0)"), RichText("dòng thứ \($0) của bảng")] })]
        let pdf = try #require(PDFDocument(data: ExportFormat.pdf.data(meeting(), minutes: minutes, transcript: nil, notes: false, paper: .a4)))
        let pages = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string?.precomposedStringWithCanonicalMapping }
        let text = pages.joined(separator: "\n")
        #expect(pages.count > 1)
        for wanted in ["Tiêu đề", "đậm", "vàng", "chấm con", "hai con", "lời dẫn", "Cột | một", "dòng thứ 90 của bảng"] { #expect(text.contains(wanted), "\(wanted)") }
        // The header comes again on the next page.
        #expect(pages[1].contains("Nội dung"))
        #expect(pdf.page(at: 0)?.annotations.contains { $0.url?.absoluteString == "https://example.com/a" } == true)
    }

    @Test(.timeLimit(.minutes(1))) func aFirstRowHigherThanAPageIsNotBegunForEver() throws {
        var minutes = Minutes(title: "", summary: "")
        minutes.body = [.table([[RichText(String(repeating: "dài lắm ", count: 4000)), RichText("b")], [RichText("c"), RichText("hết")]])]
        let pdf = try #require(PDFDocument(data: ExportFormat.pdf.data(meeting(), minutes: minutes, transcript: nil, notes: false, paper: .a4)))
        #expect(pdf.pageCount > 3 && pdf.pageCount < 60)
        #expect(pdf.string?.contains("hết") == true)
    }

    @Test func outputsLeaveSectionsOutOfAnEditedDocument() {
        var minutes = writers
        minutes.body = writers.body + [.init(.heading, "Của tôi"), .init(.paragraph, "ghi thêm"), .init(.task, "việc cuối")]
        func picked(_ leftOut: Set<String>) -> Minutes {
            Output(kind: "folder", name: "f", leftOut: leftOut).pick(meeting(), minutes, nil).1!
        }
        let noTasks = picked(["actions"])
        #expect(!noTasks.body.contains { $0.kind == .task } && noTasks.actions.isEmpty && noTasks.body.contains { $0.text.plain == "ghi thêm" })
        let noTopics = picked(["topics", "summary"])
        #expect(noTopics.body.map(\.text.plain).filter { !$0.isEmpty } == ["Decisions", "Dời sang thứ năm", "To do", "Gửi biên bản", "Open questions", "Ai trực?", "việc cuối"])
        #expect(!Markdown.document(meeting(), minutes: noTopics, transcript: nil).contains("ghi thêm"))
    }

    @Test func aNewRunKeepsTicksMadeInTheDocument() throws {
        var old = writers.body
        old[6].done = true
        var run = MinutesRun(providerID: "p", name: "p", transcriptID: "e", seconds: 1, inputTokens: nil, outputTokens: nil, minutes: writers)
        run.minutes.body = old
        var new = run
        new.minutes = writers
        #expect(new.keepingTicks(of: run).minutes.body[6].done)
    }

    @Test func markdownFromElsewhereBecomesBlocks() {
        let blocks = Minutes.Block.markdown("""
            ## Kế hoạch
            - [x] **xong** rồi
            - chấm
              - con
            1. một
            > trích
            ---
            | a | b\\|c |
            |---|:-:|
            | 1 |
            Xem [đây](https://x.vn) và file_name_dài.
            """)
        #expect(blocks?.map(\.kind) == [.heading, .task, .bullet, .bullet, .numbered, .quote, .divider, .table, .paragraph])
        #expect(blocks?[1].done == true && blocks?[1].text.runs.first == .init("xong", .bold) && blocks?[3].indent == 1)
        #expect(blocks?[7].rows.map { $0.map(\.plain) } == [["a", "b|c"], ["1", ""]])
        #expect(blocks?[8].text.plain == "Xem đây và file_name_dài.")
        #expect(Minutes.Block.markdown("chỉ là chữ\nhai dòng, 2 * 3 = 6") == nil)
    }

    @Test func htmlFromElsewhereBecomesBlocks() {
        let blocks = Minutes.Block.html("""
            <meta charset='utf-8'><b style="font-weight:normal"><h2>Tiêu đề</h2><p>Chữ <span style="font-weight:700">đậm</span> và <a href="https://x.vn">nối</a></p>
            <ul><li><p>một</p><ol><li>con</li></ol></li><li aria-checked="true">việc</li></ul>
            <table><tr><th>Tên</th><th>Giá</th></tr><tr><td>Gói <i>A</i></td><td>10</td></tr></table></b>
            """)
        #expect(blocks.map(\.kind) == [.heading, .paragraph, .bullet, .numbered, .task, .table])
        #expect(blocks.first?.text.plain == "Tiêu đề")
        #expect(blocks[1].text.runs == [.init("Chữ "), .init("đậm", .bold), .init(" và "), .init("nối", link: "https://x.vn")])
        #expect(blocks[3].indent == 1 && blocks[4].done)
        #expect(blocks[5].rows == [["Tên", "Giá"], [RichText(runs: [.init("Gói "), .init("A", .italic)]), "10"]])
    }

    @Test func aTableOfTheWriterIsReadOrLeftOut() throws {
        func topics(_ table: String) throws -> [[String]]? {
            try MinutesWriter.parse(#"{"title":"T","summary":"S","topics":[{"title":"x","points":[],"table":\#(table)}]}"#, duration: 10).topics[0].table
        }
        #expect(try topics(#"[["Gói","Giá","Ghi chú"],["A",10],["B","20","mới"]]"#) == [["Gói", "Giá", "Ghi chú"], ["A", "10", ""], ["B", "20", "mới"]])
        for bad in [#""none""#, "[]", #"[["chỉ một dòng","x"]]"#, #"[["a"],["b"]]"#, #"[["1","2","3","4","5","6","7"],["a"]]"#, #"[[{"a":1},"b"],["c","d"]]"#] {
            #expect(try topics(bad) == nil, "\(bad)")
        }
        #expect(try topics("[[\"a\",\"b\"]" + String(repeating: ",[\"c\",\"d\"]", count: 40) + "]")?.count == 21)
    }
}
