import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case turkish = "tr"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return L10n.isTurkish ? "Sistem Dili (Otomatik)" : "System Language (Auto)"
        case .turkish: return "Türkçe"
        case .english: return "English"
        }
    }
}

/// Lightweight zero-dependency Turkish / English localization helper.
enum L10n {
    static var isTurkish: Bool {
        switch AppSettings.shared.appLanguage {
        case .turkish:
            return true
        case .english:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "en"
            return preferred.lowercased().hasPrefix("tr")
        }
    }

    static func tr(_ turkish: String, en english: String) -> String {
        isTurkish ? turkish : english
    }
}
