import QuorumCore
import SwiftUI

// The drawing of the tour: one stage with the same few things on it from the first page to the last. Thirty pieces are the sound around a
// phone, then its recording, the words that were said, the minutes, and the sound to hear again. The finger that turns the page moves them,
// so nothing is ever cut. They are drawn on a sheet of 320 by 320 points that is scaled to the room there is.

/// Where the tour stands between its pages, and since when it is on the nearest one.
@MainActor @Observable
final class Film {
    /// 1.5 is halfway between the second page and the third.
    private(set) var at: CGFloat
    @ObservationIgnored private(set) var arrived = Date.now
    /// When the user tapped the star of the drawing.
    @ObservationIgnored private(set) var stars: [Date] = []

    init(_ page: Tour.Page) { at = CGFloat(page.rawValue) }

    func move(to new: CGFloat) {
        // Who turns back finds a page as it was left, not at its beginning.
        if new.rounded() != at.rounded() { (arrived, stars) = (new > at ? .now : .now - 60, []) }
        at = new
    }

    func star() { if stars.count < 3 { stars.append(.now) } }
}

struct TourStage: View {
    let film: Film
    @Environment(\.accessibilityReduceMotion) private var still

    /// Where the star to tap is, for the button that lies over the drawing.
    static let star = CGPoint(x: 106, y: 268)
    static func scale(in size: CGSize) -> CGFloat { min(size.width / 320, size.height / 320, 1.3) }

    var body: some View {
        GeometryReader { area in
            Group {
                if still {
                    let page = film.at.rounded()
                    TourDrawing(at: page, since: 60, time: 0, stars: []).id(page).transition(.opacity).animation(.easeInOut(duration: 0.3), value: page)
                } else {
                    TimelineView(.animation) { now in
                        TourDrawing(at: film.at, since: now.date.timeIntervalSince(film.arrived), time: now.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600),
                                    stars: film.stars.map { now.date.timeIntervalSince($0) })
                    }
                }
            }
            .frame(width: 320, height: 320).scaleEffect(Self.scale(in: area.size)).frame(width: area.size.width, height: area.size.height)
        }
        // A drawing: its words do not grow, and VoiceOver reads those of the page.
        .dynamicTypeSize(.large).accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// The light behind the tour, in the colours of the page.
struct TourLight: View {
    let film: Film

    var body: some View {
        let at = min(max(film.at, 0), CGFloat(Self.colors.count - 1)), page = Int(at), next = min(page + 1, Self.colors.count - 1), part = Double(at) - Double(page)
        let c = (0..<3).map { Self.colors[page][$0].mix(with: Self.colors[next][$0], by: part) }
        // The middle of the light wanders with the page.
        let middle = Float(0.5 + 0.18 * sin(Double(at) * 1.7))
        MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [middle, 0.5], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                     colors: [c[0].opacity(0.30), c[0].opacity(0.16), c[1].opacity(0.28), c[2].opacity(0.16), c[0].opacity(0.24), c[1].opacity(0.16), .clear, .clear, .clear])
            .accessibilityHidden(true).allowsHitTesting(false)
    }

    private static let colors: [[Color]] = [
        [Ink.mine, Ink.theirs, Ink.of(Speaker.remote(2))], [Ink.record, Ink.theirs, Ink.mine], [Ink.mine, Ink.of(Speaker.remote(2)), Ink.theirs],
        [Ink.mine, Ink.of(Speaker.remote(3)), Ink.theirs], [Ink.theirs, Ink.mine, Ink.of(Speaker.remote(3))], [Ink.of(Speaker.remote(2)), Ink.mine, Ink.done], [Ink.mine, Ink.record, Ink.theirs],
    ]
}

/// From 0 to 1 without a jerk at either end.
private func eased(_ x: CGFloat) -> CGFloat {
    let x = min(max(x, 0), 1)
    return x * x * (3 - 2 * x)
}

private func between(_ a: CGFloat, _ b: CGFloat, _ part: CGFloat) -> CGFloat { a + (b - a) * part }

/// A thing that has a place on every page.
private struct Pose {
    var x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat
    /// Of a piece: how far it is turned. Of the phone: how round its corners are.
    var bend: CGFloat = 0
    var color = Ink.quiet
    var alpha: CGFloat = 1

    func toward(_ other: Pose, _ part: CGFloat) -> Pose {
        guard part > 0 else { return self }
        guard part < 1 else { return other }
        return Pose(x: between(x, other.x, part), y: between(y, other.y, part), width: between(width, other.width, part), height: between(height, other.height, part),
                    bend: between(bend, other.bend, part), color: color.mix(with: other.color, by: part), alpha: between(alpha, other.alpha, part))
    }
}

private struct TourDrawing: View {
    let at: CGFloat
    /// Seconds on the nearest page, seconds of the clock, and seconds since each star.
    let since: Double, time: Double
    let stars: [Double]

    private static let speakers = [Speaker.me, Speaker.remote(2), Speaker.remote(3)]
    private static let widths: [CGFloat] = [22, 14, 30, 18, 12, 26, 16, 24, 14, 20]
    private static let paper = Color(uiColor: .secondarySystemGroupedBackground)

    var body: some View {
        ZStack {
            mac
            phone
            sign("mic.fill", .white, size: 17).frame(width: 40, height: 40).background(Ink.recordFill, in: .circle).opacity(here(.meet)).position(x: 160, y: 164)
            record
            review
            ready
            Canvas { context, _ in
                for i in 0..<30 { draw(piece(i), in: context) }
                // What went to the Mac is still on the phone.
                let stays = here(.everywhere) * after(0.9)
                if stays > 0 { for i in 0..<30 { draw(onPhone(i), in: context, stays) } }
            }
            faces
            words
            writer
            everywhere
        }
        .frame(width: 320, height: 320)
    }

    // MARK: Time

    private var page: Tour.Page { Tour.Page(rawValue: min(max(Int(at.rounded()), 0), Tour.Page.allCases.count - 1)) ?? .meet }
    /// How much of a page is there: all at rest, nothing halfway to the next one.
    private func here(_ one: Tour.Page) -> CGFloat { eased(1 - abs(at - CGFloat(one.rawValue)) * 2) }
    /// The same for what the pieces do on a page: it stays done while the next one comes.
    private func done(_ one: Tour.Page, _ delay: Double, _ length: Double) -> CGFloat { page == one ? after(delay, length) : page.rawValue > one.rawValue ? 1 : 0 }
    /// From 0 to 1, `delay` seconds after the page came.
    private func after(_ delay: Double, _ length: Double = 0.55) -> CGFloat { eased((since - delay) / length) }

    /// The pose between two pages. Of many things each `delay` comes a little later than the one before.
    private func pose(delay: CGFloat = 0, _ on: (Tour.Page) -> Pose) -> Pose {
        let low = min(max(Int(at), 0), Tour.Page.allCases.count - 1), high = min(low + 1, Tour.Page.allCases.count - 1)
        return on(Tour.Page(rawValue: low)!).toward(on(Tour.Page(rawValue: high)!), eased((at - CGFloat(low)) * 1.4 - delay * 0.4))
    }

    // MARK: The pieces

    private func draw(_ piece: Pose, in context: GraphicsContext, _ alpha: CGFloat = 1) {
        guard piece.alpha * alpha > 0.01 else { return }
        var context = context
        context.translateBy(x: piece.x, y: piece.y)
        context.rotate(by: .radians(piece.bend))
        let box = CGRect(x: -piece.width / 2, y: -piece.height / 2, width: piece.width, height: piece.height)
        context.fill(Path(roundedRect: box, cornerRadius: min(piece.width, piece.height) / 2), with: .color(piece.color.opacity(piece.alpha * alpha)))
    }

    private func loud(_ i: Int) -> CGFloat { abs(sin(CGFloat(i) * 0.7) * sin(CGFloat(i) * 0.23 + 1)) }
    private func breath(_ i: Int) -> CGFloat { 0.78 + 0.22 * sin(time * 3.6 + Double(i) * 0.9) }

    private func piece(_ i: Int) -> Pose { pose(delay: CGFloat(i) / 30) { piece(i, on: $0) } }

    private func piece(_ i: Int, on page: Tour.Page) -> Pose {
        let line = i / 10, place = i % 10, voice = Ink.bars(of: Self.speakers[line])
        switch page {
        case .meet:
            // A ring that opens below and becomes a line.
            let angle = (CGFloat(i) - 14.5) / 30 * 2 * .pi, height = (12 + 34 * loud(i)) * breath(i), radius = 84 + height / 2
            return Pose(x: 160 + radius * sin(angle), y: 160 - radius * cos(angle), width: 6, height: height, bend: angle, color: voice)
        case .record:
            return Pose(x: 82 + CGFloat(i) * 5.4, y: 132, width: 3.4, height: (8 + 52 * loud(i + 3)) * breath(i), color: Ink.mine)
        case .words:
            let row = place / 5, width = Self.widths[(place + line * 3) % 10]
            let before = (row * 5..<place).reduce(CGFloat(0)) { $0 + Self.widths[($1 + line * 3) % 10] + 4.5 }
            // The word that is heard, as in the transcript.
            let isHeard = time > 0 && Int(time * 5) % 30 == i
            return Pose(x: 110 + before + width / 2, y: 74 + CGFloat(line) * 66 + CGFloat(row) * 15, width: width, height: 7, color: isHeard ? voice : Ink.quiet, alpha: isHeard ? 1 : 0.45)
        case .writer:
            let width = Self.widths[(place + line * 3) % 10]
            if line == 2 {
                // Words about what was decided and what is to do; then that itself stands there.
                let before = (place / 5 * 5..<place).reduce(CGFloat(0)) { $0 + Self.widths[($1 + 6) % 10] + 5 }
                return Pose(x: 82 + before + width / 2, y: place < 5 ? 168 : 212, width: width, height: 6, alpha: 0.45 * (1 - done(.writer, 0.9, 0.55)))
            }
            let row = i / 7, before = (row * 7..<i).reduce(CGFloat(0)) { $0 + Self.widths[($1 % 10 + $1 / 10 * 3) % 10] + 5 }
            return Pose(x: 54 + before + width / 2, y: 98 + CGFloat(row) * 15, width: width, height: 6, alpha: 0.45)
        case .review:
            let isPlayed = CGFloat(i) / 30 < played
            return Pose(x: 122 + CGFloat(i) * 3.4, y: 244, width: 2.2, height: 5 + 18 * loud(i + 3), color: voice, alpha: isPlayed ? 1 : 0.4)
        case .everywhere:
            let part = done(.everywhere, 0.5 + Double(i) * 0.022, 0.75)
            var flight = onPhone(i).toward(onMac(i), part)
            flight.y -= sin(.pi * part) * 58
            return flight
        case .ready:
            return Pose(x: 84 + CGFloat(place) * 3.2, y: 66 + CGFloat(line) * 52, width: 2, height: 5 + 24 * loud(i * 2 + 1), color: voice)
        }
    }

    private func onPhone(_ i: Int) -> Pose { Pose(x: 30 + CGFloat(i) * 2.2, y: 146, width: 1.5, height: 5 + 28 * loud(i + 3), color: Ink.bars(of: Self.speakers[i / 10])) }
    private func onMac(_ i: Int) -> Pose { Pose(x: 162 + CGFloat(i) * 4.4, y: 148, width: 2.8, height: 8 + 50 * loud(i + 3), color: Ink.bars(of: Self.speakers[i / 10])) }

    // MARK: The phone and the people

    /// The phone, which is the sheet of the minutes on their page.
    private var phone: some View {
        let body = pose { page in
            switch page {
            case .meet: Pose(x: 160, y: 160, width: 64, height: 122, bend: 16)
            case .record, .words, .review, .ready: Pose(x: 160, y: 160, width: 196, height: 316, bend: 36)
            case .writer: Pose(x: 160, y: 160, width: 260, height: 244, bend: 28, alpha: 0)
            case .everywhere: Pose(x: 62, y: 148, width: 102, height: 196, bend: 20)
            }
        }
        return RoundedRectangle(cornerRadius: body.bend, style: .continuous).fill(Self.paper).shadow(color: .black.opacity(0.12), radius: 22, y: 10)
            .overlay { RoundedRectangle(cornerRadius: body.bend, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 1.5) }
            .overlay(alignment: .top) { Capsule().fill(.black.opacity(0.85 * body.alpha)).frame(width: body.width * 0.28, height: body.width * 0.075).padding(.top, body.width * 0.06) }
            .frame(width: body.width, height: body.height).position(x: body.x, y: body.y)
    }

    /// Three people around the phone, then each beside their words.
    private var faces: some View {
        ForEach(0..<3, id: \.self) { i in
            let face = pose(delay: CGFloat(i) / 3) { page in
                let angle = (CGFloat(i) - 1) * 2 * .pi / 3
                let around = Pose(x: 160 + 146 * sin(angle), y: 164 - 146 * cos(angle), width: 1.15, height: 1)
                switch page {
                case .meet: return around
                // Into the phone, where their voices are.
                case .record: return Pose(x: 160, y: 132, width: 0.3, height: 1, alpha: 0)
                case .words: return Pose(x: 88, y: 80 + CGFloat(i) * 66, width: 0.9, height: 1)
                case .writer: return Pose(x: 78, y: 236, width: 0.4, height: 1, alpha: 0)
                case .review, .everywhere, .ready: return Pose(x: 88, y: 150, width: 0.4, height: 1, alpha: 0)
                }
            }
            Avatar(name: Sample.names[i], color: Ink.of(Self.speakers[i])).background(Self.paper, in: .circle).scaleEffect(face.width).opacity(face.alpha).position(x: face.x, y: face.y)
        }
    }

    // MARK: One page each

    /// A bar or a card of the app on the phone.
    private func floating(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Self.paper).shadow(color: .black.opacity(0.14), radius: 9, y: 3)
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.07)) }
    }

    private func sign(_ name: String, _ color: Color = .primary, size: CGFloat = 15) -> some View { Image(systemName: name).font(.system(size: size, weight: .semibold)).foregroundStyle(color) }

    private static let marks: [CGPoint] = [CGPoint(x: 184, y: 92), CGPoint(x: 126, y: 92), CGPoint(x: 220, y: 92), CGPoint(x: 155, y: 92)]

    /// Its time, and the buttons under the thumb. A star flies to its moment.
    private var record: some View {
        ZStack {
            HStack(spacing: 7) {
                Circle().fill(Ink.record).frame(width: 9, height: 9).opacity(0.6 + 0.4 * sin(time * 3))
                Text(clock(724 + min(since, 30))).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
            }
            .position(x: 160, y: 58)
            floating(32).frame(width: 164, height: 64).position(x: 160, y: 268)
            RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 17, height: 17).frame(width: 50, height: 50).background(Ink.recordFill, in: .circle).position(x: 160, y: 268)
            sign("star.fill", Ink.warning, size: 20).scaleEffect(1 + 0.3 * sin(.pi * after(0.9, 0.4))).position(TourStage.star)
            sign("square.and.pencil", Ink.mine, size: 19).position(x: 214, y: 268)
            let flights = [since - 1.1] + stars
            ForEach(Array(flights.enumerated()), id: \.offset) { i, seconds in
                let part = eased(seconds / 0.6), from = TourStage.star, to = Self.marks[i]
                sign("star.fill", Ink.warning, size: 13).scaleEffect(between(1.5, 1, part)).opacity(seconds > 0 ? 1 : 0)
                    .position(x: between(from.x, to.x, part) + sin(.pi * part) * 26, y: between(from.y, to.y, part))
            }
            Tag(text: clock(725), symbol: "star.fill", color: Ink.warning).scaleEffect(between(0.7, 1, after(1.6))).opacity(after(1.6)).position(x: 160, y: 196)
        }
        .opacity(here(.record))
    }

    private var words: some View {
        Tag(text: tr("Without internet"), symbol: "wifi.slash", color: Ink.done).scaleEffect(between(0.7, 1, after(0.7))).opacity(here(.words) * after(0.7)).position(x: 160, y: 284)
    }

    /// The words go through an AI and are minutes behind it.
    private var writer: some View {
        ZStack {
            let passing = eased(1 - abs(at - 2.5) * 2.4), isDone = after(1.7, 0.35)
            ThinkingMark(size: 92).scaleEffect(between(0.5, 1, passing)).opacity(passing).position(x: 160, y: 160)
            Group {
                HStack {
                    Text(tr("Minutes")).font(.headline)
                    Spacer()
                    ZStack {
                        ThinkingMark(size: 18).opacity(1 - isDone)
                        sign("checkmark.circle.fill", Ink.done, size: 18).scaleEffect(between(0.4, 1, isDone)).opacity(isDone)
                    }
                }
                .frame(width: 212).position(x: 160, y: 66)
                HStack(spacing: 9) {
                    sign("checkmark.seal.fill", Ink.done)
                    Text(tr("Open on Saturday")).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Text(clock(72)).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Ink.quiet).padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary.opacity(0.6), in: .capsule)
                }
                .frame(width: 212).offset(y: between(10, 0, after(0.9))).opacity(after(0.9)).position(x: 160, y: 168)
                HStack(alignment: .top, spacing: 9) {
                    sign("circle", Ink.quiet)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("Order the sign"))
                        Tag(text: Sample.names[2], symbol: "person.fill", color: Ink.of(Speaker.remote(3)))
                    }
                    Spacer()
                }
                .frame(width: 212).offset(y: between(10, 0, after(1.2))).opacity(after(1.2)).position(x: 160, y: 224)
            }
            .font(.subheadline.weight(.medium)).opacity(here(.writer))
        }
    }

    private var played: CGFloat { 0.22 + min(since, 20) * 0.028 }

    /// Its three pages pass by, and below them the sound plays.
    private var review: some View {
        ZStack {
            // To the words, to the notes, and back to the words.
            let turn = after(0.9) + after(2.2) - after(3.8)
            Capsule().fill(Ink.hover).frame(width: 156, height: 34).position(x: 160, y: 52)
            Capsule().fill(Self.paper).shadow(color: .black.opacity(0.1), radius: 3, y: 1).frame(width: 50, height: 28).position(x: 109 + 51 * turn, y: 52)
            ForEach(0..<3, id: \.self) { i in
                sign(["doc.text", "quote.bubble", "pencil.line"][i], abs(turn - CGFloat(i)) < 0.5 ? Ink.mine : .primary, size: 13).position(x: 109 + 51 * CGFloat(i), y: 52)
            }
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 12) { ForEach(0..<4, id: \.self) { row(i, $0) } }.frame(width: 156, alignment: .leading).offset(x: (CGFloat(i) - turn) * 192)
                }
            }
            .frame(width: 192, height: 124).clipped().position(x: 160, y: 138)
            floating(25).frame(width: 180, height: 88).position(x: 160, y: 262)
            sign("pause.fill", .white, size: 12).frame(width: 30, height: 30).background(Ink.fill, in: .circle).position(x: 93, y: 244)
            Capsule().fill(Ink.record).frame(width: 1.8, height: 28).position(x: 121 + 100 * played, y: 244)
            let marked = after(2.9, 0.35)
            sign("star.fill", Ink.theirs, size: 9).scaleEffect(between(2.2, 1, marked)).opacity(marked).position(x: 121 + 100 * (0.22 + 2.9 * 0.028), y: 225)
            Text(verbatim: "\(1.5.formatted(.number.locale(L10n.locale)))×").font(.system(size: 13, weight: .bold)).foregroundStyle(Ink.mine).position(x: 93, y: 286)
            sign("gobackward.10", size: 14).position(x: 127, y: 286)
            sign("goforward.10", size: 14).position(x: 160, y: 286)
            sign("star.fill", Ink.warning, size: 14).scaleEffect(1 + 0.45 * sin(.pi * after(2.6, 0.5))).position(x: 193, y: 286)
            sign("square.and.pencil", Ink.mine, size: 14).position(x: 227, y: 286)
        }
        .opacity(here(.review))
    }

    /// Minutes, words or notes, as lines.
    private func row(_ page: Int, _ i: Int) -> some View {
        HStack(spacing: 8) {
            switch page {
            case 0: sign(["text.alignleft", "checkmark.seal.fill", "circle", "circle"][i], i == 0 ? Ink.mine : i == 1 ? Ink.done : Ink.quiet, size: 12).frame(width: 16)
            case 1: Circle().fill(Ink.of(Self.speakers[i % 3]).opacity(0.3)).frame(width: 16, height: 16)
            default: sign(i % 2 == 0 ? "star.fill" : "pencil", i % 2 == 0 ? Ink.warning : Ink.mine, size: 11).frame(width: 16)
            }
            Capsule().fill(Ink.quiet.opacity(0.35)).frame(width: [118, 92, 106, 78][(i + page) % 4], height: 6)
        }
        .frame(height: 18)
    }

    private var mac: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11).fill(Self.paper).shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.12), lineWidth: 1.5) }.frame(width: 168, height: 114).position(x: 226, y: 148)
            HStack(spacing: 4) { ForEach([Ink.record, Ink.theirs, Ink.done], id: \.self) { Circle().fill($0.opacity(0.7)).frame(width: 5, height: 5) } }.position(x: 160, y: 101)
            Capsule().fill(.primary.opacity(0.22)).frame(width: 190, height: 7).position(x: 226, y: 211)
        }
        .offset(x: 70 * (1 - here(.everywhere))).opacity(here(.everywhere))
    }

    private var everywhere: some View {
        ZStack {
            sign("icloud.fill", Ink.of(Speaker.remote(2)), size: 24).scaleEffect(between(0.5, 1, after(0.3))).opacity(after(0.3)).position(x: 146, y: 50)
            let places = [("Notion", "doc.text.fill", Ink.mine), (tr("Apple Notes"), "note.text", Ink.warning), (tr("Reminders"), "checklist", Ink.done)]
            HStack(spacing: 7) {
                ForEach(Array(places.enumerated()), id: \.offset) { i, place in
                    let part = after(1.6 + Double(i) * 0.14)
                    Tag(text: place.0, symbol: place.1, color: place.2).fixedSize().offset(y: between(-18, 0, part)).opacity(part)
                }
            }
            .position(x: 160, y: 282)
        }
        .opacity(here(.everywhere))
    }

    /// The meetings, and the bar below them, which gets its full size.
    private var ready: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let part = after(0.1 + Double(i) * 0.12)
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(Ink.quiet.opacity(0.45)).frame(width: [104, 84, 96][i], height: 7)
                    Capsule().fill(Ink.quiet.opacity(0.25)).frame(width: [58, 72, 46][i], height: 6)
                }
                .frame(width: 112, alignment: .leading).offset(x: between(14, 0, part)).opacity(part).position(x: 184, y: 66 + CGFloat(i) * 52)
            }
            ZStack {
                let pulse = CGFloat(time.truncatingRemainder(dividingBy: 1.8) / 1.8)
                floating(24).frame(width: 176, height: 46)
                Capsule().fill(Ink.chosen).frame(width: 30, height: 32).offset(x: -68)
                sign("waveform", Ink.mine, size: 14).offset(x: -68)
                sign("checklist", size: 14).offset(x: -38)
                Capsule().strokeBorder(Ink.record, lineWidth: 2).frame(width: 42, height: 36).scaleEffect(1 + 0.5 * pulse).opacity(time > 0 ? Double(1 - pulse) * 0.6 : 0)
                sign("mic.fill", .white).frame(width: 42, height: 36).background(Ink.recordFill, in: .capsule)
                sign("magnifyingglass", size: 14).offset(x: 38)
                sign("gearshape", size: 14).offset(x: 68)
            }
            .scaleEffect(between(0.74, 1, after(0.9)), anchor: .bottom).position(x: 160, y: 284)
        }
        .opacity(here(.ready))
    }
}
