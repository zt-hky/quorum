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
        case .heading(let s): flow(Self.text(s, 14, bold: true), before: 18, keep: 56)
        case .subheading(let s): flow(Self.text(s, 11.5, bold: true), before: 10, keep: 40)
        case .paragraph(let s): flow(Self.text(s, 10.5), before: 6)
        case .bullet(let s): flow(Self.text(s, 10.5), before: 4, indent: 14, marker: Self.text("•", 10.5))
        case .tasks(let tasks): table(tasks)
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

    private static func text(_ s: String, _ size: CGFloat, bold: Bool = false, gray: CGFloat = 0.1) -> NSAttributedString {
        var spacing: CGFloat = 2
        let style = withUnsafeBytes(of: &spacing) {
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .lineSpacingAdjustment, valueSize: $0.count, value: $0.baseAddress!)], 1)
        }
        return NSAttributedString(string: s, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName((bold ? "Arial-BoldMT" : "ArialMT") as CFString, size, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
            .init(kCTParagraphStyleAttributeName as String): style,
        ])
    }

    private static func height(_ setter: CTFramesetter, from: Int = 0, width: CGFloat, room: CGFloat = .greatestFiniteMagnitude) -> (height: CGFloat, fits: Int) {
        var fits = CFRange()
        let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: from, length: 0), nil, CGSize(width: width, height: room), &fits)
        return (ceil(size.height), fits.length)
    }

    private func put(_ setter: CTFramesetter, from: Int, length: Int, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
        // A point of slack below, or Core Text drops the last line over a rounding error.
        let path = CGPath(rect: CGRect(x: x, y: top - height - 1, width: width, height: height + 1), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(location: from, length: length), path, nil), context)
    }

    /// Lays out text, over as many pages as it needs. With `keep`, a new page is started when less room than that is left
    /// for text which does not fit whole.
    private mutating func flow(_ text: NSAttributedString, before: CGFloat = 0, indent: CGFloat = 0, keep: CGFloat = 0, marker: NSAttributedString? = nil) {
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
                put(setter, from: 0, length: marker.length, x: margin + 3, top: y, width: indent, height: Self.height(setter, width: indent).height)
            }
            put(setter, from: from, length: fits, x: margin + indent, top: y, width: width, height: height)
            from += fits
            y -= height
            if from < text.length { newPage() }
        }
    }

    private mutating func table(_ tasks: [MeetingDocument.Task]) {
        let widths = [24, width - 24 - 105 - 90, 105, 90], pad: CGFloat = 5
        func cells(_ values: [String], bold: Bool) -> (setters: [(CTFramesetter, Int, CGFloat)], height: CGFloat) {
            let setters = zip(values, widths).map { value, width in
                let text = Self.text(value, 10, bold: bold), setter = CTFramesetterCreateWithAttributedString(text)
                return (setter, text.length, Self.height(setter, width: width - 2 * pad).height)
            }
            return (setters, (setters.map(\.2).max() ?? 0) + 2 * pad)
        }
        let header = cells([""] + MeetingDocument.taskColumns, bold: true)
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
                draw(header, isHeader: true)
            }
        }
        y -= 8
        for (i, task) in tasks.enumerated() {
            let row = cells([MeetingDocument.box(task.done), task.task, task.owner, task.due], bold: false)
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
