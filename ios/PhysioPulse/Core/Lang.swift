import Foundation
import Observation

/// The app's language: Portuguese (pt-PT) by default, English on request (CLAUDE.md rule 2).
enum Lang: String, CaseIterable, Identifiable {
    case pt, en
    var id: String { rawValue }
    var name: String { self == .pt ? "Português" : "English" }
    /// What the server gets in Accept-Language (it answers its error messages in this language).
    var header: String { self == .pt ? "pt-PT" : "en" }
    var locale: Locale { Locale(identifier: self == .pt ? "pt_PT" : "en_GB") }
}

/// Preferences kept on this iPhone (not secret).
@Observable
final class Prefs {
    static let shared = Prefs()
    private var stored: Lang
    var lang: Lang {
        get { stored }
        set { stored = newValue; UserDefaults.standard.set(newValue.rawValue, forKey: "lang") }
    }
    private init() {
        stored = Lang(rawValue: UserDefaults.standard.string(forKey: "lang") ?? "") ?? .pt
    }
}

/// Every user-facing string goes through here: L("Português", "English").
/// Portuguese uses sentence case; English buttons and menu items use Title Case.
/// Reading `Prefs.shared.lang` inside a view's body makes the view follow a language change.
func L(_ pt: String, _ en: String) -> String {
    Prefs.shared.lang == .en ? en : pt
}
