import QuorumCore
import SwiftUI

// What shows that an AI is at work. The app has no colour of its own, so a light that changes its colours means this and nothing
// else, and it goes out when the work ends. It is made after Siri, whose own effect macOS offers to nobody (looked for in the SDK of
// macOS 26.5). Core Animation moves it: the app draws no frames, however long a meeting takes.

/// The ball of colours that stands for an AI at work, and rests while it has nothing to do.
struct ThinkingMark: View {
    var size: CGFloat = 14
    var isOn = true

    var body: some View {
        Group {
            if isOn { ThinkingLight(form: .orb) } else { Circle().strokeBorder(Ink.quiet, lineWidth: 1.5) }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Words about what an AI does now, with a light that passes over them. They stay readable without it.
struct ThinkingText: View {
    let text: String

    var body: some View {
        Text(text).overlay { ThinkingLight(form: .sweep).mask { Text(text) }.accessibilityHidden(true) }
    }
}

/// How far the AI is; the whole width when nobody knows.
struct ThinkingBar: View {
    let fraction: Double?

    var body: some View {
        GeometryReader { area in
            ThinkingLight(form: .band)
                .mask(alignment: .leading) { Capsule().frame(width: max(area.size.width * min(fraction ?? 1, 1), 3)) }
                .opacity(fraction == nil ? 0.6 : 1)
                .background(.primary.opacity(0.08), in: .capsule)
                .animation(Motion.spring, value: fraction)
        }
        .frame(height: 3).accessibilityHidden(true)
    }
}

/// Lines that stand where the words will, with the light running through them.
struct ThinkingPage: View {
    private static let lines: [CGFloat] = [0.94, 1, 0.62, 0, 0.34, 0.88, 0.97, 0.45, 0, 0.28, 0.8, 0.7]

    var body: some View {
        let lines = GeometryReader { area in
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.lines.indices, id: \.self) { i in Capsule().frame(width: area.size.width * Self.lines[i], height: 9) }
            }
        }
        lines.foregroundStyle(.primary.opacity(0.07))
            .overlay { ThinkingLight(form: .sweep).opacity(0.55).mask { lines } }
            .frame(height: CGFloat(Self.lines.count) * 21).accessibilityHidden(true)
    }
}

/// The light itself.
struct ThinkingLight {
    enum Form: Equatable {
        /// Colours that flow through a bar.
        case band
        /// A gleam that passes over words, then a pause.
        case sweep
        /// Around the edge of a card with corners of this radius.
        case ring(CGFloat)
        /// A ball of colours that turn in each other.
        case orb
    }
    let form: Form

    #if os(macOS)
        fileprivate typealias Base = NSView
    #else
        fileprivate typealias Base = UIView
    #endif

    fileprivate final class LightView: Base {
        private let form: Form
        private let light = CAGradientLayer(), second = CAGradientLayer(), gleam = CAGradientLayer()
        private var laid = CGSize.zero

        init(_ form: Form) {
            self.form = form
            super.init(frame: .zero)
            #if os(macOS)
                wantsLayer = true
            #else
                isUserInteractionEnabled = false
                registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: LightView, _) in view.shine() }
            #endif
            stage.masksToBounds = true
            stage.addSublayer(light)
            if form == .orb { [second, gleam].forEach { stage.addSublayer($0) } }
            if case .ring = form { stage.addSublayer(second) }
        }

        required init?(coder _: NSCoder) { fatalError() }

        #if os(macOS)
            private var stage: CALayer { layer! }
            /// Core Animation counts from the bottom here.
            private static func y(_ height: CGFloat) -> CGFloat { height }

            override func hitTest(_: NSPoint) -> NSView? { nil }

            override func layout() {
                super.layout()
                fit()
            }

            override func viewDidChangeEffectiveAppearance() {
                super.viewDidChangeEffectiveAppearance()
                shine()
            }

            private var colors: [CGColor] {
                var colors: [CGColor] = []
                effectiveAppearance.performAsCurrentDrawingAppearance { colors = Ink.thinking.map { NSColor($0).cgColor } }
                return colors
            }
        #else
            private var stage: CALayer { layer }
            private static func y(_ height: CGFloat) -> CGFloat { 1 - height }

            override func layoutSubviews() {
                super.layoutSubviews()
                fit()
            }

            private var colors: [CGColor] { Ink.thinking.map { UIColor($0).resolvedColor(with: traitCollection).cgColor } }
        #endif

        /// Laid out anew, the light would jump back to where it began.
        private func fit() { if laid != bounds.size { shine() } }

        private func shine() {
            let size = bounds.size
            laid = size
            guard size.width > 0, size.height > 0 else { return }
            let colors = colors
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            (light.startPoint, light.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            switch form {
            case .band:
                // Twice as wide as the bar and the same in both halves, so that the end of a round looks like its beginning.
                light.frame = CGRect(x: 0, y: 0, width: size.width * 2, height: size.height)
                light.colors = colors + colors + colors.prefix(1)
                move("transform.translation.x", from: -size.width, to: 0, seconds: 3)
            case .sweep:
                let width = max(size.width * 0.5, 80), clear = CGColor(gray: 0, alpha: 0)
                light.frame = CGRect(x: -width, y: 0, width: width, height: size.height)
                light.colors = [clear] + colors + [clear]
                move("transform.translation.x", from: 0, to: size.width + 2 * width, seconds: 2.8)
            case .ring(let radius):
                swirl(colors, side: hypot(size.width, size.height), seconds: 6)
                stage.mask = edge(radius)
            case .orb:
                swirl(colors, side: max(size.width, size.height), seconds: 4)
                stage.cornerRadius = min(size.width, size.height) / 2
                // Lit from above, as a ball is.
                gleam.type = .radial
                (gleam.startPoint, gleam.endPoint) = (CGPoint(x: 0.4, y: Self.y(0.68)), CGPoint(x: 0.95, y: Self.y(0.1)))
                gleam.frame = bounds
                gleam.colors = [CGColor(gray: 1, alpha: 0.85), CGColor(gray: 1, alpha: 0)]
            }
        }

        /// Two wheels of colour that turn against each other, so that it flows and never looks like a wheel.
        private func swirl(_ colors: [CGColor], side: CGFloat, seconds: Double) {
            for (layer, colors, middle, turns, share) in [(light, colors, CGPoint(x: 0.5, y: 0.5), 1.0, Float(1)), (second, colors.reversed(), CGPoint(x: 0.42, y: 0.56), -0.6, 0.55)] {
                layer.type = .conic
                (layer.startPoint, layer.endPoint) = (middle, CGPoint(x: middle.x, y: 0))
                layer.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
                layer.colors = colors + colors.prefix(1)
                layer.opacity = share
                move("transform.rotation.z", from: 0, to: 2 * CGFloat.pi * (turns < 0 ? -1 : 1), seconds: seconds / abs(turns), on: layer)
            }
        }

        /// A sharp line and wider ones that fade inwards. A blur would be worked out again for every frame.
        private func edge(_ radius: CGFloat) -> CALayer {
            let all = CALayer()
            all.frame = bounds
            for (width, strength) in [(1.5, 1), (3, 0.3), (6, 0.18), (10, 0.12), (15, 0.08), (21, 0.05)] as [(CGFloat, Float)] {
                let line = CAShapeLayer()
                line.path = CGPath(roundedRect: bounds, cornerWidth: min(radius, bounds.width / 2), cornerHeight: min(radius, bounds.height / 2), transform: nil)
                line.fillColor = nil
                line.strokeColor = CGColor(gray: 0, alpha: 1)
                // Half of it lies outside of the card.
                line.lineWidth = width * 2
                line.opacity = strength
                all.addSublayer(line)
            }
            return all
        }

        private func move(_ path: String, from: CGFloat, to: CGFloat, seconds: Double, on layer: CALayer? = nil) {
            let layer = layer ?? light
            layer.removeAllAnimations()
            guard !Motion.isReduced else { return }
            let animation = CABasicAnimation(keyPath: path)
            (animation.fromValue, animation.toValue, animation.duration) = (from, to, seconds)
            animation.repeatCount = .infinity
            // It goes on where it was when the window comes back.
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: "move")
        }
    }
}

#if os(macOS)
    extension ThinkingLight: NSViewRepresentable {
        func makeNSView(context _: Context) -> NSView { LightView(form) }
        func updateNSView(_: NSView, context _: Context) {}
    }
#else
    extension ThinkingLight: UIViewRepresentable {
        func makeUIView(context _: Context) -> UIView { LightView(form) }
        func updateUIView(_: UIView, context _: Context) {}
    }
#endif
