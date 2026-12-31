import Foundation
import zlib

/// A Word file written by hand: AppKit's own writer has no heading styles and loses the table.
enum Docx {
    static func data(_ document: MeetingDocument, paper: Paper) -> Data {
        let width = Int(paper.size.width * 20), height = Int(paper.size.height * 20), margin = 1134
        let text = width - 2 * margin
        var body = "", breakNext = false

        func run(_ s: String, _ properties: String = "") -> String {
            "<w:r>\(properties.isEmpty ? "" : "<w:rPr>\(properties)</w:rPr>")<w:t xml:space=\"preserve\">\(MeetingDocument.xml(s))</w:t></w:r>"
        }
        func paragraph(_ runs: String, _ style: String = "", _ properties: String = "") {
            let properties = (style.isEmpty ? "" : "<w:pStyle w:val=\"\(style)\"/>") + (breakNext ? "<w:pageBreakBefore/>" : "") + properties
            breakNext = false
            body += "<w:p>\(properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>")\(runs)</w:p>"
        }
        func table(_ tasks: [MeetingDocument.Task]) {
            let widths = [454, text - 454 - 1900 - 1600, 1900, 1600]
            let border = ["top", "left", "bottom", "right", "insideH", "insideV"]
                .map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:color=\"B4B4B4\"/>" }.joined()
            func row(_ cells: [String], header: Bool) -> String {
                "<w:tr><w:trPr><w:cantSplit/>\(header ? "<w:tblHeader/>" : "")</w:trPr>" + zip(cells, widths).map { cell, width in
                    "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/>\(header ? "<w:shd w:val=\"clear\" w:fill=\"F0F0F0\"/>" : "")</w:tcPr>"
                        + "<w:p><w:pPr><w:pStyle w:val=\"Cell\"/></w:pPr>\(run(cell, header ? "<w:b/>" : ""))</w:p></w:tc>"
                }.joined() + "</w:tr>"
            }
            body += "<w:tbl><w:tblPr><w:tblW w:w=\"\(text)\" w:type=\"dxa\"/><w:tblBorders>\(border)</w:tblBorders><w:tblLayout w:type=\"fixed\"/></w:tblPr>"
            body += "<w:tblGrid>" + widths.map { "<w:gridCol w:w=\"\($0)\"/>" }.joined() + "</w:tblGrid>"
            body += row([""] + MeetingDocument.taskColumns, header: true)
            body += tasks.map { row([MeetingDocument.box($0.done), $0.task, $0.owner, $0.due], header: false) }.joined()
            body += "</w:tbl>"
        }

        for block in document.blocks {
            switch block {
            case .title(let s): paragraph(run(s), "Title")
            case .details(let s): paragraph(run(s), "Subtitle")
            case .heading(let s): paragraph(run(s), "Heading1")
            case .subheading(let s): paragraph(run(s), "Heading2")
            case .paragraph(let s): paragraph(run(s))
            case .bullet(let s): paragraph(run(s), "ListBullet")
            case .tasks(let tasks): table(tasks)
            case .turn(let speaker, let time, let said):
                paragraph(run(speaker, "<w:b/>") + run("  \(time)", "<w:color w:val=\"666666\"/><w:sz w:val=\"18\"/>"), "Speaker")
                paragraph(run(said))
            case .pageBreak: breakNext = true
            }
        }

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
            + style("Cell", "Table Cell", paragraph: "<w:spacing w:before=\"40\" w:after=\"40\"/>")
            + "</w:styles>"
        let numbering = head + "<w:numbering xmlns:w=\"\(main)\"><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/>"
            + "<w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"•\"/><w:pPr><w:ind w:left=\"567\" w:hanging=\"283\"/></w:pPr></w:lvl></w:abstractNum>"
            + "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>"
        let footer = head + "<w:ftr xmlns:w=\"\(main)\"><w:p><w:pPr><w:jc w:val=\"center\"/></w:pPr><w:fldSimple w:instr=\" PAGE \">"
            + "<w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>"
        let content = head + "<w:document xmlns:w=\"\(main)\" xmlns:r=\"\(relations)\"><w:body>\(body)"
            + "<w:sectPr><w:footerReference w:type=\"default\" r:id=\"rId3\"/><w:pgSz w:w=\"\(width)\" w:h=\"\(height)\"/>"
            + "<w:pgMar w:top=\"\(margin)\" w:right=\"\(margin)\" w:bottom=\"\(margin)\" w:left=\"\(margin)\" w:header=\"567\" w:footer=\"567\" w:gutter=\"0\"/>"
            + "</w:sectPr></w:body></w:document>"

        let parts = ["styles", "numbering", "footer"]
        let types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + "<Override PartName=\"/word/document.xml\" ContentType=\"\(type).document.main+xml\"/>"
            + parts.map { "<Override PartName=\"/word/\($0).xml\" ContentType=\"\(type).\($0)+xml\"/>" }.joined() + "</Types>"
        func relationships(_ list: [(String, String)]) -> String {
            head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
                + list.enumerated().map { "<Relationship Id=\"rId\($0 + 1)\" Type=\"\(relations)/\($1.0)\" Target=\"\($1.1)\"/>" }.joined()
                + "</Relationships>"
        }
        return zipped([
            ("[Content_Types].xml", types),
            ("_rels/.rels", relationships([("officeDocument", "word/document.xml")])),
            ("word/_rels/document.xml.rels", relationships(parts.map { ($0, "\($0).xml") })),
            ("word/document.xml", content), ("word/styles.xml", styles), ("word/numbering.xml", numbering), ("word/footer.xml", footer),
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
