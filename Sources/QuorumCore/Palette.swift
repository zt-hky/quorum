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

    // Text. Violet is the user, and everything the user does here: what is chosen, ticked, linked and pressed. Everybody else is
    // amber, and told-apart voices of the other side get the next ones. The two are those of the app's icon.
    public static let mine = Tone(0x5B4FE9, 0xA59BFF)
    public static let theirs = Tone(0xA85400, 0xFFAE5C)
    public static let voices = [theirs, Tone(0x0B7A6E, 0x4FD8C4), Tone(0xC2317E, 0xFF8AC4), Tone(0x2C6CA6, 0x8ABCEB)]
    /// Recording, and nothing else: the button that starts one, the dot while it runs, the button that ends it, the place of the sound.
    public static let record = Tone(0xD9302A, 0xF0544D)
    public static let warning = Tone(0x9A5B00, 0xF0B45C)
    public static let done = Tone(0x1F7A3A, 0x6FD08C)
    /// Smaller words beside the main ones: times, facts, hints. The grey macOS uses for this stays under 4.5:1 on white.
    public static let quiet = Tone(0x6B6B70, 0xA3A3A8)

    // Behind white text and symbols.
    /// Switches, ticks and the button that goes on.
    public static let fill = Tone(0x5B4FE9, 0x5F52E8)
    public static let recordFill = Tone(0xD9302A, 0xD93A33)

    /// Bars of the waveform, which may be brighter than text: 3:1 is enough for a drawing.
    public static let theirBars = Tone(0xE07A1F, 0xFFAE5C)

    /// The light that shows an AI at work, in the colours people know from Siri. Never the only sign of it: words always say the same.
    public static let thinking = [Tone(0xFF6778, 0xFF7C8B), Tone(0xFFA45C, 0xFFB877), Tone(0xC07BF5, 0xCB92FF), Tone(0x6E8BFF, 0x8DA3FF), Tone(0x35BDEB, 0x5ACDF5)]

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
