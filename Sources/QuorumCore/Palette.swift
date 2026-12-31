import Foundation

/// The colours of the app as numbers, so that a test can hold them to a contrast of 4.5:1 against the page.
public enum Palette {
    /// 0xRRGGBB for the light and the dark appearance.
    public struct Tone: Sendable, Equatable {
        public let light: Int, dark: Int
        public init(_ light: Int, _ dark: Int) {
            self.light = light
            self.dark = dark
        }
    }

    /// What the text of a page stands on.
    public static let paper = Tone(0xFFFFFF, 0x1E1E1E)

    // Text. The user is violet and everybody else amber, everywhere; told-apart voices of the other side get the next ones.
    public static let mine = Tone(0x5B4FE9, 0xA59BFF)
    public static let theirs = Tone(0xA85400, 0xFFAE5C)
    public static let voices = [theirs, Tone(0x0B7A6E, 0x4FD8C4), Tone(0xC2317E, 0xFF8AC4), Tone(0x2F7A17, 0x93DB74)]
    /// Only the dot that says a recording runs. Buttons are violet, also those that start and stop one.
    public static let record = Tone(0xD52B2E, 0xF04A4D)
    public static let warning = Tone(0xA55200, 0xFFB35C)
    public static let done = Tone(0x1F7A3A, 0x6FD08C)
    /// Smaller words beside the main ones: times, facts, hints. The grey macOS uses for this stays under 4.5:1 on white.
    public static let quiet = Tone(0x6B6B6B, 0xA3A3A3)

    // Behind white text and symbols.
    public static let fill = Tone(0x5B4FE9, 0x5F52E8)

    /// Bars of the waveform, which may be brighter than text: 3:1 is enough for a drawing.
    public static let theirBars = Tone(0xE07A1F, 0xFFAE5C)

    /// Bars that float over the page, such as the player: a breath of violet sets them off from white paper. Dark only at night.
    public static let bar = Tone(0xF4F2FE, 0x2B2939)
    /// The two colours of a call as light in a corner of the window, never behind text without a page under it.
    public static let glowMine = Tone(0xC9C3FF, 0x3B3277), glowTheirs = Tone(0xFFDDB0, 0x5A3A14)

    /// Contrast of two colours as WCAG 2 counts it, from 1 to 21.
    public static func contrast(_ a: Int, _ b: Int) -> Double {
        func light(_ hex: Int) -> Double {
            func part(_ shift: Int) -> Double {
                let v = Double(hex >> shift & 255) / 255
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
        }
        let (x, y) = (light(a), light(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
