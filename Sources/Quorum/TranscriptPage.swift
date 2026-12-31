import AppKit
import QuorumCore
import SwiftUI

/// What the transcript page shows, as SwiftUI hands it over.
struct TranscriptContent {
    let cast: Cast
    let transcript: Transcript
    let found: [Found]
    let current: Found?
    /// Height of what lies over the top and the bottom of the page: the buttons of the window and the player.
    let inset, bottom: CGFloat
    let header: AnyView
    let lesson: (turn: Int, view: AnyView)?
    let save: (Transcript) -> Void
    let edit: (Int, String) -> Void
    let split: (Int, String, Int) -> Void
}

struct TranscriptPage: NSViewRepresentable {
    let content: TranscriptContent

    func makeNSView(context _: Context) -> TranscriptPane { TranscriptPane() }
    func updateNSView(_ pane: TranscriptPane, context _: Context) { pane.show(content) }
    static func dismantleNSView(_ pane: TranscriptPane, coordinator _: ()) { pane.publish(nil) }
}

/// Fades the page towards the top and the bottom, where it goes under the buttons of the window and the player.
private final class Veil: NSView {
    private let gradient = CAGradientLayer()
    /// Distances from the top where the page is gone and where it is whole again, and the same from the bottom.
    var edges: (gone: CGFloat, whole: CGFloat, fading: CGFloat, end: CGFloat) = (0, 0, 0, 0) {
        didSet { if edges != oldValue { place() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        gradient.colors = [NSColor.clear, .clear, .black, .black, .clear].map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0.5, y: 1)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        layer?.mask = gradient
    }

    required init?(coder _: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        let height = max(bounds.height, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.locations = [0, edges.gone / height, edges.whole / height, 1 - edges.fading / height, 1 - edges.end / height].map { NSNumber(value: Double($0)) }
        CATransaction.commit()
    }
}

/// The page: the turns in a scroll view, the map of them at its edge and the way back to the sound. It follows the sound until
/// the user scrolls somewhere else.
final class TranscriptPane: NSView {
    struct Row { var y, height: CGFloat }

    let scroll = NSScrollView()
    let turnsView = TurnsView()
    let map = TranscriptMap()
    private let veil = Veil()
    private let header = NSHostingView(rootView: AnyView(EmptyView()))
    let back = NSHostingView(rootView: AnyView(EmptyView()))
    private let bubble = NSHostingView(rootView: AnyView(EmptyView()))
    private var headerHeight: CGFloat = 0

    private(set) var content: TranscriptContent?
    private(set) var layout_: TranscriptLayout?
    private(set) var rows: [Row] = []
    private var laidSize = CGSize.zero
    private var isBreakingLines = false

    /// The sentence being heard.
    private(set) var now: Lyrics.Place?
    /// How much each sentence is lit, 0...1: the one being heard comes up while the one before goes down.
    private(set) var lit: [Lyrics.Place: CGFloat] = [:]
    /// How far the other words are stepped back, which they are while the sound plays.
    private(set) var dim: CGFloat = 0
    private(set) var isFollowing = true
    private var isPlaying = false
    private var seeks = 0
    private var seeksAtOpen = 0
    private var isWatching = false
    /// Waits for a second click before the page moves away under the pointer.
    private var held: DispatchWorkItem?

    private var glide: (from: CGFloat, to: CGFloat, start: CFTimeInterval)?
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0

    private(set) var editing: Int?
    private(set) var editor: NSHostingView<AnyView>?
    private var editorHeight: CGFloat = 0
    private(set) var lesson: NSHostingView<AnyView>?
    private var lessonTurn: Int?
    private var lessonHeight: CGFloat = 0
    private var popover: NSPopover?
    /// A place of ⌘F to go to once the lines are there.
    private var wanted: Found?

    static let lineSpacing: CGFloat = 7
    /// `Font.spoken`, as it was when the lines were broken: asking macOS for it at every row costs more than drawing the row.
    private(set) var font = NSFont.preferredFont(forTextStyle: .title2)
    private(set) var lineHeight: CGFloat = 0
    private var player: Player? { content?.cast.model.player }
    private var inset: CGFloat { content?.inset ?? 0 }
    private var bottom: CGFloat { content?.bottom ?? 0 }
    /// Height of the page that is seen clear of what lies over it.
    private var room: CGFloat { max(clip.bounds.height - inset - bottom, 1) }
    private var clip: NSClipView { scroll.contentView }

    // MARK: Geometry

    /// The text keeps a readable width in the middle; the rows reach a little further on both sides.
    var column: CGRect {
        let width = min(720, max(laidSize.width - 80, 200))
        return CGRect(x: ((laidSize.width - width) / 2).rounded(), y: 0, width: width, height: 0)
    }
    var rowX: CGFloat { column.minX - Space.m }
    var rowWidth: CGFloat { column.width + 2 * Space.m }
    var textX: CGFloat { rowX + Space.m + 50 }
    /// Short of the edge of the column, where the times stand.
    var textWidth: CGFloat { column.maxX - textX - 40 }

    func rowRect(_ i: Int) -> CGRect { CGRect(x: rowX, y: rows[i].y, width: rowWidth, height: rows[i].height) }
    func textTop(_ i: Int) -> CGFloat { rows[i].y + Space.m + Self.nameHeight }
    static let nameHeight: CGFloat = 22

    /// The first row that ends below `y`.
    func row(at y: CGFloat) -> Int {
        var low = 0, high = rows.count
        while low < high {
            let middle = (low + high) / 2
            if rows[middle].y + rows[middle].height <= y { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// Where a sentence begins, in the page.
    private func y(of place: Lyrics.Place) -> CGFloat? {
        guard let layout_, rows.indices.contains(place.turn) else { return nil }
        let rect = layout_.lines[place.turn].rects(layout_.lyrics[place].utf16, lineHeight: lineHeight).first
        return textTop(place.turn) + (rect?.midY ?? 0)
    }

    func rects(of place: Lyrics.Place) -> [CGRect] {
        guard let layout_, rows.indices.contains(place.turn), place.sentence < layout_.lyrics.sentences[place.turn].count else { return [] }
        let top = textTop(place.turn)
        return layout_.lines[place.turn].rects(layout_.lyrics[place].utf16, lineHeight: lineHeight).map { $0.offsetBy(dx: textX, dy: top) }
    }

    // MARK: Setting up

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        turnsView.pane = self
        map.pane = self
        scroll.documentView = turnsView
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = false
        scroll.automaticallyAdjustsContentInsets = false
        clip.postsBoundsChangedNotifications = true
        turnsView.addSubview(header)
        veil.addSubview(scroll)
        back.isHidden = true
        bubble.isHidden = true
        map.isHidden = true
        for view in [veil, map, back, bubble] as [NSView] { addSubview(view) }
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        NotificationCenter.default.addObserver(self, selector: #selector(userScrolled), name: NSScrollView.didLiveScrollNotification, object: scroll)
    }

    required init?(coder _: NSCoder) { fatalError() }

    func show(_ new: TranscriptContent) {
        let old = content
        content = new
        let isFirst = old == nil
        if isFirst {
            let player = new.cast.model.player
            (seeks, seeksAtOpen) = (player.seeks, player.seeks)
        }
        header.rootView = AnyView(new.header.frame(width: column.width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] height in
                Task { @MainActor in self?.headerResized(height) }
            }
            .tint(Ink.fill))
        if old?.inset != new.inset || old?.bottom != new.bottom {
            scroll.contentInsets = NSEdgeInsets(top: new.inset, left: 0, bottom: new.bottom, right: 0)
            if isFirst { clip.scroll(to: CGPoint(x: 0, y: -new.inset)) }
            needsLayout = true
        }
        showLesson()
        if old?.transcript.turns != new.transcript.turns {
            if let editing, old?.transcript.turns.first(where: { $0.id == editing }) != new.transcript.turns.first(where: { $0.id == editing }) { endEditing() }
            popover?.close()
            breakLines()
        } else if old?.cast.meeting.speakerNames != new.cast.meeting.speakerNames || old?.cast.meeting.recognised != new.cast.meeting.recognised
            || old?.cast.meeting.notes != new.cast.meeting.notes || old?.found != new.found || old?.current != new.current {
            turnsView.forgetElements()
            turnsView.needsDisplay = true
            showMap()
        }
        if old?.current != new.current {
            wanted = new.current
            showFound()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            link?.invalidate()
            link = nil
            held?.cancel()
            popover?.close()
            return
        }
        if !isWatching {
            isWatching = true
            watch()
        }
    }

    override func layout() {
        super.layout()
        veil.frame = bounds
        scroll.frame = veil.bounds
        if bounds.size != laidSize {
            let columnWidth = column.width
            laidSize = bounds.size
            if column.width != columnWidth, let content { show(content) }
            if layout_?.width != textWidth { breakLines() }
            // The column moves with the width even when it stays as wide, and what was drawn at its old place would stay beside it.
            turnsView.forgetElements()
            turnsView.needsDisplay = true
        }
        reflow()
        fade()
        placeBack()
    }

    private func fade() {
        // Nothing is faded above the header while the page is at its top.
        let scrolled = max(min(clip.bounds.minY + inset, 36), 0)
        veil.edges = (inset * 0.45, inset + scrolled, bottom + 28, bottom > 0 ? 6 : 0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        turnsView.needsDisplay = true
        showMap()
    }

    // MARK: Lines and rows

    /// Breaks into lines what is new or changed; a whole long meeting is done away from the main thread.
    private func breakLines() {
        guard let content, laidSize.width > 0, !isBreakingLines else { return }
        let turns = content.transcript.turns, width = textWidth, spoken = NSFont.preferredFont(forTextStyle: .title2)
        let cache = layout_?.width == width && spoken == font ? layout_?.cache ?? [:] : [:]
        let font = spoken
        self.font = font
        lineHeight = ceil(font.ascender - font.descender + font.leading) + Self.lineSpacing
        if turns.count(where: { cache[$0.text] == nil }) < 24 { return take(.make(turns, width: width, font: font, cache: cache)) }
        isBreakingLines = true
        Task {
            let made = await Task.detached(priority: .userInitiated) { TranscriptLayout.make(turns, width: width, font: font, cache: cache) }.value
            isBreakingLines = false
            take(made)
            // The window or the words changed meanwhile.
            if made.width != textWidth || made.turns != self.content?.transcript.turns { breakLines() }
        }
    }

    private func take(_ made: TranscriptLayout) {
        let isFirst = layout_ == nil
        let anchor = anchor()
        layout_ = made
        // Places of the sentences heard so far are gone with the old lines.
        lit = [:]
        now = nil
        turnsView.forgetElements()
        reflow(keeping: anchor)
        turnsView.needsDisplay = true
        heard()
        if let now { lit = [now: 1] }
        if isFirst, isFollowing, editing == nil { follow(animated: false) }
        showFound()
    }

    /// The row at the top of what is seen and how far it is from there; nil while the header is seen.
    private func anchor() -> (row: Int, offset: CGFloat)? {
        let top = clip.bounds.minY + inset
        let i = row(at: top)
        guard rows.indices.contains(i), top > rows[0].y else { return nil }
        return (i, rows[i].y - top)
    }

    private func reflow(keeping kept: (row: Int, offset: CGFloat)? = nil) {
        let width = scroll.contentSize.width
        if headerHeight == 0 { headerHeight = header.fittingSize.height }
        header.frame = CGRect(x: column.minX, y: Space.xl, width: column.width, height: headerHeight)
        var y = header.frame.maxY + Space.xl
        let anchor = kept ?? anchor()
        if let layout_ {
            let lineHeight = lineHeight
            rows = layout_.turns.indices.map { i in
                let turn = layout_.turns[i]
                var text = CGFloat(max(layout_.lines[i].lines.count, 1)) * lineHeight
                if turn.id == editing { text = editorHeight }
                if turn.id == lessonTurn { text += 6 + lessonHeight }
                let row = Row(y: y, height: max(36, Self.nameHeight + text) + 2 * Space.m)
                y += row.height + Space.s
                return row
            }
        }
        let height = max(y + 36, scroll.contentSize.height - inset - bottom)
        turnsView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        if let layout_ {
            if let editor, let i = layout_.turns.firstIndex(where: { $0.id == editing }) {
                editor.frame = CGRect(x: textX, y: textTop(i), width: textWidth, height: editorHeight)
            }
            if let lesson, let i = layout_.turns.firstIndex(where: { $0.id == lessonTurn }) {
                lesson.frame = CGRect(x: textX, y: rows[i].y + rows[i].height - Space.m - lessonHeight, width: textWidth, height: lessonHeight)
            }
        }
        if let anchor, rows.indices.contains(anchor.row), glide == nil { setTop(rows[anchor.row].y - anchor.offset - inset) }
        showMap()
    }

    private func headerResized(_ height: CGFloat) {
        guard abs(height - headerHeight) > 0.5 else { return }
        let anchor = anchor()
        headerHeight = height
        reflow(keeping: anchor)
        turnsView.needsDisplay = true
    }

    // MARK: Following the sound

    private func watch() {
        guard let player else { return }
        withObservationTracking {
            _ = (player.time, player.isPlaying, player.seeks)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.window != nil { self.heard() }
                self.watch()
            }
        }
    }

    /// The player moved. What this costs does not grow with the length of the transcript.
    private func heard() {
        guard let content, let layout_ else { return }
        let player = content.cast.model.player, isMine = player.meetingID == content.cast.meeting.id
        // At the start, before anything was played or sought, nothing is being said.
        let started = isMine && (player.isPlaying || player.time > 0 || player.seeks != seeksAtOpen)
        let place = started ? layout_.lyrics.place(at: player.time) : nil
        let isSought = player.seeks != seeks, wasPlaying = isPlaying
        seeks = player.seeks
        isPlaying = isMine && player.isPlaying
        if isSought { isFollowing = true }
        let isMoved = place != now
        if isMoved {
            now = place
            if let place, lit[place] == nil { lit[place] = 0 }
            if Motion.isReduced {
                for old in lit.keys { redraw(old.turn) }
                lit = place.map { [$0: 1] } ?? [:]
                if let place { redraw(place.turn) }
            }
        }
        if Motion.isReduced, dim != dimTarget {
            dim = dimTarget
            turnsView.needsDisplay = true
        }
        if isFollowing, editing == nil, isMoved || isSought || isPlaying && !wasPlaying { follow(animated: !player.isScrubbing) }
        showPosition()
        showBack()
        animate()
    }

    private func follow(animated: Bool) {
        guard held == nil, let now, let y = y(of: now) else { return }
        // The sentence being said stays a little above the middle, so that what comes next is in sight.
        move(to: y - inset - 0.38 * room, animated: animated)
    }

    /// A click on a sentence: the sound goes there, and the page only once it is sure that no second click follows.
    func play(_ place: Lyrics.Place) {
        guard let layout_, let player else { return }
        held?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.held = nil
                if self.isFollowing, self.editing == nil { self.follow(animated: true) }
            }
        }
        held = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
        player.seek(layout_.lyrics[place].t0)
    }

    /// Stops following; the user looks somewhere else.
    private func leave() {
        glide = nil
        held?.cancel()
        held = nil
        if now != nil { isFollowing = false }
        showBack()
        dimAgain()
    }

    func followAgain() {
        isFollowing = true
        follow(animated: true)
        showBack()
        dimAgain()
    }

    private func dimAgain() {
        guard dim != dimTarget else { return }
        if Motion.isReduced { settle() } else { animate() }
    }

    @objc private func userScrolled() { leave() }

    @objc private func scrolled() {
        map.visible = seen
        publish(seen)
        fade()
        showBack()
        turnsView.hoverAgain()
        popover?.close()
    }

    /// The part of the page now seen.
    private var seen: ClosedRange<CGFloat> {
        let top = max(clip.bounds.minY + inset, 0)
        return top...max(clip.bounds.maxY - bottom, top)
    }

    private var shown: ClosedRange<Double>?

    /// Tells the player's timeline which stretch of the meeting the page shows; nil takes the window off it.
    func publish(_ page: ClosedRange<CGFloat>?) {
        guard let player else { return }
        var new: ClosedRange<Double>?
        if let page, let layout_, !rows.isEmpty, player.meetingID == content?.cast.meeting.id {
            let from = time(at: page.lowerBound, layout_), to = time(at: page.upperBound, layout_)
            new = from...max(from, to)
        }
        // Only when the window on the timeline would move by about a point.
        let least = max((content?.cast.meeting.duration ?? 0) / 600, 0.5)
        if let new, let shown, abs(new.lowerBound - shown.lowerBound) < least, abs(new.upperBound - shown.upperBound) < least { return }
        shown = new
        // Not while SwiftUI is in the middle of an update.
        DispatchQueue.main.async { player.shown = new }
    }

    private func time(at y: CGFloat, _ layout_: TranscriptLayout) -> Double {
        let i = min(row(at: y), rows.count - 1), turn = layout_.turns[i]
        return turn.t0 + (turn.t1 - turn.t0) * min(max((y - rows[i].y) / rows[i].height, 0), 1)
    }

    private func clamped(_ y: CGFloat) -> CGFloat {
        min(max(y, -inset), max(turnsView.frame.height - clip.bounds.height + bottom, -inset))
    }

    private func setTop(_ y: CGFloat) {
        let y = clamped(y)
        guard abs(y - clip.bounds.minY) > 0.25 else { return }
        clip.scroll(to: CGPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    /// Glides to a place; without motion, or while the sound is dragged, it is there at once.
    private func move(to y: CGFloat, animated: Bool) {
        let to = clamped(y), far = clip.bounds.height
        guard animated, !Motion.isReduced, isWatched else {
            glide = nil
            return setTop(to)
        }
        // A long way is not travelled through: only its end is seen moving.
        if abs(to - clip.bounds.minY) > 1.5 * far { setTop(to + (to > clip.bounds.minY ? -0.5 : 0.5) * far) }
        glide = (clip.bounds.minY, to, CACurrentMediaTime())
        animate()
    }

    /// The words step back while they are played, less so while the user reads somewhere else.
    private var dimTarget: CGFloat { isPlaying ? (isFollowing ? 1 : 0.4) : 0 }

    private var isMoving: Bool { glide != nil || dim != dimTarget || lit.contains { $0.value != ($0.key == now ? 1 : 0) } }

    /// Nobody sees a window that is covered, or a screen that is off or locked, and no frames come there.
    private var isWatched: Bool { window?.occlusionState.contains(.visible) == true }

    private func animate() {
        guard isMoving, window != nil else { return }
        guard isWatched else { return settle() }
        if link == nil {
            link = displayLink(target: self, selector: #selector(frame(_:)))
            link?.add(to: .main, forMode: .common)
        }
        if link?.isPaused != false { lastFrame = CACurrentMediaTime() }
        link?.isPaused = false
    }

    /// Everything where the motion would have taken it.
    private func settle() {
        if let glide { setTop(glide.to) }
        glide = nil
        lit = now.map { [$0: 1] } ?? [:]
        dim = dimTarget
        turnsView.setNeedsDisplay(turnsView.visibleRect)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let time = CACurrentMediaTime()
        // The fades take a quarter of a second.
        let step = CGFloat(min(time - lastFrame, 1 / 30) / 0.25)
        lastFrame = time
        if let glide {
            let t = min((time - glide.start) / 0.45, 1)
            let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            setTop(glide.from + (glide.to - glide.from) * eased)
            if t == 1 { self.glide = nil }
        }
        for (place, value) in lit {
            let target: CGFloat = place == now ? 1 : 0
            guard value != target else { continue }
            let next = target > value ? min(value + step, 1) : max(value - step, 0)
            lit[place] = next == 0 && place != now ? nil : next
            redraw(place.turn)
        }
        let target = dimTarget
        if dim != target {
            dim = target > dim ? min(dim + step, target) : max(dim - step, target)
            turnsView.setNeedsDisplay(turnsView.visibleRect)
        }
        if !isMoving { link.isPaused = true }
    }

    private func redraw(_ turn: Int) {
        if rows.indices.contains(turn) { turnsView.setNeedsDisplay(rowRect(turn)) }
    }

    // MARK: Found places

    private func showFound() {
        guard let found = wanted, let layout_, let i = layout_.turns.firstIndex(where: { $0.id == found.turn }) else { return }
        wanted = nil
        let text = layout_.turns[i].text
        let rect = layout_.lines[i].rects(Self.utf16(found.range, in: text), lineHeight: lineHeight).first
        leave()
        move(to: textTop(i) + (rect?.midY ?? 0) - inset - room / 2, animated: true)
    }

    static func utf16(_ range: Range<Int>, in text: String) -> Range<Int> {
        guard let from = text.index(text.startIndex, offsetBy: range.lowerBound, limitedBy: text.endIndex),
              let to = text.index(from, offsetBy: range.count, limitedBy: text.endIndex) else { return 0..<0 }
        let start = text.utf16.distance(from: text.startIndex, to: from)
        return start..<start + text.utf16.distance(from: from, to: to)
    }

    // MARK: The map and the way back

    private var fits: Bool { turnsView.frame.height <= room + 1 }

    private func showMap() {
        let shown = laidSize.width >= 560 && !fits
        map.isHidden = !shown
        // A narrow window has no room for the map and gets the plain scroller of macOS instead.
        if scroll.hasVerticalScroller == (shown || fits) { scroll.hasVerticalScroller = !(shown || fits) }
        guard shown, let content, let layout_ else {
            bubble.isHidden = true
            return
        }
        map.frame = CGRect(x: bounds.width - TranscriptMap.width - 4, y: inset + 8, width: TranscriptMap.width, height: max(bounds.height - inset - bottom - 16, 0))
        var colors: [String: NSColor] = [:]
        let bars = zip(layout_.turns, rows).map { turn, row in
            if colors[turn.speaker] == nil { colors[turn.speaker] = NSColor(Ink.of(turn.speaker)) }
            return TranscriptMap.Bar(y: row.y, height: row.height, color: colors[turn.speaker]!)
        }
        let found = Set(content.found.map(\.turn))
        let ticks = found.isEmpty ? [] : zip(layout_.turns, rows).compactMap { found.contains($0.id) ? $1.y + $1.height / 2 : nil }
        let stars = Moments.marks(in: content.cast.meeting.notes).compactMap { layout_.lyrics.place(at: $0.t).flatMap(y) }
        map.show(bars: bars, ticks: ticks, stars: stars, length: turnsView.frame.height)
        map.visible = seen
        publish(seen)
        showPosition()
    }

    /// The line of the map moves with the sound, through the lines of the sentence.
    private func showPosition() {
        guard !map.isHidden, let layout_, let now, let player else { return map.position = nil }
        let rects = rects(of: now), sentence = layout_.lyrics[now]
        guard let first = rects.first, let last = rects.last else { return map.position = nil }
        let part = min(max((player.time - sentence.t0) / max(sentence.t1 - sentence.t0, 0.1), 0), 1)
        map.position = first.minY + (last.maxY - first.minY) * part
    }

    /// Brings a row chosen with the keyboard into view.
    func scroll(toShow i: Int) {
        leave()
        turnsView.scrollToVisible(rowRect(i))
    }

    /// A drag on the map puts that place of the page in the middle.
    func scroll(toMiddle y: CGFloat) {
        leave()
        setTop(y - inset - room / 2)
    }

    /// What is at a place of the page: when, and who.
    func hoverMap(_ y: CGFloat?, at pointer: CGFloat) {
        guard let y, let layout_, let content, !rows.isEmpty else { return bubble.isHidden = true }
        let i = min(row(at: y), rows.count - 1), turn = layout_.turns[i]
        let part = min(max((y - rows[i].y) / rows[i].height, 0), 1)
        let total = content.cast.meeting.duration
        let time = turn.t0 + (turn.t1 - turn.t0) * part
        let isEnd = pointer < 14 || pointer > map.bounds.height - 14
        let text = isEnd ? tr("\(clock(pointer < 14 ? 0 : total)) of \(clock(total))")
            : clock(time) + " · " + content.cast.meeting.name(of: turn.speaker)
        bubble.rootView = AnyView(Text(text).font(.small.weight(.medium).monospacedDigit()).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 24).glass(in: .capsule).padding(8).fixedSize())
        let size = bubble.fittingSize
        let middle = map.frame.minY + pointer
        bubble.frame = CGRect(x: map.frame.minX - size.width + 6, y: min(max(middle - size.height / 2, inset), bounds.height - bottom - size.height),
                              width: size.width, height: size.height)
        bubble.isHidden = false
    }

    private var backUp: Bool?

    private func showBack() {
        guard !isFollowing, let now, let y = y(of: now) else {
            back.isHidden = true
            backUp = nil
            return
        }
        let up = y < clip.bounds.minY + inset + room / 2
        if up != backUp {
            backUp = up
            back.rootView = AnyView(Button { [weak self] in self?.followAgain() } label: {
                Label(tr("Back to now"), systemImage: up ? "arrow.up" : "arrow.down").labelGap(6).font(.detail.weight(.semibold))
                    .padding(.horizontal, 14).frame(height: 32).contentShape(.capsule)
            }
            .buttonStyle(.plain).glass(in: .capsule).padding(10).fixedSize())
            placeBack()
        }
        back.isHidden = false
    }

    private func placeBack() {
        let size = back.fittingSize
        back.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: bounds.height - bottom - size.height - 4, width: size.width, height: size.height)
    }

    // MARK: Editing

    func beginEditing(_ i: Int) {
        guard let layout_, rows.indices.contains(i), editing != layout_.turns[i].id else { return }
        endEditing()
        held?.cancel()
        held = nil
        glide = nil
        let turn = layout_.turns[i], id = turn.id
        editorHeight = CGFloat(max(layout_.lines[i].lines.count, 1)) * lineHeight + 30
        let view = TurnEditor(turn: turn, commit: { [weak self] in self?.content?.edit(id, $0) },
                              split: { [weak self] in self?.content?.split(id, $0, $1) }, close: { [weak self] in self?.endEditing() })
        let host = NSHostingView(rootView: AnyView(view.frame(width: textWidth, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] height in
                Task { @MainActor in self?.editorResized(height) }
            }
            .tint(Ink.fill)))
        editor = host
        editing = id
        turnsView.addSubview(host)
        turnsView.forgetElements()
        reflow()
        turnsView.needsDisplay = true
        turnsView.scrollToVisible(rowRect(i))
    }

    private func editorResized(_ height: CGFloat) {
        guard editing != nil, abs(height - editorHeight) > 0.5 else { return }
        editorHeight = height
        reflow()
        turnsView.needsDisplay = true
    }

    func endEditing() {
        guard let host = editor else { return }
        editor = nil
        editing = nil
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: host) { window?.makeFirstResponder(turnsView) }
        // It may be one of its own buttons that ends it.
        DispatchQueue.main.async { host.removeFromSuperview() }
        host.isHidden = true
        turnsView.forgetElements()
        reflow()
        turnsView.needsDisplay = true
    }

    private func showLesson() {
        guard let new = content?.lesson else {
            guard let lesson else { return }
            lesson.removeFromSuperview()
            (self.lesson, lessonTurn) = (nil, nil)
            reflow()
            return turnsView.needsDisplay = true
        }
        let host = lesson ?? NSHostingView(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(new.view.frame(width: textWidth, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] height in
                Task { @MainActor in self?.lessonResized(height) }
            }
            .tint(Ink.fill))
        if lesson == nil || lessonTurn != new.turn {
            (lesson, lessonTurn) = (host, new.turn)
            lessonHeight = host.fittingSize.height
            turnsView.addSubview(host)
            reflow()
            turnsView.needsDisplay = true
        }
    }

    private func lessonResized(_ height: CGFloat) {
        guard lesson != nil, abs(height - lessonHeight) > 0.5 else { return }
        lessonHeight = height
        reflow()
        turnsView.needsDisplay = true
    }

    // MARK: What can be done with a turn

    func playTurn(_ i: Int) {
        guard let turn = layout_?.turns[i] else { return }
        player?.play(from: turn.t0)
    }

    private func change(_ work: (inout Transcript) -> Void) {
        guard let content else { return }
        var copy = content.transcript
        work(&copy)
        if copy != content.transcript { content.save(copy) }
    }

    func menu(for i: Int) -> NSMenu? {
        guard let content, let turn = layout_?.turns[i] else { return nil }
        let meeting = content.cast.meeting, menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(ActionItem(tr("Play from \(clock(turn.t0))"), "play") { [weak self] in self?.player?.play(from: turn.t0) })
        menu.addItem(.separator())
        let others = NSMenu()
        for speaker in content.transcript.speakers where speaker != turn.speaker {
            others.addItem(ActionItem(meeting.name(of: speaker)) { [weak self] in self?.change { $0.assign(turn.id, to: speaker) } })
        }
        others.addItem(.separator())
        others.addItem(ActionItem(tr("A new speaker")) { [weak self] in
            self?.change { $0.assign(turn.id, to: $0.newSpeaker(besides: meeting.speakerNames.keys)) }
        })
        let said = NSMenuItem(title: tr("Said by somebody else"), action: nil, keyEquivalent: "")
        said.submenu = others
        menu.addItem(said)
        menu.addItem(ActionItem(tr("Name this speaker"), "person") { [weak self] in self?.nameSpeaker(i) })
        menu.addItem(.separator())
        menu.addItem(ActionItem(tr("Edit"), "pencil") { [weak self] in self?.beginEditing(i) })
        menu.addItem(ActionItem(tr("Split in two…"), "scissors") { [weak self] in self?.beginEditing(i) })
        let join = ActionItem(tr("Join with the turn above"), "arrow.up.to.line") { [weak self] in self?.change { $0.joinWithPrevious(turn.id) } }
        join.isEnabled = turn.id != content.transcript.turns.first?.id
        menu.addItem(join)
        menu.addItem(.separator())
        menu.addItem(ActionItem(tr("Copy text"), "doc.on.doc") { [weak self] in self?.copyText(i) })
        return menu
    }

    func copyText(_ i: Int) {
        guard let turn = layout_?.turns[i] else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(turn.text, forType: .string)
    }

    /// The card that names a voice, at its name.
    func nameSpeaker(_ i: Int) {
        guard let content, let turn = layout_?.turns[i] else { return }
        popover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        let card = NSHostingController(rootView: SpeakerCard(cast: content.cast, speaker: turn.speaker) { [weak popover] in popover?.close() }.tint(Ink.fill))
        card.sizingOptions = .preferredContentSize
        popover.contentViewController = card
        turnsView.scrollToVisible(turnsView.nameRect(i))
        self.popover = popover
        popover.show(relativeTo: turnsView.nameRect(i), of: turnsView, preferredEdge: .maxY)
    }
}

/// A line of a menu that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ symbol: String? = nil, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self
        image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }

    required init(coder _: NSCoder) { fatalError() }

    @objc private func go() { run() }
}
