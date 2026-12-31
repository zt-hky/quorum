import Foundation

/// A key combination that works in every app.
public struct Shortcut: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public var rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1), option = Modifiers(rawValue: 2), shift = Modifiers(rawValue: 4), command = Modifiers(rawValue: 8)
    }

    /// The key by its place on the keyboard, as macOS numbers them.
    public var code: Int
    public var modifiers: Modifiers
    /// What is printed on the key.
    public var key: String

    public init(code: Int, modifiers: Modifiers, key: String) {
        self.code = code
        self.modifiers = modifiers
        self.key = key
    }

    public static let standard = Shortcut(code: 15, modifiers: [.control, .option], key: "R")

    /// "⌃⌥R", in the order of Apple's menus.
    public var label: String {
        [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].map { modifiers.contains($0) ? $1 : "" }.joined() + key
    }

    /// F1 to F20 may stand alone; any other key alone would be taken from the user's typing, and with ⇧ or ⌥ it still types something.
    public var isUsable: Bool {
        !key.isEmpty && (!modifiers.isDisjoint(with: [.control, .command]) || key.wholeMatch(of: #/F\d{1,2}/#) != nil)
    }

    /// The name of a key that prints nothing readable.
    public static func name(ofKey code: Int) -> String? {
        [36: "↩", 48: "⇥", 49: tr("Space"), 51: "⌫", 53: "⎋", 76: "⌤", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
         122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
         105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"][code]
    }
}
