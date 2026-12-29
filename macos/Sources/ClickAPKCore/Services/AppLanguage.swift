import Foundation

/// The app writes a dedicated preference domain. The sandboxed Finder preview
/// can read this one domain without access to history, ADB settings or devices.
public enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    private static let settings = UserDefaults(suiteName: "com.clickapk.installer.language")
    private static let key = "clickapk.language"

    public static var preference: AppLanguage {
        get { settings?.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system }
        set {
            settings?.set(newValue.rawValue, forKey: key)
            // A Quick Look extension can be running in a different process.
            settings?.synchronize()
        }
    }

    public func resolved(preferredLanguages: [String]) -> AppLanguage {
        guard self == .system else { return self }
        guard let first = preferredLanguages.first else { return .english }
        let code = first.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased()
        return code == "zh" || code == "yue" ? .simplifiedChinese : .english
    }

    public static var isChinese: Bool {
        preference.resolved(preferredLanguages: Locale.preferredLanguages) == .simplifiedChinese
    }

    public static var locale: Locale {
        Locale(identifier: isChinese ? "zh-Hans" : "en")
    }

    public static func refreshForPreview() {
        settings?.synchronize()
    }
}

/// Resolve at display time, without translating package labels or raw tool output.
public func L(_ zh: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
    AppLanguage.isChinese ? zh() : en()
}
