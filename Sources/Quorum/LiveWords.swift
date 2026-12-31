import AppKit
import QuorumCore
import SwiftUI

/// The words of a running recording. The phrase said last stands out, what came before it steps back, and the text moves along with
/// the speakers until the user scrolls up to read; then everything is at full strength and one button leads back.
struct LiveWords: View {
    /// The page of the recording, or a card where every line counts.
    enum Size { case page, card }

    let lines: [LiveTranscript.Line]
    let names: [String: String]
    var size = Size.page
    @State private var follows = true

    private static let end = "end"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: size == .page ? Space.xs : 2) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
                        LiveRow(line: line, name: LiveTranscript.name(of: line.speaker, in: names), size: size,
                                isFirst: i == 0 || lines[i - 1].speaker != line.speaker, stepsBack: follows).equatable()
                    }
                    Color.clear.frame(height: 1).id(Self.end)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ScrollWatcher(isAtEnd: $follows))
            }
            .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
            .onChange(of: lines) {
                guard follows else { return }
                // After the new words have their place.
                Task { @MainActor in withAnimation(Motion.isReduced ? nil : .easeOut(duration: 0.3)) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            }
            .overlay(alignment: .bottom) {
                if !follows {
                    Button {
                        withMotion {
                            follows = true
                            proxy.scrollTo(Self.end, anchor: .bottom)
                        }
                    } label: { Label(tr("Latest"), systemImage: "arrow.down") }
                        .buttonStyle(PillButton(role: .primary)).padding(.bottom, Space.s).shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        .transition(Motion.isReduced ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }
}

/// One stretch of speech. Compared before it is drawn, because only the last one or two change.
private struct LiveRow: View, Equatable {
    let line: LiveTranscript.Line
    let name: String
    let size: LiveWords.Size
    let isFirst: Bool
    let stepsBack: Bool

    private var isNewest: Bool { line.fresh < line.text.count }

    var body: some View {
        let isPage = size == .page, color = Ink.of(line.speaker)
        VStack(alignment: .leading, spacing: isPage ? 3 : 1) {
            if isFirst {
                HStack(spacing: isPage ? Space.s : 5) {
                    Text(name).fontWeight(.semibold).foregroundStyle(color)
                    Text(clock(line.t0)).monospacedDigit().foregroundStyle(Ink.quiet)
                }
                .font(isPage ? .detail : .system(size: 10.5))
            }
            Text(text).font(isPage ? .reading : .system(size: 12.5)).lineSpacing(isPage ? 4 : 1).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, isPage ? Space.m : Space.s).padding(.vertical, isPage ? Space.s : 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(isNewest ? 0.1 : 0), in: .rect(cornerRadius: isPage ? Radius.chip : 8))
        .animation(Motion.isReduced ? nil : .easeOut(duration: 0.3), value: isNewest)
        .accessibilityElement(children: .combine)
    }

    /// Said before, said just now, and the end of it that may still change.
    private var text: AttributedString {
        let count = line.text.count, fresh = min(max(line.fresh, 0), count), settled = min(max(line.settled, fresh), count)
        var out = AttributedString(line.text)
        let now = out.index(out.startIndex, offsetByCharacters: fresh), open = out.index(out.startIndex, offsetByCharacters: settled)
        out.foregroundColor = .primary
        if stepsBack { out[..<now].foregroundColor = Ink.quiet }
        out[open...].foregroundColor = .primary.opacity(0.6)
        return out
    }
}

/// Tells whether the scroll view around it is at its end, asked only when the user scrolls: new words move the end as well.
private struct ScrollWatcher: NSViewRepresentable {
    @Binding var isAtEnd: Bool

    func makeNSView(context _: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context _: Context) { view.report = { new in if isAtEnd != new { withMotion { isAtEnd = new } } } }

    final class Watcher: NSView {
        var report: (Bool) -> Void = { _ in }
        private var wheel: Any?
        private var thumb: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil, let scroll = enclosingScrollView else { return }
            wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak scroll] event in
                if let self, let scroll, event.window === scroll.window, scroll.bounds.contains(scroll.convert(event.locationInWindow, from: nil)) {
                    // The event moves the text only after this.
                    DispatchQueue.main.async { self.look() }
                }
                return event
            }
            thumb = NotificationCenter.default.addObserver(forName: NSScrollView.didLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            }
        }

        private func look() {
            guard let scroll = enclosingScrollView, let page = scroll.documentView else { return }
            let seen = scroll.contentView.bounds, left = page.isFlipped ? page.frame.maxY - seen.maxY : seen.minY - page.frame.minY
            report(left < 24)
        }

        private func stop() {
            if let wheel { NSEvent.removeMonitor(wheel) }
            if let thumb { NotificationCenter.default.removeObserver(thumb) }
            (wheel, thumb) = (nil, nil)
        }

        deinit { MainActor.assumeIsolated { stop() } }
    }
}
