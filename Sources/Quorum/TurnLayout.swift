import AppKit
import CoreText
import QuorumCore

/// The words of one turn broken into lines. A `CTLine` cannot change, so these may be made on one thread and drawn on another.
struct TurnLines: @unchecked Sendable {
    let lines: [CTLine]
    /// Where each line starts and where the text ends, in UTF-16 units.
    private let starts: [Int]

    init(_ text: String, width: CGFloat, font: NSFont) {
        let styled = NSAttributedString(string: text, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
        let setter = CTTypesetterCreateWithAttributedString(styled)
        var lines: [CTLine] = [], starts: [Int] = [], at = 0
        while at < styled.length {
            let count = max(CTTypesetterSuggestLineBreak(setter, at, width), 1)
            lines.append(CTTypesetterCreateLine(setter, CFRange(location: at, length: count)))
            starts.append(at)
            at += count
        }
        starts.append(at)
        (self.lines, self.starts) = (lines, starts)
    }

    private func line(of index: Int) -> Int {
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle + 1] <= index { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// Where a stretch of the text stands, one rectangle per line, from the top of the text.
    func rects(_ range: Range<Int>, lineHeight: CGFloat) -> [CGRect] {
        guard !range.isEmpty, !lines.isEmpty else { return [] }
        let first = line(of: range.lowerBound), last = min(line(of: range.upperBound - 1), lines.count - 1)
        guard first <= last else { return [] }
        return (first...last).map { i in
            let from = CTLineGetOffsetForStringIndex(lines[i], max(range.lowerBound, starts[i]), nil)
            let to = range.upperBound < starts[i + 1]
                ? CTLineGetOffsetForStringIndex(lines[i], range.upperBound, nil)
                : CTLineGetTypographicBounds(lines[i], nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(lines[i])
            return CGRect(x: from, y: CGFloat(i) * lineHeight, width: max(to - from, 0), height: lineHeight)
        }
    }

    /// The UTF-16 unit under a point from the top left of the text; nil beside and below the words.
    func index(at point: CGPoint, lineHeight: CGFloat) -> Int? {
        let i = Int((point.y / lineHeight).rounded(.down))
        guard lines.indices.contains(i), point.x >= -4 else { return nil }
        guard point.x <= CTLineGetTypographicBounds(lines[i], nil, nil, nil) + 4 else { return nil }
        let caret = CTLineGetStringIndexForPosition(lines[i], CGPoint(x: max(point.x, 0), y: 0))
        return min(max(caret, starts[i]), starts[i + 1] - 1)
    }
}

/// The lines and sentences of a whole transcript at one width.
struct TranscriptLayout: Sendable {
    /// What was broken into lines; `lines` and the sentences go by its places.
    let turns: [Turn]
    let width: CGFloat
    let lines: [TurnLines]
    let lyrics: Lyrics
    /// By the text of a turn, for the next layout at this width.
    let cache: [String: TurnLines]

    static func make(_ turns: [Turn], width: CGFloat, font: NSFont, cache: [String: TurnLines]) -> TranscriptLayout {
        var lines = turns.map { cache[$0.text] }
        var sentences = [[Sentence]](repeating: [], count: turns.count)
        let few = lines.count { $0 == nil } < 24
        sentences.withUnsafeMutableBufferPointer { sentences in
            lines.withUnsafeMutableBufferPointer { lines in
                nonisolated(unsafe) let sentences = sentences, lines = lines
                func make(_ i: Int) {
                    sentences[i] = turns[i].sentences
                    if lines[i] == nil { lines[i] = TurnLines(turns[i].text, width: width, font: font) }
                }
                // A long meeting is cut and broken into lines on all cores.
                if few { turns.indices.forEach(make) } else { DispatchQueue.concurrentPerform(iterations: turns.count, execute: make) }
            }
        }
        let all = lines.map { $0! }
        return TranscriptLayout(turns: turns, width: width, lines: all, lyrics: Lyrics(sentences: sentences),
                                cache: Dictionary(zip(turns.map(\.text), all), uniquingKeysWith: { first, _ in first }))
    }
}
