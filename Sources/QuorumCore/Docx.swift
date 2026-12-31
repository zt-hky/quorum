import Foundation
import zlib

/// A Word file written by hand: AppKit's own writer has no heading styles and loses the table.
enum Docx {
    static func data(_ document: MeetingDocument, paper: Paper) -> Data {
        let width = Int(paper.size.width * 20), height = Int(paper.size.height * 20), margin = 1134
        let text = width - 2 * margin
        var body = "", breakNext = false
        var links: [String] = [], lists: [Int] = [], listNumber = 0
        let relationFiles = ["styles", "numbering", "footer"]

        func run(_ s: String, _ properties: String = "") -> String {
            // A line break inside a paragraph is an element of its own in Word.
            let words = s.split(separator: "\n", omittingEmptySubsequences: false)
                .map { "<w:t xml:space=\"preserve\">\(MeetingDocument.xml(String($0)))</w:t>" }.joined(separator: "<w:br/>")
            return "<w:r>\(properties.isEmpty ? "" : "<w:rPr>\(properties)</w:rPr>")\(words)</w:r>"
        }
        func runs(_ text: RichText, bold: Bool = false, size: Int? = nil) -> String {
            text.runs.map { piece in
                let style = piece.style
                // In the order the schema asks for.
                var properties = piece.link != nil ? "<w:rStyle w:val=\"Hyperlink\"/>" : ""
                if style.contains(.code) { properties += "<w:rFonts w:ascii=\"Consolas\" w:hAnsi=\"Consolas\" w:cs=\"Consolas\"/>" }
                if style.contains(.bold) || bold { properties += "<w:b/>" }
                if style.contains(.italic) { properties += "<w:i/>" }
                if style.contains(.strikethrough) { properties += "<w:strike/>" }
                if let size { properties += "<w:sz w:val=\"\(size)\"/>" }
                if style.contains(.highlight) { properties += "<w:highlight w:val=\"yellow\"/>" }
                if style.contains(.underline) { properties += "<w:u w:val=\"single\"/>" }
                if style.contains(.code) { properties += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"EEEEEE\"/>" }
                let out = run(piece.text, properties)
                guard let link = piece.link else { return out }
                links.append(link)
                return "<w:hyperlink r:id=\"rId\(relationFiles.count + links.count)\">\(out)</w:hyperlink>"
            }.joined()
        }
        func paragraph(_ runs: String, _ style: String = "", _ numbering: String = "", _ properties: String = "") {
            let properties = (style.isEmpty ? "" : "<w:pStyle w:val=\"\(style)\"/>") + (breakNext ? "<w:pageBreakBefore/>" : "") + numbering + properties
            breakNext = false
            body += "<w:p>\(properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>")\(runs)</w:p>"
        }
        func numbering(_ level: Int, _ id: Int) -> String { "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(id)\"/></w:numPr>" }
        func table(_ rows: [[String]], _ widths: [Int]) {
            // Word joins two tables that touch.
            if body.hasSuffix("</w:tbl>") { body += "<w:p/>" }
            let border = ["top", "left", "bottom", "right", "insideH", "insideV"]
                .map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:color=\"B4B4B4\"/>" }.joined()
            func row(_ cells: [String], header: Bool) -> String {
                "<w:tr><w:trPr><w:cantSplit/>\(header ? "<w:tblHeader/>" : "")</w:trPr>" + zip(cells, widths).map { cell, width in
                    "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>\(header ? "<w:shd w:val=\"clear\" w:fill=\"F0F0F0\"/>" : "")</w:tcPr>"
                        + "<w:p><w:pPr><w:pStyle w:val=\"Cell\"/></w:pPr>\(cell)</w:p></w:tc>"
                }.joined() + "</w:tr>"
            }
            body += "<w:tbl><w:tblPr><w:tblW w:w=\"\(text)\" w:type=\"dxa\"/><w:tblBorders>\(border)</w:tblBorders><w:tblLayout w:type=\"fixed\"/></w:tblPr>"
            body += "<w:tblGrid>" + widths.map { "<w:gridCol w:w=\"\($0)\"/>" }.joined() + "</w:tblGrid>"
            body += rows.enumerated().map { row($1, header: $0 == 0) }.joined()
            body += "</w:tbl>"
        }

        for block in document.blocks {
            if case .numbered(_, let number, let indent) = block {
                // Every list counts from one, so each gets a numbering of its own.
                if listNumber == 0 || number == 1 && indent == 0 {
                    listNumber = lists.count + 2
                    lists.append(listNumber)
                }
            } else if case .bullet = block {} else {
                listNumber = 0
            }
            switch block {
            case .title(let s): paragraph(run(s), "Title")
            case .details(let s): paragraph(run(s), "Subtitle")
            case .heading(let s, let large): paragraph(runs(s, size: large ? 32 : nil), "Heading1")
            case .subheading(let s): paragraph(runs(s), "Heading2")
            case .paragraph(let s, let indent): paragraph(runs(s), "", "", indent > 0 ? "<w:ind w:left=\"\(indent * 567)\"/>" : "")
            case .bullet(let s, let indent): paragraph(runs(s), "ListBullet", indent > 0 ? numbering(indent, 1) : "")
            case .numbered(let s, _, let indent): paragraph(runs(s), "ListNumber", numbering(indent, listNumber))
            case .quote(let s): paragraph(runs(s), "Quote")
            case .divider: paragraph("", "Divider")
            case .table(let rows):
                let widths = MeetingDocument.widths(rows, in: Double(text)).map(Int.init)
                table(rows.enumerated().map { i, row in row.map { runs($0, bold: i == 0) } }, widths)
            case .tasks(let tasks):
                let header = ([""] + MeetingDocument.taskColumns).map { run($0, "<w:b/>") }
                table([header] + tasks.map {
                    [run(MeetingDocument.box($0.done)), run(String(repeating: "    ", count: $0.indent)) + runs($0.task), run($0.owner), run($0.due)]
                }, [454, text - 454 - 1900 - 1600, 1900, 1600])
            case .turn(let speaker, let time, let said):
                paragraph(run(speaker, "<w:b/>") + run("  \(time)", "<w:color w:val=\"666666\"/><w:sz w:val=\"18\"/>"), "Speaker")
                paragraph(run(said))
            case .pageBreak: breakNext = true
            }
        }
        if body.hasSuffix("</w:tbl>") { body += "<w:p/>" }

        let main = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let type = "application/vnd.openxmlformats-officedocument.wordprocessingml"

        func style(_ id: String, _ name: String, paragraph: String = "", run: String = "") -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"\(id == "Normal" ? " w:default=\"1\"" : "")><w:name w:val=\"\(name)\"/>"
                + (id == "Normal" ? "" : "<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/>")
                + "<w:pPr>\(paragraph)</w:pPr><w:rPr>\(run)</w:rPr></w:style>"
        }
        func heading(_ before: Int, _ level: Int) -> String {
            "<w:keepNext/><w:spacing w:before=\"\(before)\" w:after=\"120\"/><w:outlineLvl w:val=\"\(level)\"/>"
        }
        // The font sits on the Normal style: Quick Look and TextEdit ignore the document defaults.
        let styles = head + "<w:styles xmlns:w=\"\(main)\">"
            + style("Normal", "Normal", paragraph: "<w:spacing w:after=\"120\" w:line=\"276\" w:lineRule=\"auto\"/>",
                    run: "<w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:cs=\"Arial\" w:eastAsia=\"Arial\"/><w:sz w:val=\"21\"/><w:szCs w:val=\"21\"/>")
            + style("Title", "Title", paragraph: "<w:keepNext/>", run: "<w:b/><w:sz w:val=\"36\"/>")
            + style("Subtitle", "Subtitle", run: "<w:color w:val=\"666666\"/>")
            + style("Heading1", "heading 1", paragraph: heading(320, 0), run: "<w:b/><w:sz w:val=\"28\"/>")
            + style("Heading2", "heading 2", paragraph: heading(200, 1), run: "<w:b/><w:sz w:val=\"23\"/>")
            + style("ListBullet", "List Bullet", paragraph: "<w:numPr><w:numId w:val=\"1\"/></w:numPr><w:spacing w:after=\"60\"/>")
            + style("Speaker", "Speaker", paragraph: "<w:keepNext/><w:spacing w:before=\"120\" w:after=\"0\"/>")
            + style("ListNumber", "List Number", paragraph: "<w:spacing w:after=\"60\"/>")
            + style("Quote", "Quote", paragraph: "<w:pBdr><w:left w:val=\"single\" w:sz=\"18\" w:space=\"8\" w:color=\"B4B4B4\"/></w:pBdr><w:ind w:left=\"284\"/>",
                    run: "<w:i/><w:color w:val=\"555555\"/>")
            + style("Divider", "Divider", paragraph: "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"B4B4B4\"/></w:pBdr>")
            + style("Cell", "Table Cell", paragraph: "<w:spacing w:before=\"40\" w:after=\"40\"/>")
            + "<w:style w:type=\"character\" w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:rPr><w:color w:val=\"0563C1\"/><w:u w:val=\"single\"/></w:rPr></w:style>"
            + "</w:styles>"
        func levels(_ format: String, _ label: (Int) -> String) -> String {
            (0...Minutes.Block.deepest).map { level in
                "<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(label(level))\"/>"
                    + "<w:pPr><w:ind w:left=\"\(567 * (level + 1))\" w:hanging=\"\(283)\"/></w:pPr></w:lvl>"
            }.joined()
        }
        let numberingXML = head + "<w:numbering xmlns:w=\"\(main)\">"
            + "<w:abstractNum w:abstractNumId=\"0\">\(levels("bullet") { $0 % 2 == 0 ? "•" : "◦" })</w:abstractNum>"
            + "<w:abstractNum w:abstractNumId=\"1\">\(levels("decimal") { "%\($0 + 1)." })</w:abstractNum>"
            + "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
            + lists.map { id in
                "<w:num w:numId=\"\(id)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>"
            }.joined() + "</w:numbering>"
        let footer = head + "<w:ftr xmlns:w=\"\(main)\"><w:p><w:pPr><w:jc w:val=\"center\"/></w:pPr><w:fldSimple w:instr=\" PAGE \">"
            + "<w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>"
        let content = head + "<w:document xmlns:w=\"\(main)\" xmlns:r=\"\(relations)\"><w:body>\(body)"
            + "<w:sectPr><w:footerReference w:type=\"default\" r:id=\"rId3\"/><w:pgSz w:w=\"\(width)\" w:h=\"\(height)\"/>"
            + "<w:pgMar w:top=\"\(margin)\" w:right=\"\(margin)\" w:bottom=\"\(margin)\" w:left=\"\(margin)\" w:header=\"567\" w:footer=\"567\" w:gutter=\"0\"/>"
            + "</w:sectPr></w:body></w:document>"

        let types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + "<Override PartName=\"/word/document.xml\" ContentType=\"\(type).document.main+xml\"/>"
            + relationFiles.map { "<Override PartName=\"/word/\($0).xml\" ContentType=\"\(type).\($0)+xml\"/>" }.joined() + "</Types>"
        func relationships(_ list: [(String, String)], links: [String] = []) -> String {
            head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
                + list.enumerated().map { "<Relationship Id=\"rId\($0 + 1)\" Type=\"\(relations)/\($1.0)\" Target=\"\($1.1)\"/>" }.joined()
                + links.enumerated().map {
                    "<Relationship Id=\"rId\(list.count + $0 + 1)\" Type=\"\(relations)/hyperlink\" Target=\"\(MeetingDocument.xml($1))\" TargetMode=\"External\"/>"
                }.joined()
                + "</Relationships>"
        }
        return zipped([
            ("[Content_Types].xml", types),
            ("_rels/.rels", relationships([("officeDocument", "word/document.xml")])),
            ("word/_rels/document.xml.rels", relationships(relationFiles.map { ($0, "\($0).xml") }, links: links)),
            ("word/document.xml", content), ("word/styles.xml", styles), ("word/numbering.xml", numberingXML), ("word/footer.xml", footer),
        ])
    }

    /// The little of the ZIP format a DOCX needs.
    private static func zipped(_ files: [(name: String, text: String)]) -> Data {
        var out = Data(), directory = Data()
        func le(_ value: Int, _ bytes: Int, into data: inout Data) {
            for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (8 * i))) }
        }
        for file in files {
            let plain = Data(file.text.utf8), name = Data(file.name.utf8)
            // Apple's "zlib" is the bare deflate stream ZIP wants.
            let packed = try! (plain as NSData).compressed(using: .zlib) as Data
            let crc = plain.withUnsafeBytes { Int(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))) }
            let offset = out.count
            // Version, flags (UTF-8 names), method, time, date (1 January 1980), CRC, sizes, name length, extra length.
            var common = Data()
            for (value, bytes) in [(20, 2), (0x800, 2), (8, 2), (0, 2), (0x21, 2), (crc, 4), (packed.count, 4), (plain.count, 4), (name.count, 2), (0, 2)] {
                le(value, bytes, into: &common)
            }
            le(0x04034b50, 4, into: &out)
            out += common + name + packed
            le(0x02014b50, 4, into: &directory)
            le(20, 2, into: &directory)
            directory += common
            for (value, bytes) in [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)] { le(value, bytes, into: &directory) }
            directory += name
        }
        let start = out.count
        out += directory
        le(0x06054b50, 4, into: &out)
        for (value, bytes) in [(0, 2), (0, 2), (files.count, 2), (files.count, 2), (directory.count, 4), (start, 4), (0, 2)] {
            le(value, bytes, into: &out)
        }
        return out
    }
}
