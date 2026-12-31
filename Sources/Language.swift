import AppKit

/// The interface comes in Thai and English. Both texts sit side by side in the code, so neither can go missing.
/// macOS picks the language from the Mac's preferred languages, or from the choice in the Chiffon menu.
enum Language {
    static let thai = (ProcessInfo.processInfo.environment["CHIFFON_LANG"] ?? Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("th")

    /// nil = follow the Mac.
    static var chosen: String? {
        get { UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
            .flatMap { ($0["AppleLanguages"] as? [String])?.first }.map { $0.hasPrefix("th") ? "th" : "en" } }
        set {
            if let v = newValue { UserDefaults.standard.set([v], forKey: "AppleLanguages") }
            else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        }
    }
}

func T(_ th: String, _ en: String) -> String { Language.thai ? th : en }
func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
