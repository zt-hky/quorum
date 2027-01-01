import CoreText
import Foundation

/// Pages drawn with Core Text, which needs no window and lets the breaks be chosen: a heading stays with what follows it, a
/// table row is cut only when no page holds it, and the table's header comes again on the next page.
struct Pdf {
    private let context: CGContext
    private let size: CGSize
    private let margin: CGFloat = 56
    private var y: CGFloat = 0
    private var page = 0
    private var width: CGFloat { size.width - 2 * margin }
    /// Room left on this page.
    private var room: CGFloat { y - margin }
    private var atTop: Bool { y == size.height - margin }

    static func data(_ document: MeetingDocument, paper: Paper) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: paper.size)
        let info = [kCGPDFContextTitle: document.title, kCGPDFContextCreator: "Quorum"] as CFDictionary
        var pdf = Pdf(context: CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, info)!, size: paper.size)
        pdf.newPage()
        for block in document.blocks { pdf.draw(block) }
        pdf.endPage()
        pdf.context.closePDF()
        return data as Data
    }

    private init(context: CGContext, size: CGSize) {
        self.context = context
        self.size = size
    }

    private mutating func draw(_ block: MeetingDocument.Block) {
        switch block {
        case .title(let s): flow(Self.text(s, 18, bold: true), keep: 40)
        case .details(let s): flow(Self.text(s, 10, gray: 0.4), before: 4)
        case .heading(let s, let large): flow(Self.text(s, large ? 16 : 14, bold: true), before: 18, keep: 56)
        case .subheading(let s): flow(Self.text(s, 11.5, bold: true), before: 10, keep: 40)
        case .paragraph(let s, let indent): flow(Self.text(s, 10.5), before: 6, indent: CGFloat(indent) * 14)
        case .bullet(let s, let indent): flow(Self.text(s, 10.5), before: 4, indent: CGFloat(indent + 1) * 14, marker: Self.text(indent % 2 == 0 ? "•" : "◦", 10.5))
        case .numbered(let s, let number, let indent): flow(Self.text(s, 10.5), before: 4, indent: CGFloat(indent + 1) * 16, marker: Self.text("\(number).", 10.5))
        case .quote(let s): flow(Self.text(s, 10.5, gray: 0.35), before: 8, indent: 14, bar: true)
        case .divider:
            if room < 24 { newPage() }
            y -= 12
            context.setStrokeColor(gray: 0.75, alpha: 1)
            context.stroke(CGRect(x: margin, y: y, width: width, height: 0), width: 0.75)
            y -= 4
        case .table(let rows):
            let widths = MeetingDocument.widths(rows, in: Double(width)).map { CGFloat($0) }
            let cells = rows.enumerated().map { i, row in row.map { Self.text($0, 10, bold: i == 0) } }
            table(header: cells.first ?? [], rows: Array(cells.dropFirst()), widths: widths)
        case .tasks(let tasks):
            table(header: ([""] + MeetingDocument.taskColumns).map { Self.text($0, 10, bold: true) },
                  rows: tasks.map { task in
                      [Self.text(MeetingDocument.box(task.done), 10), Self.text(RichText(String(repeating: "    ", count: task.indent)) + task.task, 10),
                       Self.text(task.owner, 10), Self.text(task.due, 10)]
                  }, widths: [24, width - 24 - 105 - 90, 105, 90])
        case .turn(let speaker, let time, let said):
            let all = NSMutableAttributedString(attributedString: Self.text(speaker, 10.5, bold: true))
            all.append(Self.text("  \(time)\n", 9, gray: 0.4))
            all.append(Self.text(said, 10.5))
            // Never only the name at the foot of a page.
            flow(all, before: 9, keep: 44)
        case .pageBreak:
            if !atTop { newPage() }
        }
    }

    private mutating func newPage() {
        if page > 0 { endPage() }
        page += 1
        context.beginPDFPage(nil)
        y = size.height - margin
    }

    private func endPage() {
        let number = CTLineCreateWithAttributedString(Self.text("\(page)", 9, gray: 0.5))
        context.textPosition = CGPoint(x: (size.width - CTLineGetTypographicBounds(number, nil, nil, nil)) / 2, y: margin / 2)
        CTLineDraw(number, context)
        context.endPDFPage()
    }

    /// What Core Text does not draw by itself, drawn around its lines by `put`.
    private static let marked = NSAttributedString.Key("quorumMarked"), shaded = NSAttributedString.Key("quorumShaded"), struck = NSAttributedString.Key("quorumStruck"),
                       linked = NSAttributedString.Key("quorumLinked")

    private static func text(_ s: String, _ size: CGFloat, bold: Bool = false, gray: CGFloat = 0.1) -> NSAttributedString {
        text(RichText(s), size, bold: bold, gray: gray)
    }

    private static func text(_ s: RichText, _ size: CGFloat, bold: Bool = false, gray: CGFloat = 0.1) -> NSAttributedString {
        var spacing: CGFloat = 2
        let style = withUnsafeBytes(of: &spacing) {
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: $0.count, value: $0.baseAddress!)], 1)
        }
        let out = NSMutableAttributedString()
        for run in s.runs {
            let bold = bold || run.style.contains(.bold), italic = run.style.contains(.italic)
            let code = run.style.contains(.code)
            let font = code ? bold ? italic ? "Menlo-BoldItalic" : "Menlo-Bold" : italic ? "Menlo-Italic" : "Menlo-Regular"
                : bold ? italic ? "Arial-BoldItalicMT" : "Arial-BoldMT" : italic ? "Arial-ItalicMT" : "ArialMT"
            let color = run.link == nil ? CGColor(gray: gray, alpha: 1) : CGColor(srgbRed: 0.02, green: 0.39, blue: 0.76, alpha: 1)
            var attributes: [NSAttributedString.Key: Any] = [
                // Menlo is wider and taller than the words around it.
                .init(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, code ? size * 0.9 : size, nil),
                .init(kCTForegroundColorAttributeName as String): color,
                .init(kCTParagraphStyleAttributeName as String): style,
            ]
            if run.style.contains(.underline) || run.link != nil { attributes[.init(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.single.rawValue }
            if code { attributes[shaded] = true }
            if run.style.contains(.highlight) { attributes[marked] = true }
            if run.style.contains(.strikethrough) { attributes[struck] = size * 0.28 }
            if let link = run.link { attributes[linked] = link }
            out.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return out
    }

    private static func height(_ setter: CTFramesetter, from: Int = 0, width: CGFloat, room: CGFloat = .greatestFiniteMagnitude) -> (height: CGFloat, fits: Int) {
        var fits = CFRange()
        let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: from, length: 0), nil, CGSize(width: width, height: room), &fits)
        return (ceil(size.height), fits.length)
    }

    private func put(_ setter: CTFramesetter, from: Int, length: Int, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
        // A point of slack below, or Core Text drops the last line over a rounding error.
        let path = CGPath(rect: CGRect(x: x, y: top - height - 1, width: width, height: height + 1), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: from, length: length), path, nil)
        var strikes: [CGRect] = []
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        for (line, origin) in zip(lines, origins) {
            let baseline = CGPoint(x: x + origin.x, y: top - height - 1 + origin.y)
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let isMarked = attributes[Self.marked.rawValue] != nil, strike = attributes[Self.struck.rawValue] as? CGFloat
                let link = attributes[Self.linked.rawValue] as? String, isCode = attributes[Self.shaded.rawValue] != nil
                guard isMarked || isCode || strike != nil || link != nil else { continue }
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let advance = CTRunGetTypographicBounds(run, CFRange(), &ascent, &descent, nil)
                let box = CGRect(x: baseline.x + CTLineGetOffsetForStringIndex(line, CTRunGetStringRange(run).location, nil),
                                 y: baseline.y - descent, width: advance, height: ascent + descent)
                if isCode, !isMarked {
                    context.setFillColor(gray: 0.93, alpha: 1)
                    context.fill(box)
                }
                if isMarked {
                    context.setFillColor(red: 1, green: 0.95, blue: 0.62, alpha: 1)
                    context.fill(box)
                }
                if let strike { strikes.append(CGRect(x: box.minX, y: baseline.y + strike, width: box.width, height: 0)) }
                if let link, let url = URL(string: link) { context.setURL(url as CFURL, for: box) }
            }
        }
        // Text is drawn in the fill colour of what set it, which marking changed.
        context.setFillColor(gray: 0.1, alpha: 1)
        CTFrameDraw(frame, context)
        context.setStrokeColor(gray: 0.2, alpha: 1)
        for line in strikes { context.stroke(line, width: 0.6) }
    }

    /// Lays out text, over as many pages as it needs. With `keep`, a new page is started when less room than that is left
    /// for text which does not fit whole.
    private mutating func flow(_ text: NSAttributedString, before: CGFloat = 0, indent: CGFloat = 0, keep: CGFloat = 0, marker: NSAttributedString? = nil,
                               bar: Bool = false) {
        guard text.length > 0 else { return }
        let setter = CTFramesetterCreateWithAttributedString(text), width = width - indent
        if !atTop { y -= before }
        if !atTop, room < keep, Self.height(setter, width: width).height + 24 > room { newPage() }
        var from = 0
        while from < text.length {
            let (height, fits) = Self.height(setter, from: from, width: width, room: max(room, 0))
            if fits == 0 {
                if atTop { return }
                newPage()
                continue
            }
            if let marker, from == 0 {
                let setter = CTFramesetterCreateWithAttributedString(marker)
                put(setter, from: 0, length: marker.length, x: margin + indent - 11, top: y, width: 14, height: Self.height(setter, width: 14).height)
            }
            put(setter, from: from, length: fits, x: margin + indent, top: y, width: width, height: height)
            if bar {
                context.setFillColor(gray: 0.75, alpha: 1)
                context.fill(CGRect(x: margin + 3, y: y - height, width: 2.5, height: height))
            }
            from += fits
            y -= height
            if from < text.length { newPage() }
        }
    }

    private mutating func table(header titles: [NSAttributedString], rows: [[NSAttributedString]], widths: [CGFloat]) {
        let pad: CGFloat = 5
        func cells(_ values: [NSAttributedString]) -> (setters: [(CTFramesetter, Int, CGFloat)], height: CGFloat) {
            let setters = zip(values, widths).map { text, width in
                let setter = CTFramesetterCreateWithAttributedString(text)
                return (setter, text.length, Self.height(setter, width: width - 2 * pad).height)
            }
            return (setters, max(setters.map(\.2).max() ?? 0, 12) + 2 * pad)
        }
        let header = cells(titles)
        /// A row that no page holds goes on under the header on the next one.
        func draw(_ row: (setters: [(CTFramesetter, Int, CGFloat)], height: CGFloat), isHeader: Bool) {
            var drawn = row.setters.map { _ in 0 }
            while true {
                let space = room - 2 * pad
                let parts = row.setters.indices.map { i -> (height: CGFloat, fits: Int) in
                    let (setter, length, height) = row.setters[i]
                    if drawn[i] == 0, height <= space { return (height, length) }
                    return drawn[i] < length ? Self.height(setter, from: drawn[i], width: widths[i] - 2 * pad, room: space) : (0, 0)
                }
                let height = min((parts.map(\.height).max() ?? 0) + 2 * pad, room)
                var x = margin
                for (i, width) in widths.enumerated() {
                    let box = CGRect(x: x, y: y - height, width: width, height: height)
                    if isHeader {
                        context.setFillColor(gray: 0.94, alpha: 1)
                        context.fill(box)
                    }
                    context.setStrokeColor(gray: 0.7, alpha: 1)
                    context.stroke(box, width: 0.5)
                    // A length of zero would mean all the rest.
                    if parts[i].fits > 0 {
                        put(row.setters[i].0, from: drawn[i], length: parts[i].fits, x: x + pad, top: y - pad, width: width - 2 * pad, height: parts[i].height)
                    }
                    drawn[i] += parts[i].fits
                    x += width
                }
                y -= height
                if parts.allSatisfy({ $0.fits == 0 }) || drawn.indices.allSatisfy({ drawn[$0] >= row.setters[$0].1 }) { return }
                newPage()
                // One that is higher than a page goes on, and does not begin again.
                if !isHeader { draw(header, isHeader: true) }
            }
        }
        y -= 8
        if rows.isEmpty {
            if header.height > room, !atTop { newPage() }
            draw(header, isHeader: true)
        }
        for (i, values) in rows.enumerated() {
            let row = cells(values)
            let needed = row.height + (i == 0 ? header.height : 0)
            if needed > room, !atTop {
                newPage()
                draw(header, isHeader: true)
            } else if i == 0 {
                draw(header, isHeader: true)
            }
            draw(row, isHeader: false)
        }
    }
}
