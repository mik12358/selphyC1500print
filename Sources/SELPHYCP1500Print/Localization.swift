import Foundation
import Observation

/// Interface languages. English is the default; the others can be selected in the app.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case italian = "it"
    case german = "de"
    case french = "fr"
    case spanish = "es"

    var id: String { rawValue }

    /// Shown in the language picker, always in the language's own name.
    var nativeName: String {
        switch self {
        case .english: "English"
        case .italian: "Italiano"
        case .german: "Deutsch"
        case .french: "Français"
        case .spanish: "Español"
        }
    }

    /// The translations of the English texts (nil for English itself).
    var table: [String: String]? {
        switch self {
        case .english: nil
        case .italian: ItalianStrings.table
        case .german: GermanStrings.table
        case .french: FrenchStrings.table
        case .spanish: SpanishStrings.table
        }
    }

    var locale: Locale { Locale(identifier: rawValue) }
}

/// Holds the language currently used by `tr`. The keys of the translation tables are the
/// English texts, so English needs no table and a missing translation falls back to English.
///
/// Observable: every view that calls `tr`, `trf` or `trn` while it is drawn reads `language`, so
/// it is redrawn when the language changes, and only those views. Usable from any thread (the
/// value is guarded by a lock; the observation registrar is thread-safe).
final class Localizer: Observable, Sendable {
    static let shared = Localizer()

    private let current = Guarded(AppLanguage.english)
    private let registrar = ObservationRegistrar()

    var language: AppLanguage {
        get {
            registrar.access(self, keyPath: \.language)
            return current.withLock { $0 }
        }
        set {
            guard newValue != current.withLock({ $0 }) else { return }
            registrar.withMutation(of: self, keyPath: \.language) {
                current.withLock { $0 = newValue }
            }
        }
    }

    func translate(_ key: String) -> String {
        language.table?[key] ?? key
    }
}

/// Translates a fixed interface text (the English text is the key).
func tr(_ key: String) -> String {
    Localizer.shared.translate(key)
}

/// Translates a text with `String(format:)` placeholders (%@, %d, %.1f); numbers follow the
/// decimal separator of the selected language.
func trf(_ key: String, _ args: CVarArg...) -> String {
    String(format: Localizer.shared.translate(key), locale: Localizer.shared.language.locale, arguments: args)
}

/// Figures shown in the interface, in a `String(format:)` pattern with no words to translate: the decimal
/// separator is that of the selected language, as in the texts of `trf`.
func localized(_ format: String, _ args: CVarArg...) -> String {
    String(format: format, locale: Localizer.shared.language.locale, arguments: args)
}

/// A measured value with two decimals, or a dash when there is none.
func twoDecimals(_ value: Double?) -> String { value.map { localized("%.2f", $0) } ?? "–" }

extension Date {
    /// The date and time in the language of the interface (not that of the Mac).
    func localized(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: Localizer.shared.language.locale))
    }
}

/// Picks the singular or plural key for `count`. `args` are the other placeholders; for the
/// plural key the count itself is passed first (`%d`).
func trn(_ count: Int, one: String, other: String, _ args: CVarArg...) -> String {
    let key = count == 1 ? one : other
    let all: [CVarArg] = count == 1 ? args : [Int32(count)] + args
    return String(format: Localizer.shared.translate(key), locale: Localizer.shared.language.locale, arguments: all)
}
