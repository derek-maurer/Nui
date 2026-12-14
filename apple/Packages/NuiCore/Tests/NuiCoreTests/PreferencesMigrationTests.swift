import Foundation
@testable import NuiCore
import XCTest

final class PreferencesMigrationTests: XCTestCase {
    private func makeSuite() -> (UserDefaults, String) {
        let name = "com.morphdev.nui.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (defaults, name)
    }

    func testCopiesAppKeysAndSkipsSystemKeys() {
        let (source, sourceName) = makeSuite()
        defer { source.removePersistentDomain(forName: sourceName) }
        let (target, targetName) = makeSuite()
        defer { target.removePersistentDomain(forName: targetName) }

        source.set("dark", forKey: "nui.appearance")
        source.set(42, forKey: "nui.chatTextScale")
        source.set("frame", forKey: "NSWindow Frame Nui")

        PreferencesMigration.migrate(into: target, fromDomains: [sourceName])

        XCTAssertEqual(target.string(forKey: "nui.appearance"), "dark")
        XCTAssertEqual(target.integer(forKey: "nui.chatTextScale"), 42)
        XCTAssertNil(target.object(forKey: "NSWindow Frame Nui"))
        XCTAssertTrue(target.bool(forKey: PreferencesMigration.defaultMarkerKey))
    }

    func testPreservesExistingTargetValues() {
        let (source, sourceName) = makeSuite()
        defer { source.removePersistentDomain(forName: sourceName) }
        let (target, targetName) = makeSuite()
        defer { target.removePersistentDomain(forName: targetName) }

        source.set("dark", forKey: "nui.appearance")
        source.set("light", forKey: "nui.other")

        // A value written after the suite already existed wins over legacy data.
        target.set("system", forKey: "nui.appearance")
        PreferencesMigration.migrate(into: target, fromDomains: [sourceName])

        XCTAssertEqual(target.string(forKey: "nui.appearance"), "system")
        XCTAssertEqual(target.string(forKey: "nui.other"), "light")
    }

    func testDoesNotReimportAfterMarker() {
        let (source, sourceName) = makeSuite()
        defer { source.removePersistentDomain(forName: sourceName) }
        let (target, targetName) = makeSuite()
        defer { target.removePersistentDomain(forName: targetName) }

        source.set("dark", forKey: "nui.appearance")
        PreferencesMigration.migrate(into: target, fromDomains: [sourceName])
        target.removeObject(forKey: "nui.appearance")

        PreferencesMigration.migrate(into: target, fromDomains: [sourceName])
        XCTAssertNil(target.object(forKey: "nui.appearance"))
    }
}
