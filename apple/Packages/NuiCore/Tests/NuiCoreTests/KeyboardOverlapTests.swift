import CoreGraphics
import XCTest
@testable import NuiCore

final class KeyboardOverlapTests: XCTestCase {
    private let phoneWindow = CGRect(x: 0, y: 0, width: 390, height: 844)

    func testDockedKeyboardCountsOnlyItsVisibleHeight() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 500, width: 390, height: 344),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            310
        )
    }

    func testZeroSizedTeardownFrameCoversNothing() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: .zero,
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            0
        )
    }

    func testHiddenKeyboardBelowTheWindowCoversNothing() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 844, width: 390, height: 344),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            0
        )
    }

    func testFloatingKeyboardAwayFromTheBottomCoversNothing() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 100, y: 300, width: 200, height: 200),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            0
        )
    }

    func testFrameAnchoredToTheTopCoversNothing() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 0, width: 390, height: 500),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            0
        )
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 0, width: 390, height: 844),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            0
        )
    }

    func testKeyboardFromAnotherLargerScreenCoversNothing() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 1200, width: 800, height: 400),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            0
        )
    }

    func testKeyboardDockedBelowAFloatingWindowCountsItsOverlap() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 450, width: 500, height: 300),
                windowBounds: CGRect(x: 100, y: 200, width: 500, height: 500),
                safeAreaBottom: 0
            ),
            250
        )
    }

    func testDockedKeyboardUnderTheSafeAreaStillCountsItsVisibleHeight() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 800, width: 390, height: 44),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            10
        )
    }

    func testShortcutBarCountsAsAHeightChange() {
        XCTAssertEqual(
            KeyboardOverlap.dockedHeight(
                keyboardFrame: CGRect(x: 0, y: 764, width: 390, height: 80),
                windowBounds: phoneWindow,
                safeAreaBottom: 34
            ),
            46
        )
    }

    func testAnotherAppsKeyboardLeavesTheComposerAlone() {
        XCTAssertNil(
            KeyboardOverlap.composerInset(
                keyboardFrame: CGRect(x: 0, y: 500, width: 390, height: 344),
                windowBounds: phoneWindow,
                safeAreaBottom: 34,
                isLocal: false
            )
        )
    }

    func testAnotherAppsTeardownClearsTheInset() {
        XCTAssertEqual(
            KeyboardOverlap.composerInset(
                keyboardFrame: .zero,
                windowBounds: phoneWindow,
                safeAreaBottom: 34,
                isLocal: false
            ),
            0
        )
    }

    func testThisAppsKeyboardMovesTheComposer() {
        XCTAssertEqual(
            KeyboardOverlap.composerInset(
                keyboardFrame: CGRect(x: 0, y: 500, width: 390, height: 344),
                windowBounds: phoneWindow,
                safeAreaBottom: 34,
                isLocal: true
            ),
            310
        )
    }
}
