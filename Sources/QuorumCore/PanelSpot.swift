import CoreGraphics
import Foundation

/// Where the panel sits on a screen: the nearest corner and the distance from it. The card so grows away from its corner, and the
/// place still makes sense after the resolution changes. Coordinates are those of AppKit, with y going up.
public struct PanelSpot: Codable, Equatable, Sendable {
    public var right = true
    public var bottom = false
    public var dx = 0.0
    /// By default below the toolbars of browsers and Teams, and far above the buttons at the bottom of Meet and Zoom.
    public var dy = 100.0

    public init() {}

    public static let margin = 12.0
    /// Closer than this to an edge, the card jumps to it.
    static let magnet = 44.0

    /// The spot for a card the user let go at `frame`.
    public init(_ frame: CGRect, in area: CGRect) {
        right = frame.midX > area.midX
        bottom = frame.midY < area.midY
        func snap(_ distance: Double) -> Double { distance - Self.margin < Self.magnet ? 0 : distance - Self.margin }
        dx = snap(right ? area.maxX - frame.maxX : frame.minX - area.minX)
        dy = snap(bottom ? frame.minY - area.minY : area.maxY - frame.maxY)
    }

    /// The card, always inside `area`.
    public func frame(_ size: CGSize, in area: CGRect) -> CGRect {
        let x = right ? area.maxX - Self.margin - dx - size.width : area.minX + Self.margin + dx
        return CGRect(x: min(max(x, area.minX + Self.margin), max(area.maxX - Self.margin - size.width, area.minX + Self.margin)),
                      y: y(size.height, in: area), width: size.width, height: size.height)
    }

    /// The tab of a hidden panel: flush with the left or right edge, at the height of the card.
    public func tab(_ size: CGSize, in area: CGRect) -> CGRect {
        CGRect(x: right ? area.maxX - size.width : area.minX, y: y(size.height, in: area), width: size.width, height: size.height)
    }

    private func y(_ height: Double, in area: CGRect) -> Double {
        let y = bottom ? area.minY + Self.margin + dy : area.maxY - Self.margin - dy - height
        // A card taller than the screen keeps its top, where the stop button is.
        return min(max(y, area.minY + Self.margin), area.maxY - Self.margin - height)
    }

    public enum Edge: Sendable { case left, right }

    /// The edge a dragged card is tucked into, if any. An edge that leads to another screen lets the card pass.
    public static func tuck(_ frame: CGRect, pointer: CGPoint, on screen: CGRect, others: [CGRect]) -> Edge? {
        func leads(to x: Double) -> Bool { others.contains { $0.minX <= x && x < $0.maxX && $0.minY <= pointer.y && pointer.y < $0.maxY } }
        if pointer.x > screen.maxX - 10 || frame.maxX - screen.maxX > frame.width * 0.35 { return leads(to: screen.maxX + 1) ? nil : .right }
        if pointer.x < screen.minX + 10 || screen.minX - frame.minX > frame.width * 0.35 { return leads(to: screen.minX - 1) ? nil : .left }
        return nil
    }
}
