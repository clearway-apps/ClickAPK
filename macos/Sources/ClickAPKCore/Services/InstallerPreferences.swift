import Foundation

/// Both product names use the same preference keys and ClickAPK history directory.
package enum InstallerPreferences {
    package static let customADBPath = "clickapk.customADBPath"
    package static let preferBundledADB = "clickapk.preferBundledADB"
    package static let replaceExisting = "clickapk.replaceExisting"
    package static let allowDowngrade = "clickapk.allowDowngrade"
    package static let allowTestPackages = "clickapk.allowTestPackages"
    package static let grantRuntimePermissions = "clickapk.grantRuntimePermissions"
    package static let autoLaunchAfterInstall = "clickapk.autoLaunchAfterInstall"
    package static let enableNotifications = "clickapk.enableNotifications"
    package static let recentWireless = "clickapk.recentWirelessEndpoints"

    private static let domain = "com.clickapk.installer"
    private static let previousDomain = "com.clickandroid.installer"
    private static let marker = "clickapk.migratedClickAndroidSettings"

    package static func migrateLegacySettings(in defaults: UserDefaults) {
        guard Bundle.main.bundleIdentifier == domain else { return }
        let current = defaults.persistentDomain(forName: domain) ?? [:]
        let previous = defaults.persistentDomain(forName: previousDomain) ?? [:]
        guard let changes = migration(current: current, previous: previous) else { return }
        for (key, value) in changes { defaults.set(value, forKey: key) }
        defaults.set(true, forKey: marker)
    }

    /// ClickAndroid may be newer than an earlier ClickAPK installation. Import only known
    /// settings once, even when a previous value is false or a deliberately cleared list.
    package static func migration(current: [String: Any], previous: [String: Any]) -> [String: Any]? {
        guard current[marker] == nil else { return nil }
        let keys = [customADBPath, preferBundledADB, replaceExisting, allowDowngrade,
                    allowTestPackages, grantRuntimePermissions, autoLaunchAfterInstall,
                    enableNotifications, recentWireless]
        return previous.filter { keys.contains($0.key) }
    }
}
