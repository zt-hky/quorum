import QuorumCore
import SwiftUI

// The drawings of the tour, made of the app's own parts. Each has one movement, which tells the idea of its page. They are drawn
// on a sheet of 320 by 300 points that is scaled to the room there is.

struct TourScene: View {
    let page: Tour.Page
    let isShown: Bool

    var body: some View {
        GeometryReader { area in
            drawing.frame(width: 320, height: 300)
                .scaleEffect(min(area.size.width / 320, area.size.height / 300, 1.15))
                .frame(width: area.size.width, height: area.size.height)
        }
        // A drawing: its words do not grow, and VoiceOver reads those of the page.
        .dynamicTypeSize(.large).accessibilityHidden(true)
    }

    @ViewBuilder private var drawing: some View {
        switch page {
        case .meet: Movement(isShown: isShown, steps: 3, content: MeetScene.init)
        case .record: Movement(isShown: isShown, steps: 8, pause: .milliseconds(220)) { RecordScene(step: $0) }
        case .words: Movement(isShown: isShown, steps: 2, content: WordsScene.init)
        case .writer: Movement(isShown: isShown, steps: 2) { WriterScene(step: $0, isShown: isShown) }
        case .everywhere: Movement(isShown: isShown, steps: 3, pause: .milliseconds(700), content: EverywhereScene.init)
        case .ready: Movement(isShown: isShown, steps: 4, pause: .milliseconds(350), content: ReadyScene.init)
        }
    }
}

/// Counts the steps of a scene's movement once its page is shown. With "Reduce motion" the last one stands there at once.
private struct Movement<Content: View>: View {
    let isShown: Bool, steps: Int
    var pause = Duration.milliseconds(900)
    @ViewBuilder let content: (Int) -> Content
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var step = 0

    var body: some View {
        content(still ? steps : step).task(id: isShown) {
            guard isShown, !still else { return }
            while step < steps {
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled else { return }
                withMotion { step += 1 }
            }
        }
    }
}

/// Loudness as a recording has it, without one.
private func madeUpPeaks(_ count: Int, _ seed: Double) -> [UInt8] {
    (0..<count).map { i in UInt8(40 + 200 * abs(sin(Double(i) * 0.7 + seed) * sin(Double(i) * 0.23 + seed))) }
}

/// A grey stretch that stands for words.
private struct Line: View {
    let width: CGFloat
    var body: some View { Capsule().fill(Ink.quiet.opacity(0.35)).frame(width: width, height: 6) }
}

/// The voice of three people, as bars of sound, as the words they said, or as a short summary. Each bar becomes a word.
private struct Pieces: View {
    enum Form { case bars, words, summary }

    let form: Form

    private static let widths: [CGFloat] = [22, 14, 30, 18, 12, 26, 16, 24, 14, 20]
    private static let speakers = [Speaker.me, Speaker.remote(2), Speaker.remote(3)]

    var body: some View {
        ZStack {
            ForEach(0..<30, id: \.self) { i in piece(i) }
            ForEach(0..<3, id: \.self) { line in
                Avatar(name: Sample.names[line], color: Ink.of(Self.speakers[line]))
                    .position(x: 26, y: 90 + CGFloat(line) * 60).opacity(form == .words ? 1 : 0)
            }
        }
        .frame(width: 320, height: 300)
    }

    private func piece(_ i: Int) -> some View {
        let line = i / 10, place = i % 10, width = Self.widths[(place + line * 3) % 10]
        let before = (0..<place).reduce(CGFloat(0)) { $0 + Self.widths[($1 + line * 3) % 10] + 5 }
        let size: CGSize, middle: CGPoint
        switch form {
        case .bars:
            size = CGSize(width: 5, height: 12 + 90 * abs(sin(Double(i) * 0.7) * sin(Double(i) * 0.23 + 1)))
            middle = CGPoint(x: 15 + CGFloat(i) * 10, y: 150)
        case .words:
            size = CGSize(width: width, height: 9)
            middle = CGPoint(x: 52 + before + width / 2, y: 90 + CGFloat(line) * 60)
        case .summary:
            size = CGSize(width: width, height: 6)
            // The third line goes into what was decided and what is to do.
            middle = CGPoint(x: 38 + before + width / 2, y: line == 2 ? 160 : 92 + CGFloat(line) * 16)
        }
        return Capsule().fill(form == .bars ? Ink.bars(of: Self.speakers[line]) : Ink.quiet.opacity(0.45))
            .frame(width: size.width, height: size.height).position(middle)
            .opacity(form == .summary && line == 2 ? 0 : 1)
    }
}

/// Sound, then words, then minutes with a decision and a task.
private struct MeetScene: View {
    let step: Int

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22).fill(Ink.hover).frame(width: 296, height: 244).position(x: 160, y: 150).opacity(step >= 2 ? 1 : 0)
            Pieces(form: step == 0 ? .bars : step == 1 ? .words : .summary)
            if step >= 2 {
                HStack {
                    Text(tr("Minutes")).font(.headline)
                    Spacer()
                    if step == 2 { ThinkingMark(size: 18) } else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.done) }
                }
                .frame(width: 256).position(x: 160, y: 60)
            }
            if step >= 3 {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Ink.done)
                        Text(tr("Open on Saturday"))
                        Spacer()
                        TimePill(time: 72) { _ in }
                    }
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "circle").foregroundStyle(Ink.quiet)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("Order the sign"))
                            Tag(text: Sample.names[2], symbol: "person.fill", color: Ink.of(Speaker.remote(3)))
                        }
                    }
                }
                .font(.subheadline.weight(.medium)).frame(width: 256, alignment: .leading).position(x: 160, y: 188)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The body of a phone, around what it shows.
private struct Phone<Content: View>: View {
    var width: CGFloat = 196, height: CGFloat = 292
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: width * 0.17).fill(Ink.hover)
            RoundedRectangle(cornerRadius: width * 0.17).strokeBorder(.primary.opacity(0.35), lineWidth: 2.5)
            Capsule().fill(.primary.opacity(0.35)).frame(width: width * 0.3, height: 7).frame(maxHeight: .infinity, alignment: .top).padding(.top, 10)
            content
        }
        .frame(width: width, height: height)
    }
}

/// A recording fills up, and the star puts a mark on it.
private struct RecordScene: View {
    let step: Int
    @State private var marks = 0

    private static let places: [CGFloat] = [0.68, 0.3, 0.86, 0.49]
    private static let peaks = madeUpPeaks(120, 2)

    var body: some View {
        Phone {
            VStack(spacing: 18) {
                HStack(spacing: 8) {
                    RecordDot()
                    Text(clock(724 + Double(step) / 2)).font(.title2.weight(.semibold)).monospacedDigit()
                }
                ZStack(alignment: .leading) {
                    SpokenWave(mic: Self.peaks, system: [], isRoom: true, voices: nil, duration: 1)
                        .mask(alignment: .leading) { Rectangle().frame(width: 156 * CGFloat(step) / 8) }
                    ForEach(0..<min(marks, Self.places.count), id: \.self) { i in
                        Image(systemName: "star.fill").font(.footnote).foregroundStyle(Ink.warning).offset(x: Self.places[i] * 156 - 7, y: -34)
                            // It flies up from the button.
                            .transition(.offset(y: 100).combined(with: .scale(scale: 2.5)))
                    }
                }
                .frame(width: 156, height: 56)
                TimePill(time: 724) { _ in }.allowsHitTesting(false).opacity(marks > 0 ? 1 : 0)
                Button {
                    withMotion { marks += 1 }
                } label: {
                    Image(systemName: "star.fill").font(.title).foregroundStyle(Ink.warning).frame(width: 60, height: 60).contentShape(.circle)
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
                .sensoryFeedback(.impact, trigger: marks)
                Text(tr("Tap the star")).font(.footnote).foregroundStyle(Ink.quiet)
            }
            .padding(.top, 16)
        }
    }
}

/// Sound becomes words inside the phone, and nothing leaves it.
private struct WordsScene: View {
    let step: Int

    var body: some View {
        Phone {
            Pieces(form: step == 0 ? .bars : .words).scaleEffect(0.55).frame(width: 176, height: 165)
            if step >= 2 {
                Tag(text: tr("Without internet"), symbol: "wifi.slash", color: Ink.done)
                    .offset(y: 106).transition(.scale.combined(with: .opacity))
            }
        }
    }
}

/// The words go to an AI and come back as minutes. The sound stays.
private struct WriterScene: View {
    let step: Int
    let isShown: Bool

    var body: some View {
        ZStack {
            Phone(width: 124, height: 214) {
                VStack(spacing: 8) {
                    SpokenWave(mic: madeUpPeaks(60, 4), system: [], isRoom: true, voices: nil, duration: 1).frame(width: 92, height: 44)
                    Text(tr("Sound stays")).font(.caption).foregroundStyle(Ink.quiet)
                }
                .offset(y: -30)
            }
            .position(x: 72, y: 130)
            ThinkingMark(size: 72, isOn: isShown).position(x: 248, y: 92)
            VStack(alignment: .leading, spacing: 7) {
                ForEach([84, 66, 76] as [CGFloat], id: \.self) { Line(width: $0) }
                Text(tr("Words")).font(.caption.weight(.medium)).foregroundStyle(Ink.mine)
            }
            .position(x: step == 0 ? 74 : 226, y: step == 0 ? 176 : 92)
            .opacity(step >= 2 ? 0 : 1)
            if step >= 2 {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("Minutes")).font(.subheadline.weight(.semibold))
                    Line(width: 106)
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Ink.done)
                        Line(width: 82)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "circle").foregroundStyle(Ink.quiet)
                        Line(width: 64)
                    }
                }
                .padding(16).background(Ink.hover, in: .rect(cornerRadius: 18)).position(x: 232, y: 208)
                .transition(.offset(y: -90).combined(with: .scale(scale: 0.4)).combined(with: .opacity))
            }
        }
    }
}

/// A meeting travels from the iPhone to the Mac, then further to other apps.
private struct EverywhereScene: View {
    let step: Int

    private static let peaks = madeUpPeaks(64, 1)

    var body: some View {
        ZStack {
            Phone(width: 100, height: 188) { meeting.scaleEffect(0.8) }.position(x: 58, y: 116)
            // The Mac: its screen and the edge of its keyboard.
            Group {
                RoundedRectangle(cornerRadius: 10).fill(Ink.hover).strokeBorder(.primary.opacity(0.35), lineWidth: 2.5).frame(width: 164, height: 112).position(x: 228, y: 138)
                Capsule().fill(.primary.opacity(0.35)).frame(width: 184, height: 7).position(x: 228, y: 203)
            }
            meeting.position(x: step == 0 ? 58 : step == 1 ? 142 : 228, y: step == 0 ? 116 : step == 1 ? 40 : 136)
                .opacity(step == 0 ? 0 : 1)
            HStack(spacing: 8) {
                Tag(text: "Notion", symbol: "doc.text.fill", color: Ink.mine)
                Tag(text: tr("Apple Notes"), symbol: "note.text", color: Ink.warning)
                Tag(text: tr("Reminders"), symbol: "checklist", color: Ink.done)
            }
            .position(x: 160, y: 258).opacity(step >= 3 ? 1 : 0).offset(y: step >= 3 ? 0 : -24)
        }
    }

    private var meeting: some View {
        HStack(spacing: 8) {
            VoicePrint(peaks: (Self.peaks, Self.peaks), size: 28)
            VStack(alignment: .leading, spacing: 5) {
                Line(width: 48)
                Line(width: 32)
            }
        }
        .padding(8).background(Color(uiColor: .systemBackground), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.mine.opacity(0.5)))
    }
}

/// The meetings gather, and the bar below them opens around the record button.
private struct ReadyScene: View {
    let step: Int

    var body: some View {
        Phone(width: 228) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<3, id: \.self) { i in
                    let peaks = madeUpPeaks(64, Double(i) * 1.7)
                    HStack(spacing: 12) {
                        VoicePrint(peaks: (peaks, peaks), size: 32)
                        VStack(alignment: .leading, spacing: 7) {
                            Line(width: [128, 104, 140][i])
                            Line(width: [72, 88, 60][i])
                        }
                    }
                    .opacity(step > i ? 1 : 0).offset(y: step > i ? 0 : 12)
                }
                Spacer()
                HStack(spacing: 6) {
                    pages(step >= 4 ? ["waveform", "checklist"] : ["waveform"]).frame(maxWidth: .infinity, alignment: .trailing)
                    Image(systemName: "mic.fill").font(.headline).foregroundStyle(.white).frame(width: 48, height: 44).background(Ink.recordFill, in: .capsule)
                    Group { if step >= 4 { pages(["magnifyingglass", "gearshape"]).transition(.scale(scale: 0.3, anchor: .leading).combined(with: .opacity)) } }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16).padding(.top, 36).padding(.bottom, 16)
        }
    }

    private func pages(_ symbols: [String]) -> some View {
        HStack(spacing: 0) {
            ForEach(symbols, id: \.self) { Image(systemName: $0).font(.subheadline.weight(.medium)).foregroundStyle($0 == "waveform" ? Ink.mine : .primary).frame(width: 33, height: 44) }
        }
        .padding(.horizontal, 2).background(Color(uiColor: .systemBackground), in: .capsule)
    }
}
