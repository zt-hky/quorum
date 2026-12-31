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
    /// What a page of cards lies on.
    public static let backdrop = Tone(0xF5F5F6, 0x161617)

    // Text. The window itself has no colour. The user is slate and the others get soft tones of their own, everywhere.
    public static let mine = Tone(0x5F6673, 0xB4BAC6)
    public static let theirs = Tone(0x9C5A14, 0xE8B27A)
    public static let voices = [theirs, Tone(0x2E7D6B, 0x7CC9B5), Tone(0xA8487B, 0xE59BC2), Tone(0x5E7A1F, 0xB5CC7A)]
    /// Recording, and nothing else: the button that starts one, the dot while it runs, the button that ends it, the place of the sound.
    public static let record = Tone(0xD9302A, 0xF0544D)
    public static let warning = Tone(0x9A5B00, 0xF0B45C)
    public static let done = Tone(0x1F7A3A, 0x6FD08C)
    /// Smaller words beside the main ones: times, facts, hints. The grey macOS uses for this stays under 4.5:1 on white.
    public static let quiet = Tone(0x6B6B70, 0xA3A3A8)

    // Behind white text and symbols.
    /// Switches, ticks and the button that goes on.
    public static let fill = Tone(0x5C5C63, 0x6A6A72)
    public static let recordFill = Tone(0xD9302A, 0xD93A33)

    /// Bars of the waveform, which may be brighter than text: 3:1 is enough for a drawing.
    public static let theirBars = Tone(0xC98337, 0xDDA05F)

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
