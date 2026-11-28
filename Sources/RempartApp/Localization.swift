import Foundation

/// Localizes a computed string. Literals passed straight to SwiftUI views
/// (`Text("…")`, `Button("…")`) are localized automatically; any text
/// built as a `String` (alerts, messages, ternaries) goes through here.
/// Translations live in Resources/<language>.lproj/Localizable.strings,
/// keyed by the English text.
func L(_ value: String.LocalizationValue) -> String {
    String(localized: value)
}

enum AppLocale {
    /// The UI language (the one macOS picked among en/fr) combined with the
    /// user's region, so dates and weekdays match the UI language while
    /// keeping the user's conventions (24-hour clock, etc.).
    static let current: Locale = {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let region = Locale.current.region?.identifier ?? "US"
        return Locale(identifier: "\(language)_\(region)")
    }()
}
