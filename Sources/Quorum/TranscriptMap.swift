import AppKit
import SwiftUI

/// The whole transcript in a slim column at the edge of its page: every turn where it stands, in the colour of who spoke, with
/// the part now seen, the place of the sound, what ⌘F found and the moments marked with a star. A click or a drag goes there.
final class TranscriptMap: NSView {
    struct Bar {
        var y, height: CGFloat
        var color: NSColor
    }

    static let width: CGFloat = 32
    /// How wide the bars are, at rest and under the pointer.
    private static let slim: CGFloat = 6, wide: CGFloat = 14

    weak var pane: TranscriptPane!
    private let bars = CALayer(), marks = CALayer(), thumb = CALayer(), line = CALayer()
    private var drawn: (bars: [Bar], ticks: [CGFloat], stars: [CGFloat]) = ([], [], [])
    /// Height of the page the map stands for.
    private var length: CGFloat = 1
    private var isWide = false
    private var grab: CGFloat = 0

    /// The part of the page now seen.
    var visible: ClosedRange<CGFloat> = 0...0 { didSet { place(animated: false) } }
    /// Where the sound is, in the page.
    var position: CGFloat? { didSet { place(animated: false) } }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for layer in [bars, thumb, marks, line] {
            layer.anchorPoint = .zero
            self.layer?.addSublayer(layer)
        }
        thumb.cornerRadius = 5
        thumb.borderWidth = 1
        line.cornerRadius = 1
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder _: NSCoder) { fatalError() }

    func show(bars new: [Bar], ticks: [CGFloat], stars: [CGFloat], length: CGFloat) {
        drawn = (new, ticks, stars)
        self.length = max(length, 1)
        render()
        place(animated: false)
    }

    override func layout() {
        super.layout()
        render()
        place(animated: false)
    }

    private var scale: CGFloat { bounds.height / length }
    private var barWidth: CGFloat { isWide ? Self.wide : Self.slim }

    /// The bars and the marks as two pictures, drawn when the page changes and only moved after that.
    private func render() {
        let height = bounds.height, pixels = window?.backingScaleFactor ?? 2
        guard height > 0 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            bars.contents = picture(width: Self.wide, height: height, pixels: pixels) { [self] in
                for bar in legible(drawn.bars) {
                    // Turns that are next to nothing on the map still show, and touch rather than part.
                    let full = bar.height * scale, gap: CGFloat = full > 4 ? 1 : 0
                    let rect = CGRect(x: 0, y: bar.y * scale, width: Self.wide, height: max(full - gap, 1))
                    bar.color.withAlphaComponent(0.75).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: min(2.5, rect.height / 2), yRadius: min(2.5, rect.height / 2)).fill()
                }
            }
            marks.contents = picture(width: Self.width, height: height, pixels: pixels) { [self] in
                NSColor(Ink.theirs).setFill()
                for tick in drawn.ticks { CGRect(x: Self.width - Self.wide - 4, y: tick * scale - 0.75, width: Self.wide + 4, height: 1.5).fill() }
                let look = NSImage.SymbolConfiguration(pointSize: 7, weight: .bold).applying(.init(paletteColors: [NSColor(Ink.theirs)]))
                let star = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?.withSymbolConfiguration(look)
                for mark in drawn.stars {
                    guard let star else { break }
                    let y = min(max(mark * scale - star.size.height / 2, 0), height - star.size.height)
                    star.draw(in: CGRect(x: Self.width - Self.wide - 4 - star.size.width, y: y, width: star.size.width, height: star.size.height),
                              from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            thumb.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            thumb.borderColor = NSColor.labelColor.withAlphaComponent(0.4).cgColor
            line.backgroundColor = NSColor.labelColor.cgColor
        }
    }

    /// Turns too many to tell apart are drawn as short stretches, each in the colour heard most in it.
    private func legible(_ bars: [Bar]) -> [Bar] {
        let slot = 4 / scale
        guard CGFloat(bars.count) * slot > length else { return bars }
        var out: [Bar] = [], i = 0, from: CGFloat = bars.first?.y ?? 0
        while i < bars.count {
            var heard: [(color: NSColor, height: CGFloat)] = []
            let end = from + slot
            while i < bars.count {
                let part = min(bars[i].y + bars[i].height, end) - max(bars[i].y, from)
                if let n = heard.firstIndex(where: { $0.color === bars[i].color }) { heard[n].height += part }
                else { heard.append((bars[i].color, part)) }
                // A turn that goes on is counted in the next stretch too.
                if bars[i].y + bars[i].height > end { break }
                i += 1
            }
            guard let most = heard.max(by: { $0.height < $1.height }) else { break }
            if let last = out.last, last.color === most.color { out[out.count - 1].height = end - last.y }
            else { out.append(Bar(y: from, height: slot, color: most.color)) }
            from = end
        }
        return out
    }

    private func picture(width: CGFloat, height: CGFloat, pixels: CGFloat, _ draw: () -> Void) -> CGImage? {
        guard let context = CGContext(data: nil, width: Int(width * pixels), height: Int(height * pixels), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: pixels, y: -pixels)
        context.translateBy(x: 0, y: -height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private func place(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Motion.isReduced)
        CATransaction.setAnimationDuration(0.18)
        let width = barWidth, x = bounds.width - width, height = bounds.height
        bars.frame = CGRect(x: x, y: 0, width: width, height: height)
        marks.frame = CGRect(x: isWide ? 0 : Self.wide - Self.slim, y: 0, width: Self.width, height: height)
        let top = visible.lowerBound * scale
        thumb.frame = CGRect(x: x - 2, y: top, width: width + 4, height: max((visible.upperBound - visible.lowerBound) * scale, 14))
        line.isHidden = position == nil
        if let position { line.frame = CGRect(x: x - 3, y: min(max(position * scale - 1, 0), height - 2), width: width + 6, height: 2) }
        CATransaction.commit()
    }

    private func widen(_ wide: Bool) {
        guard wide != isWide else { return }
        isWide = wide
        place(animated: true)
    }

    // MARK: Pointer

    private func point(_ event: NSEvent) -> CGFloat { min(max(convert(event.locationInWindow, from: nil).y, 0), bounds.height) }

    private func hover(_ event: NSEvent) {
        widen(true)
        let y = point(event)
        pane.hoverMap(y / scale, at: y)
    }

    override func mouseEntered(with event: NSEvent) { hover(event) }
    override func mouseMoved(with event: NSEvent) { hover(event) }

    override func mouseExited(with _: NSEvent) {
        widen(false)
        pane.hoverMap(nil, at: 0)
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let y = point(event) / scale, middle = (visible.lowerBound + visible.upperBound) / 2
        // The thumb is taken where it was touched; anywhere else it jumps under the pointer.
        grab = visible.contains(y) ? y - middle : 0
        pane.scroll(toMiddle: y - grab)
    }

    override func mouseDragged(with event: NSEvent) {
        pane.scroll(toMiddle: point(event) / scale - grab)
        hover(event)
    }

    override func scrollWheel(with event: NSEvent) { pane.scroll.scrollWheel(with: event) }
}
