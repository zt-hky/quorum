import Foundation
import os

/// The language of the app. English texts are the keys; `Resources/Localization/<language>.lproj` holds the others, so a new language is
/// one more folder.
public enum L10n {
    private struct Choice {
        // Reading texts from a bundle is safe on any thread.
        nonisolated(unsafe) var bundle = Bundle.main
        var locale = Locale.current
    }
    /// Texts are asked for on every thread, while the user may change the language on the main one.
    private static let choice = OSAllocatedUnfairLock(initialState: Choice())
    public static var locale: Locale { choice.withLock { $0.locale } }

    /// Languages the app has texts for, each by its own name.
    public static var languages: [(code: String, name: String)] {
        Bundle.main.localizations.filter { $0 != "Base" }.sorted().map { code in
            let name = Locale(identifier: code).localizedString(forLanguageCode: code) ?? code
            return (code, name.prefix(1).uppercased() + name.dropFirst())
        }
    }

    /// The language the texts are in now.
    public static var language: String { locale.language.languageCode?.identifier ?? "en" }

    /// Empty follows macOS.
    public static func use(_ language: String) {
        let code = language.isEmpty ? Bundle.main.preferredLocalizations.first ?? "en" : language
        choice.withLock {
            $0.bundle = Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init) ?? .main
            // The user's own region decides how English dates look; a language they do not use brings its own.
            $0.locale = Locale.current.language.languageCode?.identifier == code ? .current : Locale(identifier: code)
        }
    }

    static func text(_ key: String) -> String { choice.withLockUnchecked { $0.bundle }.localizedString(forKey: key, value: nil, table: nil) }

    /// "Vietnamese", in the language of the app or in `locale`.
    public static func name(of language: String, in locale: Locale = L10n.locale) -> String {
        let name = locale.localizedString(forLanguageCode: language) ?? language
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

/// A text with its values set apart: `"Sent to \(name)"` has the key "Sent to %@".
public struct Phrase: ExpressibleByStringInterpolation {
    public struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        public init(literalCapacity _: Int, interpolationCount _: Int) {}
        public mutating func appendLiteral(_ s: String) { key += s }
        public mutating func appendInterpolation(_ value: some Any) {
            key += "%@"
            values.append("\(value)")
        }
    }

    let key: String, values: [String]
    public init(stringLiteral value: String) { (key, values) = (value, []) }
    public init(stringInterpolation i: StringInterpolation) { (key, values) = (i.key, i.values) }
}

/// The text in the language of the app.
public func tr(_ phrase: Phrase) -> String {
    let text = L10n.text(phrase.key)
    guard !phrase.values.isEmpty else { return text }
    var out = "", rest = text[...], values = phrase.values[...]
    while let value = values.first, let mark = rest.range(of: "%@") {
        out += rest[..<mark.lowerBound] + value
        rest = rest[mark.upperBound...]
        values = values.dropFirst()
    }
    return out + rest
}

extension Date {
    /// "Thứ Tư 30/12/2026, 23:09"
    public var long: String {
        let style = Date.FormatStyle(locale: L10n.locale)
        let day = formatted(style.weekday(.wide))
        return "\(day.prefix(1).uppercased() + day.dropFirst()) \(formatted(style.day().month(.twoDigits).year())), \(time)"
    }

    public var time: String { formatted(Date.FormatStyle(locale: L10n.locale).hour().minute()) }
}
