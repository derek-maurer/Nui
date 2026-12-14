import Foundation
import NuiCore

/// Stable app preference storage that does not depend on the bundle identifier.
///
/// `UserDefaults.standard` lives in a per-bundle-ID domain, so replacing the
/// app with a build under a different identity (or renaming the bundle ID)
/// starts with empty preferences. All of Nui's settings live in this named
/// suite instead. On first use the suite is seeded from the current standard
/// domain and the legacy `com.morphdev.OpenNativeUI` domain.
///
/// UI tests and the screenshot harness run the same app binary, so they must
/// use isolated preferences, Keychain service, and Application Support folder.
/// Otherwise `--ui-testing-reset` or `--snapshot-appearance` would modify the
/// settings of the installed app.
///
/// Do not rename `suiteName` or the keychain service in
/// `KeychainCredentialStore`; they are persistence contracts for existing
/// installs.
enum NuiPreferences {
    enum StorageMode {
        case standard
        case uiTesting
        case snapshot
    }

    static let mode: StorageMode = {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--snapshot") {
            return .snapshot
        }
        if arguments.contains("--ui-testing") || arguments.contains("--ui-testing-reset") {
            return .uiTesting
        }
        return .standard
    }()

    static var isAutomation: Bool {
        mode != .standard
    }

    static let legacyDomainNames = ["com.morphdev.OpenNativeUI"]

    static var suiteName: String {
        switch mode {
        case .standard:
            "com.morphdev.nui.preferences"
        case .uiTesting:
            "com.morphdev.nui.preferences.uitests"
        case .snapshot:
            "com.morphdev.nui.preferences.snapshot"
        }
    }

    static var keychainServiceName: String {
        switch mode {
        case .standard:
            "com.morphdev.nui.native-secrets"
        case .uiTesting:
            "com.morphdev.nui.native-secrets.uitests"
        case .snapshot:
            "com.morphdev.nui.native-secrets.snapshot"
        }
    }

    static var supportFolderName: String {
        switch mode {
        case .standard:
            "Nui"
        case .uiTesting:
            "NuiTesting"
        case .snapshot:
            "NuiSnapshotTesting"
        }
    }

    static func makeKeychainStore() -> KeychainCredentialStore {
        KeychainCredentialStore(
            service: keychainServiceName,
            legacyServices: isAutomation
                ? []
                : KeychainCredentialStore.defaultLegacyServices
        )
    }

    // UserDefaults is thread-safe; Swift 6 only lacks a Sendable conformance.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        guard !isAutomation else {
            if mode == .snapshot
                || ProcessInfo.processInfo.arguments.contains("--ui-testing-reset") {
                defaults.removePersistentDomain(forName: suiteName)
            }
            return defaults
        }
        var domains: [String] = []
        if let bundleID = Bundle.main.bundleIdentifier {
            domains.append(bundleID)
        }
        domains.append(contentsOf: legacyDomainNames)
        PreferencesMigration.migrate(into: defaults, fromDomains: domains)
        return defaults
    }()
}
