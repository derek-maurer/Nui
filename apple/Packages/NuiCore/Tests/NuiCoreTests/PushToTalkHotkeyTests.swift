import XCTest
@testable import NuiCore

final class PushToTalkHotkeyTests: XCTestCase {
    func testTalkAndSpeakOptionsAreDisjoint() {
        XCTAssertEqual(PushToTalkHotkey.talkOptions, [.controlSpace, .rightOption])
        XCTAssertEqual(PushToTalkHotkey.speakOptions, [.shiftControlSpace, .shiftRightOption])
        XCTAssertTrue(PushToTalkHotkey.talkOptions.allSatisfy { !$0.requiresShift })
        XCTAssertTrue(PushToTalkHotkey.speakOptions.allSatisfy { $0.requiresShift })
    }

    func testControlSpaceMatchesOnlyExactChord() {
        let hotkey = PushToTalkHotkey.controlSpace
        XCTAssertTrue(hotkey.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control],
            isRepeat: false
        ))
        XCTAssertFalse(hotkey.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control, .shift],
            isRepeat: false
        ))
        XCTAssertFalse(hotkey.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control, .option],
            isRepeat: false
        ))
        XCTAssertFalse(hotkey.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control],
            isRepeat: true
        ))
        XCTAssertFalse(hotkey.matchesKeyDown(
            keyCode: 12,
            modifiers: [.control],
            isRepeat: false
        ))
    }

    func testShiftControlSpaceMatchesSpeakVariant() {
        let hotkey = PushToTalkHotkey.shiftControlSpace
        XCTAssertTrue(hotkey.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control, .shift],
            isRepeat: false
        ))
        XCTAssertFalse(hotkey.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control],
            isRepeat: false
        ))
        XCTAssertFalse(PushToTalkHotkey.controlSpace.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control, .shift],
            isRepeat: false
        ))
    }

    func testModifierOnlyShortcutsDoNotMatchKeyDown() {
        XCTAssertFalse(PushToTalkHotkey.rightOption.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control],
            isRepeat: false
        ))
        XCTAssertFalse(PushToTalkHotkey.shiftRightOption.matchesKeyDown(
            keyCode: PushToTalkHotkey.spaceKeyCode,
            modifiers: [.control, .shift],
            isRepeat: false
        ))
        XCTAssertFalse(PushToTalkHotkey.controlSpace.matchesKeyUp(keyCode: 12))
        XCTAssertTrue(PushToTalkHotkey.controlSpace.matchesKeyUp(
            keyCode: PushToTalkHotkey.spaceKeyCode
        ))
        XCTAssertFalse(PushToTalkHotkey.rightOption.matchesKeyUp(
            keyCode: PushToTalkHotkey.rightOptionKeyCode
        ))
    }

    func testRightOptionResolution() {
        XCTAssertNil(PushToTalkHotkey.heldModifierHotkey(
            rightOptionDown: false,
            shiftDown: false
        ))
        XCTAssertNil(PushToTalkHotkey.heldModifierHotkey(
            rightOptionDown: false,
            shiftDown: true
        ))
        XCTAssertEqual(PushToTalkHotkey.heldModifierHotkey(
            rightOptionDown: true,
            shiftDown: false
        ), .rightOption)
        XCTAssertEqual(PushToTalkHotkey.heldModifierHotkey(
            rightOptionDown: true,
            shiftDown: true
        ), .shiftRightOption)
    }

    func testKeycapsMatchTitles() {
        XCTAssertEqual(PushToTalkHotkey.controlSpace.keycaps, ["⌃", "Space"])
        XCTAssertEqual(PushToTalkHotkey.shiftControlSpace.keycaps, ["⇧", "⌃", "Space"])
        XCTAssertEqual(PushToTalkHotkey.rightOption.keycaps, ["Right ⌥"])
        XCTAssertEqual(PushToTalkHotkey.shiftRightOption.keycaps, ["⇧", "Right ⌥"])
        XCTAssertEqual(PushToTalkHotkey.rightOption.title, "Right Option")
        XCTAssertEqual(PushToTalkHotkey.shiftControlSpace.title, "Shift-Control-Space")
    }
}
