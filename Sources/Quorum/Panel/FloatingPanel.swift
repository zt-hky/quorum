import AppKit
import QuorumCore
import SwiftUI

/// On macOS 14 a click in a window that is not active reaches SwiftUI only this way; later, `takesFirstClick` does it.
private final class PanelHost: NSHostingView<PanelRoot> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if #available(macOS 15, *) { super.acceptsFirstMouse(for: event) } else { true }
    }
}

/// The window of the floating panel, above every app and full-screen call. It never takes the focus away from the call.
///
/// At rest the window is just as large as the card and a margin for its shadow, so everything around it can be clicked. While the
/// card changes, the clear window is larger, and the card grows smoothly from its corner inside it.
@MainActor
final class FloatingPanel: NSPanel {
    static let shadow = 16.0
    private static let room = CGSize(width: 380 + 2 * shadow, height: 760)
    private let model: AppModel
    private var panel: PanelModel { model.panel }
    private var cardSize = CGSize(width: 240, height: 44)
    /// The screen the card was put on. When it is unplugged the card moves to another one, and back when it returns.
    private var home: String?
    private var spots = UserDefaults.quorum.data(forKey: "panelSpots").flatMap { try? JSONDecoder().decode([String: PanelSpot].self, from: $0) } ?? [:]
    private var settling: Task<Void, Never>?
    private var drag: (pointer: CGPoint, origin: CGPoint)?
    /// The user asked for the panel with the keyboard.
    private var isInvited = false

    init(model: AppModel) {
        self.model = model
        super.init(contentRect: .init(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Quorum"
        let host = PanelHost(rootView: PanelRoot(model: model, panel: model.panel))
        host.sizingOptions = []
        contentView = host
        panel.shapeChanged = { [weak self] in self?.shapeChanged() }
        panel.measured = { [weak self] in self?.measured($0) }
        panel.dragged = { [weak self] in $1 ? self?.dragEnded() : self?.dragMoved($0) }
        panel.takeKeyboard = { [weak self] in self?.takeKeyboard() }
        panel.hasAttention = { [weak self] in
            guard let self, isVisible else { return false }
            return isKeyWindow || drag != nil || card.contains(panel.pointer())
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
        followSharing()
        // A link that started the app may have asked already.
        if panel.shape.face != nil { shapeChanged() }
    }

    // The note field and people without a mouse need the keyboard; every other click leaves it where it is.
    override var canBecomeKey: Bool { isInvited || panel.shape.face == .recording && panel.shape.form == .open }
    override func constrainFrameRect(_ frame: NSRect, to _: NSScreen?) -> NSRect { frame }

    override func cancelOperation(_: Any?) {
        panel.stepBack()
        giveKeyboardBack()
    }

    override func resignKey() {
        super.resignKey()
        isInvited = false
    }

    private func takeKeyboard() {
        isInvited = true
        makeKeyAndOrderFront(nil)
    }

    /// Only a window that leaves gives the keyboard back to the app the user works in.
    private func giveKeyboardBack() {
        isInvited = false
        guard isKeyWindow else { return }
        orderOut(nil)
        if panel.shape.face != nil { orderFrontRegardless() }
    }

    private func followSharing() {
        sharingType = withObservationTracking { model.settings.hidePanelFromSharing } onChange: { [weak self] in
            Task { @MainActor in self?.followSharing() }
        } ? .none : .readOnly
    }

    // MARK: Place

    private static func id(_ screen: NSScreen) -> String {
        let number = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        return CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "\(number)"
    }

    private var currentScreen: NSScreen? { NSScreen.screens.first { Self.id($0) == home } ?? NSScreen.main ?? NSScreen.screens.first }

    /// Where the card belongs, without the margin around it.
    var card: CGRect {
        guard let area = currentScreen?.visibleFrame else { return .zero }
        return panel.shape.face == .recording && panel.shape.form == .tab ? panel.spot.tab(cardSize, in: area) : panel.spot.frame(cardSize, in: area)
    }

    private func shapeChanged() {
        settling?.cancel()
        guard panel.shape.face != nil else {
            settling = Task {
                // Leaves after the card has faded away.
                try? await Task.sleep(for: .seconds(0.35))
                if !Task.isCancelled { orderOut(nil) }
            }
            return
        }
        if !isVisible {
            // A new card comes where the user is working; a recording stays on its screen.
            if panel.state.face != .recording || home == nil { home = NSScreen.main.map(Self.id) }
        }
        if isKeyWindow, !canBecomeKey { giveKeyboardBack() }
        stretch()
        if !isVisible { orderFrontRegardless() }
    }

    private func measured(_ size: CGSize) {
        // Whole points, as windows have them.
        let size = CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        guard size != cardSize else { return }
        cardSize = size
        if drag == nil, panel.shape.face != nil { stretch() }
    }

    /// Makes room for the card to change in, without moving its corner.
    private func stretch() {
        useSpot()
        let card = card, w = max(Self.room.width, card.width), h = max(Self.room.height, card.height)
        move(CGRect(x: panel.spot.right ? card.maxX - w : card.minX, y: panel.spot.bottom ? card.minY : card.maxY - h, width: w, height: h))
        settle(after: 0.5)
    }

    private func settle(after seconds: Double) {
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { settle() }
        }
    }

    private func settle() {
        // A drag whose card changed under the pointer never hears of its end.
        if drag != nil, NSEvent.pressedMouseButtons == 0 {
            drag = nil
            panel.isDragging = false
            panel.isTucking = false
        }
        guard drag == nil, panel.shape.face != nil else { return }
        useSpot()
        move(card)
    }

    private func useSpot() {
        guard let screen = currentScreen else { return }
        let spot = spots[Self.id(screen)] ?? PanelSpot()
        if spot != panel.spot { panel.spot = spot }
    }

    private func move(_ card: CGRect) {
        let new = card.insetBy(dx: -Self.shadow, dy: -Self.shadow)
        if new != frame { setFrame(new, display: true) }
    }

    // MARK: Drag

    private var others: [CGRect] { NSScreen.screens.filter { $0 != currentScreen }.map(\.frame) }

    private func dragMoved(_ way: CGSize) {
        let now = panel.pointer()
        if drag == nil {
            settling?.cancel()
            settle()
            drag = (.init(x: now.x - way.width, y: now.y + way.height), frame.origin)
        }
        guard let drag else { return }
        setFrameOrigin(.init(x: drag.origin.x + now.x - drag.pointer.x, y: drag.origin.y + now.y - drag.pointer.y))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(now) }), Self.id(screen) != home { home = Self.id(screen) }
        let tucks = tuckEdge != nil
        if tucks != panel.isTucking { panel.isTucking = tucks }
    }

    private var tuckEdge: PanelSpot.Edge? {
        guard let screen = currentScreen else { return nil }
        return PanelSpot.tuck(frame.insetBy(dx: Self.shadow, dy: Self.shadow), pointer: panel.pointer(), on: screen.frame, others: others)
    }

    private func dragEnded() {
        guard drag != nil, let screen = currentScreen else { return }
        let edge = tuckEdge, now = frame.insetBy(dx: Self.shadow, dy: Self.shadow)
        drag = nil
        panel.isTucking = false
        var spot = PanelSpot(now, in: screen.visibleFrame)
        if let edge {
            spot.right = edge == .right
            spot.dx = 0
        }
        spots[Self.id(screen)] = spot
        UserDefaults.quorum.set(try? JSONEncoder().encode(spots), forKey: "panelSpots")
        panel.spot = spot
        let form = panel.state.form
        if edge != nil, form != .tab { panel.send(.hide(.tab)) } else if edge == nil, form == .tab { panel.send(.show) }
        guard panel.state.form == form, panel.shape.face != nil else { return }
        // Slides into place, unless macOS is told to keep still.
        let target = card.insetBy(dx: -Self.shadow, dy: -Self.shadow)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return setFrame(target, display: true) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(target, display: true)
        }
        settle(after: 0.3)
    }
}
