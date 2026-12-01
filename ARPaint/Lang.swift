import Foundation

/// 表示言語（"ja" / "en"）。初回はiPhoneの言語設定に合わせる
enum Lang {
    static let key = "lang"

    static func registerDefault() {
        guard UserDefaults.standard.string(forKey: key) == nil else { return }
        let first = Locale.preferredLanguages.first ?? "ja"
        UserDefaults.standard.set(first.hasPrefix("ja") ? "ja" : "en", forKey: key)
    }

    static var isEnglish: Bool { UserDefaults.standard.string(forKey: key) == "en" }
}

/// 日本語と英語の文言から、今の言語の方を返す
func tr(_ ja: String, _ en: String) -> String { Lang.isEnglish ? en : ja }
