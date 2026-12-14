import Foundation

/// One-time copy of app preferences from legacy bundle-ID domains into a
/// stable, bundle-ID-independent defaults suite.
///
/// Apple's `UserDefaults.standard` domain is keyed by `CFBundleIdentifier`. If
/// the bundle ID changes (or a build is installed under a different identity)
/// the new app starts with an empty defaults domain. This helper copies the
/// existing app keys into a named suite the first time the suite is used, so
/// preferences survive app replacements and identity changes.
public enum PreferencesMigration {
    public static let defaultMarkerKey = "nui.preferences.migrated.v1"

    /// Copies keys from `domainNames` into `target`, once.
    ///
    /// Keys already present in `target` are never overwritten. System-managed
    /// keys (window frames, WebKit state, and similar) are skipped.
    public static func migrate(
        into target: UserDefaults,
        fromDomains domainNames: [String],
        excludedPrefixes: [String] = ["NS", "Apple", "WebKit", "TB", "AK"],
        markerKey: String = defaultMarkerKey
    ) {
        guard !target.bool(forKey: markerKey) else { return }
        let source = UserDefaults.standard
        for domain in domainNames {
            guard let values = source.persistentDomain(forName: domain) else { continue }
            for (key, value) in values {
                guard key != markerKey else { continue }
                guard !excludedPrefixes.contains(where: { key.hasPrefix($0) }) else { continue }
                guard target.object(forKey: key) == nil else { continue }
                target.set(value, forKey: key)
            }
        }
        target.set(true, forKey: markerKey)
    }
}
