import AppKit
import XCTest

@MainActor
final class MacSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunchesWithMainWindowAndChatMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        XCTAssertTrue(
            app.windows.firstMatch.waitForExistence(timeout: 20),
            "The main window should appear"
        )
        XCTAssertTrue(
            app.menuBars.menuBarItems["Chat"].waitForExistence(timeout: 5),
            "The native Chat menu should be present"
        )
    }

    func testComposerPastesClipboardImageAsAttachment() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))

        app.buttons["onboarding.setUpConnection"].click()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6), app.debugDescription)
        urlField.click()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].click()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6), app.debugDescription)
        emailField.click()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.click()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].click()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 12), app.debugDescription)
        composer.click()

        let image = NSImage(size: NSSize(width: 12, height: 12))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 12, height: 12)).fill()
        image.unlockFocus()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let tiff = image.tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }

        app.typeKey("v", modifierFlags: .command)

        for _ in 0..<4 {
            composer.click()
            app.typeKey("v", modifierFlags: .command)
        }
        let removeButtons = app.buttons.matching(
            NSPredicate(format: "label == %@", "Remove Pasted Image.jpg")
        )
        XCTAssertTrue(
            removeButtons.firstMatch.waitForExistence(timeout: 8),
            app.debugDescription
        )
        XCTAssertEqual(removeButtons.count, 5)
        // The rightmost card is the one most likely to be clipped by the
        // horizontal scroll view; make sure its remove button works too.
        removeButtons.element(boundBy: 4).click()
        XCTAssertEqual(removeButtons.count, 4)
        for expected in stride(from: 4, through: 1, by: -1) {
            removeButtons.firstMatch.click()
            XCTAssertEqual(removeButtons.count, expected - 1)
        }
        XCTAssertFalse(
            removeButtons.firstMatch.waitForExistence(timeout: 2),
            "All pasted images should be removed from the composer"
        )

        composer.click()
        pasteboard.clearContents()
        pasteboard.setString("pasted text", forType: .string)
        app.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(
            composer.value as? String == "pasted text",
            app.debugDescription
        )

        app.typeKey(XCUIKeyboardKey.return, modifierFlags: [])
        XCTAssertTrue(
            app.staticTexts["pasted text"].waitForExistence(timeout: 8),
            app.debugDescription
        )

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pasted-note.txt")
        try? "pasted file".write(
            to: fileURL,
            atomically: true,
            encoding: .utf8
        )
        pasteboard.clearContents()
        pasteboard.writeObjects([fileURL as NSURL])
        app.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(
            app.staticTexts["pasted-note.txt"].waitForExistence(timeout: 8),
            app.debugDescription
        )
        try? FileManager.default.removeItem(at: fileURL)
    }

    func testQuickChatPastesClipboardImageAsAttachment() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))

        app.buttons["onboarding.setUpConnection"].click()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6), app.debugDescription)
        urlField.click()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].click()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6), app.debugDescription)
        emailField.click()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.click()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].click()

        app.menuBars.menuBarItems["Chat"].click()
        app.menuItems["Quick Chat"].click()

        let input = app.descendants(matching: .any)["quickchat.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 6), app.debugDescription)
        input.click()

        let image = NSImage(size: NSSize(width: 12, height: 12))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 12, height: 12)).fill()
        image.unlockFocus()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let tiff = image.tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }

        app.typeKey("v", modifierFlags: .command)

        XCTAssertTrue(
            app.buttons["Remove Pasted Image.jpg"].waitForExistence(timeout: 8),
            app.debugDescription
        )
    }

    func testNotesAndAutomationsOpenAsWorkspaceDestinations() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))

        app.buttons["onboarding.setUpConnection"].click()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6), app.debugDescription)
        urlField.click()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].click()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6), app.debugDescription)
        emailField.click()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.click()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].click()

        app.menuBars.menuBarItems["Chat"].click()
        app.menuItems["Notes"].click()
        XCTAssertTrue(
            app.buttons["notes.new"].waitForExistence(timeout: 8),
            app.debugDescription
        )
        XCTAssertTrue(app.textFields["notes.search"].exists, app.debugDescription)

        app.menuBars.menuBarItems["Chat"].click()
        app.menuItems["Automations"].click()
        XCTAssertTrue(
            app.buttons["automations.new"].waitForExistence(timeout: 8),
            app.debugDescription
        )
        XCTAssertTrue(app.textFields["automations.search"].exists, app.debugDescription)

        app.menuBars.menuBarItems["Chat"].click()
        app.menuItems["New Chat"].click()
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.composer"].waitForExistence(timeout: 8),
            app.debugDescription
        )
    }

    func testVoiceDockStatesAndMenuShortcut() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))

        app.buttons["onboarding.setUpConnection"].click()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6), app.debugDescription)
        urlField.click()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].click()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6), app.debugDescription)
        emailField.click()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.click()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].click()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 15), app.debugDescription)
        let status = app.staticTexts["voice.status"]
        func statusText() -> String {
            if let value = status.value as? String, !value.isEmpty {
                return value
            }
            return status.label
        }

        func launchDemo(_ mode: String) {
            app.terminate()
            app.launchArguments = ["--ui-testing", "--voice-demo", mode]
            app.launch()
            XCTAssertTrue(
                app.windows.firstMatch.waitForExistence(timeout: 20),
                app.debugDescription
            )
        }

        launchDemo("standard_listening")
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(statusText(), "Listening")
        XCTAssertFalse(composer.exists)
        XCTAssertTrue(app.buttons["voice.mute"].exists)
        XCTAssertTrue(app.buttons["voice.interrupt"].exists)
        XCTAssertTrue(app.buttons["voice.end"].exists)

        app.buttons["voice.mute"].click()
        XCTAssertEqual(statusText(), "Mic muted")
        app.buttons["voice.mute"].click()
        XCTAssertEqual(statusText(), "Listening")

        launchDemo("standard_speaking")
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(statusText(), "Speaking")
        XCTAssertTrue(app.staticTexts["voice.caption"].exists)
        app.buttons["voice.interrupt"].click()
        XCTAssertEqual(statusText(), "Listening")

        launchDemo("standard_failed")
        let retry = app.buttons["voice.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(statusText(), "Something went wrong")
        retry.click()
        XCTAssertEqual(statusText(), "Listening")

        app.buttons["voice.end"].click()
        XCTAssertTrue(composer.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(status.exists)

        launchDemo("realtime_approval")
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(statusText(), "Review the approval in chat")
        let approvalBanner = app.buttons["realtime.approvalBanner"]
        XCTAssertTrue(approvalBanner.waitForExistence(timeout: 3), app.debugDescription)
        approvalBanner.click()
        let minimized = app.buttons["realtime.minimizedPill"]
        XCTAssertTrue(minimized.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(composer.waitForExistence(timeout: 2))
        minimized.click()
        XCTAssertTrue(status.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertEqual(statusText(), "Review the approval in chat")
        XCTAssertFalse(composer.exists)
        app.buttons["voice.end"].click()
        XCTAssertTrue(composer.waitForExistence(timeout: 4), app.debugDescription)

        // The Chat > Toggle Voice shortcut must close an active voice session.
        launchDemo("standard_listening")
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        app.activate()
        app.typeKey("v", modifierFlags: [.command, .shift])
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: status)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(composer.waitForExistence(timeout: 4), app.debugDescription)
    }
}
