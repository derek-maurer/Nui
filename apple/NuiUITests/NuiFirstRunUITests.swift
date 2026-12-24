import UIKit
import XCTest

@MainActor
final class NuiFirstRunUITests: XCTestCase {
    private func dismissSystemPrompts(_ app: XCUIApplication) {
        // Signing in can raise the system's Save Password sheet after a
        // delay; it sits over the app and swallows the next tap.
        for label in ["Not Now", "Allow", "OK", "Don't Allow"] {
            let button = app.buttons[label]
            if button.exists && button.isHittable {
                button.tap()
                return
            }
        }
    }

    /// The phone layout opens with the conversation drawer closed.
    private func openDrawer(_ app: XCUIApplication) {
        let newChat = app.buttons["sidebar.newChat"]
        if newChat.waitForExistence(timeout: 15) && newChat.isHittable { return }

        // A permission alert can appear while the workspace is opening.
        for label in ["Not Now", "Allow", "OK", "Don't Allow"] {
            let button = app.buttons[label]
            if button.exists {
                button.tap()
                break
            }
        }

        let menu = app.buttons["chat.openDrawer"]
        if menu.waitForExistence(timeout: 3) {
            for _ in 0..<3 {
                dismissSystemPrompts(app)
                if menu.isHittable {
                    menu.tap()
                }
                if newChat.waitForExistence(timeout: 2) && newChat.isHittable {
                    return
                }
                dismissSystemPrompts(app)
            }
        }

        // The header button can sit under the status bar on tall-Dynamic-
        // Island devices; a right swipe opens the same drawer.
        app.swipeRight()
        if newChat.waitForExistence(timeout: 3) && newChat.isHittable {
            return
        }

        // On a regular-width iPad the conversations list is a permanent
        // sidebar; it may just need to be revealed with the sidebar toggle.
        let toggle = app.buttons["sidebar.toggle"]
        if toggle.exists && toggle.isHittable {
            toggle.tap()
        }

        XCTAssertTrue(
            newChat.waitForExistence(timeout: 5) && newChat.isHittable,
            "Could not open the conversations drawer"
        )
    }

    /// Assistant prose and lists share one native text view per contiguous
    /// run, so their content surfaces as a text view value rather than as
    /// separate static text elements.
    private func markdownText(
        _ app: XCUIApplication,
        containing text: String
    ) -> XCUIElement {
        app.textViews.matching(
            NSPredicate(
                format: "identifier == %@ AND value CONTAINS %@",
                "chat.citationText",
                text
            )
        ).firstMatch
    }

    private func attach(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openSettings(_ app: XCUIApplication) {
        openDrawer(app)
        let settings = app.buttons["sidebar.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), app.debugDescription)
        settings.tap()
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testConnectionSetupOpensSignIn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Nui"].waitForExistence(timeout: 5))
        attach(app.screenshot(), name: "onboarding")

        let setupButton = app.buttons["onboarding.setUpConnection"]
        XCTAssertTrue(setupButton.waitForExistence(timeout: 2))
        setupButton.tap()

        let nameField = app.textFields["connection.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 2))

        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.exists)
        urlField.tap()
        urlField.typeText("https://example.test")

        let saveButton = app.buttons["connection.save"]
        XCTAssertTrue(saveButton.exists)
        saveButton.tap()

        XCTAssertTrue(app.staticTexts["Sign in to Open WebUI"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["https://example.test"].exists)
        XCTAssertTrue(app.textFields["signin.email"].exists)
        XCTAssertTrue(app.secureTextFields["signin.password"].exists)
        attach(app.screenshot(), name: "signin")
    }

    func testModelPickerGroupsProvidersAndFavorites() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Notifications") { alert in
            for label in ["Not Now", "Allow", "OK", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 6))
        newChat.tap()

        let picker = app.buttons["chat.modelPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8), app.debugDescription)
        picker.tap()

        XCTAssertTrue(app.staticTexts["Ollama"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["OpenCode"].exists)
        attach(app.screenshot(), name: "model-picker-grouped")

        // Pin a model, which adds a Favorites section.
        let actions = app.buttons["Model actions for DeepSeek V4.1 Flash"]
        XCTAssertTrue(actions.waitForExistence(timeout: 4), app.debugDescription)
        actions.tap()
        let pin = app.buttons["Pin to favorites"]
        XCTAssertTrue(pin.waitForExistence(timeout: 3), app.debugDescription)
        pin.tap()

        XCTAssertTrue(app.staticTexts["Favorites"].waitForExistence(timeout: 4), app.debugDescription)
        attach(app.screenshot(), name: "model-picker-favorites")

        // Selecting a model dismisses the picker and updates the composer pill.
        app.buttons["GLM 5.3 Flash"].tap()
        let pill = app.buttons["chat.modelPicker"]
        XCTAssertTrue(pill.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(pill.value as? String, "GLM 5.3 Flash")
    }

    func testWebSearchToggleAppearsAndSends() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 6), app.debugDescription)
        newChat.tap()
        XCTAssertFalse(
            app.buttons["chat.newChat"].waitForExistence(timeout: 2),
            "The blank conversation should not show a redundant New Chat button"
        )

        let add = app.buttons["chat.addAttachment"]
        XCTAssertTrue(add.waitForExistence(timeout: 6), app.debugDescription)
        add.tap()

        let webSearch = app.buttons["chat.webSearch"]
        XCTAssertTrue(webSearch.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(webSearch.value as? String, "Off")
        webSearch.tap()
        XCTAssertEqual(webSearch.value as? String, "On")
        attach(app.screenshot(), name: "web-search-toggle")

        // Dismiss the popover and send a turn with web search enabled.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 4))
        composer.tap()
        composer.typeText("Search the web for native UI")
        app.buttons["chat.send"].tap()

        let response = markdownText(app, containing: "Native streaming")
        XCTAssertTrue(response.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(
            app.buttons["chat.newChat"].waitForExistence(timeout: 4),
            "A conversation with messages should expose New Chat again"
        )
    }

    func testComposerToolsAndFolderPickers() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Notifications") { alert in
            for label in ["Not Now", "Allow", "OK", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 6), app.debugDescription)
        newChat.tap()

        let add = app.buttons["chat.addAttachment"]
        XCTAssertTrue(add.waitForExistence(timeout: 6), app.debugDescription)
        add.tap()
        attach(app.screenshot(), name: "composer-menu")
        XCTAssertFalse(
            app.buttons["Hands-free Voice"].exists,
            "Hands-free voice belongs to the trailing composer button, not the options menu"
        )
        XCTAssertFalse(app.staticTexts["Hands-free Voice"].exists)
        XCTAssertFalse(
            app.descendants(matching: .any)["chat.toolApprovalMode"].exists,
            "Tool approval is configured in Settings, not the composer menu"
        )

        let tools = app.buttons["chat.tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 4), app.debugDescription)
        tools.tap()

        XCTAssertTrue(
            app.staticTexts["Web Search"].waitForExistence(timeout: 8),
            app.debugDescription
        )
        attach(app.screenshot(), name: "composer-tools")
        XCTAssertTrue(app.staticTexts["Files MCP"].exists)
        let webSearchTool = app.switches["composer.tool.web_search"]
        XCTAssertTrue(webSearchTool.waitForExistence(timeout: 4))
        webSearchTool.tap()
        attach(app.screenshot(), name: "composer-tools-on")
        app.buttons["Done"].tap()

        XCTAssertTrue(add.waitForExistence(timeout: 4))
        add.tap()
        XCTAssertTrue(app.staticTexts["1 on"].waitForExistence(timeout: 4))
        attach(app.screenshot(), name: "composer-menu-1on")

        let folder = app.buttons["chat.folder"]
        XCTAssertTrue(folder.waitForExistence(timeout: 4))
        folder.tap()
        XCTAssertTrue(app.navigationBars["Move to folder"].waitForExistence(timeout: 4))
        attach(app.screenshot(), name: "composer-folder")
        let none = app.buttons["composer.folder.None"]
        XCTAssertTrue(none.exists)
        none.tap()
        XCTAssertFalse(
            app.navigationBars["Move to folder"].waitForExistence(timeout: 2),
            "Selecting a folder should dismiss the picker"
        )
    }

    func testWebSearchByDefaultSeedsNewChats() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Notifications") { alert in
            for label in ["Not Now", "Allow", "OK", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openSettings(app)
        let toggle = app.switches["settings.webSearchByDefault"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["settings.toolApproval"].waitForExistence(timeout: 4),
            "Tool approval should be configurable in Settings"
        )
        if (toggle.value as? String) != "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let enabled = NSPredicate(format: "value == '1'")
            expectation(for: enabled, evaluatedWith: toggle)
            waitForExpectations(timeout: 3)
        }
        app.buttons["Done"].tap()

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 6), app.debugDescription)
        newChat.tap()

        let add = app.buttons["chat.addAttachment"]
        XCTAssertTrue(add.waitForExistence(timeout: 6), app.debugDescription)
        add.tap()
        let webSearch = app.buttons["chat.webSearch"]
        XCTAssertTrue(webSearch.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertEqual(webSearch.value as? String, "On")
    }

    func testDictationRequestsPermissionWithoutCrashing() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Speech permissions") { alert in
            for label in ["Allow", "OK", "Continue"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 6), app.debugDescription)
        newChat.tap()

        let dictate = app.buttons["chat.dictate"]
        XCTAssertTrue(dictate.waitForExistence(timeout: 6), app.debugDescription)
        dictate.tap()
        // Two prompts can appear (speech recognition, then microphone).
        for _ in 0..<4 {
            app.tap()
            _ = app.buttons["dictation.stop"].waitForExistence(timeout: 1)
        }

        attach(app.screenshot(), name: "dictation-permission")
        // The permission prompts must not crash the process. On a simulator
        // Apple has no recognizer, so the composer explains that instead.
        let stop = app.buttons["dictation.stop"]
        let simulatorNotice = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Simulator")
        ).firstMatch
        XCTAssertTrue(
            stop.waitForExistence(timeout: 8) || simulatorNotice.waitForExistence(timeout: 8),
            app.debugDescription
        )
        if stop.exists {
            app.buttons["dictation.cancel"].tap()
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testDictationBarStopsCancelsAndSends() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus", "--dictation-replay"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        // Return submits the field and dismisses the keyboard, so a system
        // Save Password sheet has tappable buttons.
        passwordField.typeText("native-pass\n")

        dismissSystemPrompts(app)
        if !app.buttons["chat.dictate"].waitForExistence(timeout: 4) {
            openDrawer(app)
            let newChat = app.buttons["sidebar.newChat"]
            XCTAssertTrue(newChat.waitForExistence(timeout: 6), app.debugDescription)
            newChat.tap()
        }

        let dictate = app.buttons["chat.dictate"]
        XCTAssertTrue(dictate.waitForExistence(timeout: 6), app.debugDescription)
        dictate.tap()

        let stop = app.buttons["dictation.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue(app.buttons["dictation.cancel"].exists)
        XCTAssertTrue(app.buttons["dictation.send"].exists)

        // Two frames apart, so the captures themselves show the scope moving
        // with the replay levels. Then stop: the text lands in the composer.
        Thread.sleep(forTimeInterval: 1.5)
        attach(app.screenshot(), name: "dictation-scope-t1")
        Thread.sleep(forTimeInterval: 1.5)
        attach(app.screenshot(), name: "dictation-scope-t2")
        stop.tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        let inserted = NSPredicate(format: "value CONTAINS %@", "Let's ship")
        expectation(for: inserted, evaluatedWith: composer)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(((composer.value as? String) ?? "").hasSuffix("transcript."))
        attach(app.screenshot(), name: "dictation-stopped")

        // Cancel leaves the composer exactly as it was.
        dictate.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        app.buttons["dictation.cancel"].tap()
        let unchanged = NSPredicate(format: "value ENDSWITH %@", "transcript.")
        expectation(for: unchanged, evaluatedWith: composer)
        waitForExpectations(timeout: 4)

        // Send finishes the dictation and sends the message immediately.
        dictate.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 3)
        app.buttons["dictation.send"].tap()

        let response = markdownText(app, containing: "Native streaming")
        XCTAssertTrue(response.waitForExistence(timeout: 15), app.debugDescription)
        let sentBubble = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Let's ship the native dictation")
        ).firstMatch
        XCTAssertTrue(sentBubble.exists || sentBubble.waitForExistence(timeout: 3))
    }

    func testPhoneDrawerOpensFromChat() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        // The chat is the root screen and the drawer starts closed.
        let menu = app.buttons["chat.openDrawer"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertFalse(app.buttons["sidebar.newChat"].isHittable)

        attach(app.screenshot(), name: "phone-chat-empty")

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["sidebar.settings"].exists)
        XCTAssertTrue(app.staticTexts["Recents"].exists || app.staticTexts["No conversations yet"].exists)
        attach(app.screenshot(), name: "phone-drawer")

        app.buttons["sidebar.settings"].tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 6), app.debugDescription)
        done.tap()

        // Selecting a conversation closes the drawer.
        openDrawer(app)
        XCTAssertTrue(newChat.waitForExistence(timeout: 5))
        newChat.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.composer"].waitForExistence(timeout: 6),
            app.debugDescription
        )
        XCTAssertFalse(newChat.isHittable)
    }

    /// Opens a seeded transcript image and verifies double-tap zooming.
    func testZoomableAttachmentImage() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        let composer = app.descendants(matching: .any)["chat.composer"]
        for _ in 0..<4 {
            if notNow.waitForExistence(timeout: 1) {
                notNow.tap()
            }
            if composer.exists && !notNow.exists {
                break
            }
        }
        XCTAssertTrue(composer.waitForExistence(timeout: 12), app.debugDescription)

        openDrawer(app)
        let conversation = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Attachment rendering")
        ).firstMatch
        XCTAssertTrue(conversation.waitForExistence(timeout: 12), app.debugDescription)
        conversation.tap()

        let imageButton = app.buttons["Open image Screenshot 2026-12-06.png"]
        XCTAssertTrue(
            imageButton.waitForExistence(timeout: 12),
            app.debugDescription
        )
        imageButton.tap()

        let image = app.images["attachment.image"]
        XCTAssertTrue(image.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(image.value as? String, "Fit to screen")

        image.doubleTap()
        let zoomed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "percent"),
            object: image
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [zoomed], timeout: 4),
            .completed,
            "Double-tap did not zoom the attachment image"
        )
        attach(app.screenshot(), name: "attachment-zoomed")

        image.doubleTap()
        let fitted = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Fit to screen"),
            object: image
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [fitted], timeout: 4),
            .completed,
            "Double-tap did not restore the fitted image"
        )

        app.buttons["Done"].tap()
    }

    func testMockChatStreamsMarkdownAndPersists() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12))
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(
            composer.waitForExistence(timeout: 8),
            app.debugDescription
        )
        composer.tap()
        composer.typeText("Show me the native streaming response")

        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 2))
        send.tap()

        XCTAssertTrue(
            markdownText(app, containing: "Native streaming").waitForExistence(timeout: 15)
        )
        XCTAssertTrue(app.staticTexts["Ready"].exists)
        XCTAssertTrue(app.staticTexts["Streaming"].exists)
        XCTAssertTrue(markdownText(app, containing: "The stream is persisted").exists)
        XCTAssertTrue(app.buttons["View 2 sources"].waitForExistence(timeout: 4), app.debugDescription)
        let composerAfterSend = app.descendants(matching: .any)["chat.composer"]
        XCTAssertFalse(
            ((composerAfterSend.value as? String) ?? "").contains("Show me the native"),
            "The composer kept the sent draft"
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "native-markdown-chat"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let citationText = app.descendants(matching: .any)
            .matching(identifier: "chat.citationText")
            .firstMatch
        XCTAssertTrue(citationText.waitForExistence(timeout: 4), app.debugDescription)
        // The citation chips wrap with the prose, so their position depends on
        // the available width (phone vs iPad detail pane). Try the candidate
        // line positions until the browser opens.
        let closeBrowser = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Close", "Done"])
        ).firstMatch
        let citationOffsets = [
            CGVector(dx: 0.25, dy: 0.88),
            CGVector(dx: 0.77, dy: 0.75),
            CGVector(dx: 0.35, dy: 0.88),
            CGVector(dx: 0.55, dy: 0.75),
        ]
        var openedCitation = false
        for offset in citationOffsets where !openedCitation {
            citationText.coordinate(withNormalizedOffset: offset).tap()
            openedCitation = closeBrowser.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(openedCitation, app.debugDescription)
        closeBrowser.tap()

        let copyMessage = app.buttons["chat.copyMessage"]
        XCTAssertTrue(copyMessage.waitForExistence(timeout: 3), app.debugDescription)
        copyMessage.tap()
        let toast = app.staticTexts["toast.message"]
        XCTAssertTrue(toast.waitForExistence(timeout: 2), app.debugDescription)
        XCTAssertEqual(toast.label, "Copied to clipboard")
        let toastScreenshot = XCTAttachment(screenshot: app.screenshot())
        toastScreenshot.name = "copy-toast"
        toastScreenshot.lifetime = .keepAlways
        add(toastScreenshot)

        let retry = app.buttons["Retry response"]
        XCTAssertTrue(retry.waitForExistence(timeout: 3))
        retry.tap()
        XCTAssertTrue(
            markdownText(app, containing: "Native streaming").waitForExistence(timeout: 12)
        )
    }

    /// OpenCode's Jump to latest: reading up from the end shows the glass
    /// arrow above the composer; tapping it glides back to the end.
    func testJumpToLatestScrollsBackToTheEnd() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12))
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(
            composer.waitForExistence(timeout: 8),
            app.debugDescription
        )
        composer.tap()
        composer.typeText("Show me the native streaming response")

        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 2))
        send.tap()

        // Let the whole answer land, then read up out of the end: leaving the
        // bottom is what shows the arrow.
        XCTAssertTrue(
            markdownText(app, containing: "The stream is persisted").waitForExistence(timeout: 15)
        )
        app.swipeDown()

        let jump = app.buttons["chat.scrollToLatest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5), app.debugDescription)
        attach(app.screenshot(), name: "jump-to-latest")

        jump.tap()
        XCTAssertTrue(
            jump.waitForNonExistence(timeout: 3),
            "Jump to latest stayed after the glide"
        )
        XCTAssertTrue(
            markdownText(app, containing: "The stream is persisted").waitForExistence(timeout: 3),
            "Jump to latest did not land at the end of the transcript"
        )
        attach(app.screenshot(), name: "jump-to-latest-landed")
    }

    /// Another client's new chat appears without a manual refresh: the
    /// activation trigger (and, failing that, the open drawer's poll) fetches
    /// the conversation list quietly.
    /// Image and YouTube links in an assistant reply render as native cards,
    /// and the YouTube play button hands off to the in-app browser.
    func testMediaLinksRenderAsCards() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12))
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(
            composer.waitForExistence(timeout: 8),
            app.debugDescription
        )
        composer.tap()
        composer.typeText("Show me some media")

        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 2))
        send.tap()

        XCTAssertTrue(
            markdownText(app, containing: "Native media").waitForExistence(timeout: 15)
        )
        let copy = app.buttons["chat.copyMessage"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10), app.debugDescription)

        let imageCard = app.buttons["chat.media.image"]
        let youTubeCard = app.buttons["chat.media.youTube"]
        XCTAssertTrue(imageCard.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(youTubeCard.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(imageCard.label, "Image: A misty mountain lake")
        XCTAssertEqual(youTubeCard.label, "Play YouTube video")
        attach(app.screenshot(), name: "media-cards")

        app.swipeUp()
        attach(app.screenshot(), name: "media-cards-scrolled")

        youTubeCard.tap()
        let close = app.buttons["Close"]
        if close.waitForExistence(timeout: 8) {
            attach(app.screenshot(), name: "media-youtube-browser")
            close.tap()
        } else {
            let done = app.buttons["Done"]
            XCTAssertTrue(done.waitForExistence(timeout: 3), app.debugDescription)
            attach(app.screenshot(), name: "media-youtube-browser")
            done.tap()
        }
    }

    func testConversationListPicksUpRemoteCreates() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        XCTAssertTrue(app.buttons["sidebar.newChat"].waitForExistence(timeout: 12))

        // Let the sign-in load's throttle window lapse so foregrounding the
        // app actually performs a refresh.
        try await Task.sleep(for: .seconds(16))

        let title = "Remote refresh \(UUID().uuidString.prefix(8))"
        try await createRemoteConversation(title: title)

        XCUIDevice.shared.press(.home)
        app.activate()

        if !app.buttons["sidebar.newChat"].waitForExistence(timeout: 4) {
            openDrawer(app)
        }
        XCTAssertTrue(
            app.buttons[title].waitForExistence(timeout: 12),
            app.debugDescription
        )
        attach(app.screenshot(), name: "conversation-refresh")
    }

    private func createRemoteConversation(title: String) async throws {
        var request = URLRequest(
            url: URL(string: "http://127.0.0.1:8765/api/v1/chats/new")!
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["chat": ["title": title]]
        )
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    /// An open drawer also polls: a chat created elsewhere after the initial
    /// load appears without backgrounding or a manual refresh.
    func testConversationListPollsWhileDrawerOpen() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        XCTAssertTrue(app.buttons["sidebar.newChat"].waitForExistence(timeout: 12))

        // Let the drawer's opening refresh happen first, then create a chat
        // and leave the app foregrounded: only the 30 s poll can pick it up.
        try await Task.sleep(for: .seconds(16))
        let title = "Poll refresh \(UUID().uuidString.prefix(8))"
        try await createRemoteConversation(title: title)

        XCTAssertTrue(
            app.buttons[title].waitForExistence(timeout: 40),
            app.debugDescription
        )
        attach(app.screenshot(), name: "conversation-poll-refresh")
    }

    func testDirectProviderConnectsAndStreamsWithoutServerFeatures() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()

        let kindPicker = app.buttons["connection.kind"]
        XCTAssertTrue(kindPicker.waitForExistence(timeout: 4))
        kindPicker.tap()
        let openAI = app.buttons["OpenAI compatible"]
        XCTAssertTrue(openAI.waitForExistence(timeout: 3))
        openAI.tap()

        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 3))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765/v1")

        let keyField = app.secureTextFields["connection.apiKey"]
        XCTAssertTrue(keyField.waitForExistence(timeout: 3))
        keyField.tap()
        keyField.typeText("direct-mock-key")

        app.buttons["connection.save"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 4) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)

        // Server-side workspaces are unavailable for a direct provider.
        XCTAssertFalse(app.buttons["sidebar.notes"].exists)
        XCTAssertFalse(app.buttons["sidebar.folders"].exists)
        XCTAssertFalse(app.buttons["sidebar.automations"].exists)

        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        composer.tap()
        composer.typeText("Hello direct provider")
        app.buttons["chat.send"].tap()

        let response = markdownText(
            app,
            containing: "Direct native streaming response."
        )
        XCTAssertTrue(response.waitForExistence(timeout: 15), app.debugDescription)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "direct-provider-chat"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testMCPToolConsentAndContinuation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let kindPicker = app.buttons["connection.kind"]
        XCTAssertTrue(kindPicker.waitForExistence(timeout: 4))
        kindPicker.tap()
        let openAI = app.buttons["OpenAI compatible"]
        XCTAssertTrue(openAI.waitForExistence(timeout: 3))
        openAI.tap()

        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 3))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765/v1")
        let keyField = app.secureTextFields["connection.apiKey"]
        XCTAssertTrue(keyField.waitForExistence(timeout: 3))
        keyField.tap()
        keyField.typeText("direct-mock-key")
        app.buttons["connection.save"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 6) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if notNow.waitForExistence(timeout: 2) {
            notNow.tap()
        }

        openSettings(app)
        let mcpSettings = app.buttons["settings.mcpServers"]
        XCTAssertTrue(mcpSettings.waitForExistence(timeout: 5), app.debugDescription)
        mcpSettings.tap()

        let addButton = app.buttons["mcp.add"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 4))
        addButton.tap()

        let name = app.textFields["mcp.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Native Files")
        let mcpURL = app.textFields["mcp.url"]
        mcpURL.tap()
        mcpURL.typeText("http://127.0.0.1:8765/mcp")
        app.buttons["mcp.save"].tap()

        let passwordPrompt = app.buttons["Not Now"]
        if passwordPrompt.waitForExistence(timeout: 3) {
            passwordPrompt.tap()
        }

        XCTAssertTrue(app.staticTexts["Native Files"].waitForExistence(timeout: 5))
        app.navigationBars["MCP Servers"].buttons["Done"].tap()
        app.navigationBars["Settings"].buttons["Done"].tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        composer.tap()
        composer.typeText("Read a file")
        app.buttons["chat.send"].tap()

        let allow = app.buttons["mcp.consent.allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Native Files"].exists)
        XCTAssertTrue(app.staticTexts["read"].exists)
        allow.tap()

        XCTAssertTrue(
            app.staticTexts["Tool finished."].waitForExistence(timeout: 15),
            app.debugDescription
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "mcp-tool-consent"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testOllamaBackendAdministrationListsAndDeletesModels() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()

        let kindPicker = app.buttons["connection.kind"]
        XCTAssertTrue(kindPicker.waitForExistence(timeout: 4))
        kindPicker.tap()
        let ollama = app.buttons["Ollama"]
        XCTAssertTrue(ollama.waitForExistence(timeout: 3))
        ollama.tap()

        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 3))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        openSettings(app)

        let backend = app.buttons["settings.backendAdmin"]
        XCTAssertTrue(backend.waitForExistence(timeout: 5), app.debugDescription)
        backend.tap()

        let loadedModel = app.staticTexts["admin.model.llama-test:latest"]
        if !loadedModel.waitForExistence(timeout: 3) {
            // The mock server keeps the seeded model in memory; re-seed it when a
            // previous run deleted it so this flow does not depend on test order.
            let reseedField = app.textFields["admin.pull.name"]
            XCTAssertTrue(reseedField.waitForExistence(timeout: 5), app.debugDescription)
            reseedField.tap()
            reseedField.typeText("llama-test:latest")
            app.buttons["admin.pull.submit"].tap()
        }
        XCTAssertTrue(loadedModel.waitForExistence(timeout: 8), app.debugDescription)

        let delete = app.buttons["admin.model.delete.llama-test:latest"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3), app.debugDescription)
        delete.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: loadedModel)
        waitForExpectations(timeout: 6)

        let pullField = app.textFields["admin.pull.name"]
        XCTAssertTrue(pullField.waitForExistence(timeout: 3))
        pullField.tap()
        pullField.typeText("pulled-test:latest")
        app.buttons["admin.pull.submit"].tap()

        XCTAssertTrue(
            app.staticTexts["admin.model.pulled-test:latest"].waitForExistence(timeout: 12),
            app.debugDescription
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "backend-administration-ollama"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testNotesCreateAutosaveReloadAndPin() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let notesButton = app.buttons["sidebar.notes"]
        XCTAssertTrue(notesButton.waitForExistence(timeout: 6))
        notesButton.tap()

        let newNote = app.buttons["notes.new"]
        XCTAssertTrue(newNote.waitForExistence(timeout: 5))
        attach(app.screenshot(), name: "ios-notes-list")
        newNote.tap()

        let titleField = app.textFields["note.title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        let existingTitle = (titleField.value as? String) ?? ""
        if !existingTitle.isEmpty {
            titleField.typeText(
                String(repeating: XCUIKeyboardKey.delete.rawValue, count: existingTitle.count)
            )
        }
        titleField.typeText("Native Note")

        let body = app.textViews["note.body"]
        XCTAssertTrue(body.exists)
        body.tap()
        body.typeText("This note was created natively. **Autosaved.**")

        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))

        app.buttons["note.pin"].tap()
        attach(app.screenshot(), name: "ios-note-editor")
        let backToNotes = app.navigationBars.buttons["Notes"]
        if backToNotes.waitForExistence(timeout: 2) {
            backToNotes.tap()
        }
        app.buttons["Done"].tap()

        openDrawer(app)
        notesButton.tap()
        let savedTitle = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Native Note")
        ).firstMatch
        XCTAssertTrue(savedTitle.waitForExistence(timeout: 5))
        attach(app.screenshot(), name: "ios-notes-list-pinned")
        XCTAssertTrue(app.staticTexts["Pinned"].exists)
    }

    func testFolderCreateAndOpen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let foldersButton = app.buttons["sidebar.folders"]
        XCTAssertTrue(foldersButton.waitForExistence(timeout: 6))
        foldersButton.tap()

        let newFolder = app.buttons["folders.new"]
        XCTAssertTrue(newFolder.waitForExistence(timeout: 5))
        newFolder.tap()

        let alert = app.alerts["New Folder"]
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        let nameField = alert.textFields["Folder name"]
        nameField.tap()
        nameField.typeText("Native Folder")
        alert.buttons["Save"].tap()

        XCTAssertTrue(
            app.navigationBars["Native Folder"].waitForExistence(timeout: 6)
        )
    }

    func testAutomationCreateAndRun() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let automationsButton = app.buttons["sidebar.automations"]
        XCTAssertTrue(automationsButton.waitForExistence(timeout: 6))
        automationsButton.tap()

        let newAutomation = app.buttons["automations.new"]
        XCTAssertTrue(newAutomation.waitForExistence(timeout: 5))
        attach(app.screenshot(), name: "ios-automations-list")
        newAutomation.tap()

        let nameField = app.textFields["automation.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Native Automation")
        let promptField = app.textFields["automation.prompt"]
        promptField.tap()
        promptField.typeText("Summarize the latest native progress.")
        attach(app.screenshot(), name: "ios-automation-editor")

        app.buttons["automation.create"].tap()
        let row = app.staticTexts.matching(identifier: "Native Automation").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        attach(app.screenshot(), name: "ios-automations-list-created")
        row.tap()

        XCTAssertTrue(app.navigationBars["Native Automation"].waitForExistence(timeout: 5))
        app.buttons["automation.runNow"].tap()
        let success = app.staticTexts["Success"]
        if !success.waitForExistence(timeout: 2) {
            app.swipeUp()
        }
        XCTAssertTrue(success.waitForExistence(timeout: 6))
        attach(app.screenshot(), name: "ios-automation-detail")
    }

    func testHandsFreeVoiceControlsAppearAndStop() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Speech permissions") { alert in
            for label in ["Allow", "OK", "Continue"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }
        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if notNow.waitForExistence(timeout: 2) {
            notNow.tap()
        }

        let handsFree = app.buttons["chat.handsFree"]
        XCTAssertTrue(handsFree.waitForExistence(timeout: 6), app.debugDescription)
        handsFree.tap()
        for _ in 0..<3 {
            app.tap()
        }

        let status = app.staticTexts["voice.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(
            app.descendants(matching: .any)["chat.composer"].exists,
            "The composer should be hidden while the voice dock is visible"
        )
        XCTAssertTrue(
            app.buttons["voice.mute"].exists || app.buttons["voice.retry"].exists,
            "The dock should expose mute, or retry when recognition is unavailable"
        )
        attach(app.screenshot(), name: "voice-dock")
        let stop = app.buttons["voice.end"]
        XCTAssertTrue(stop.waitForExistence(timeout: 3), app.debugDescription)
        stop.tap()

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: status)
        waitForExpectations(timeout: 5)
    }

    func testServerRecognitionStartsHandsFreeAndStops() throws {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Speech permissions") { alert in
            for label in ["Allow", "OK", "Continue"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }
        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if notNow.waitForExistence(timeout: 2) {
            notNow.tap()
        }

        openSettings(app)

        let recognition = app.buttons["settings.recognition"]
        XCTAssertTrue(recognition.waitForExistence(timeout: 5), app.debugDescription)
        recognition.tap()
        let serverOption = app.buttons["Server"].firstMatch
        XCTAssertTrue(serverOption.waitForExistence(timeout: 3), app.debugDescription)
        serverOption.tap()
        let serverCaption = app.staticTexts[
            "Server transcription records audio and uploads it to /audio/transcriptions."
        ]
        XCTAssertTrue(serverCaption.waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["Done"].tap()

        let handsFree = app.buttons["chat.handsFree"]
        XCTAssertTrue(handsFree.waitForExistence(timeout: 6), app.debugDescription)
        handsFree.tap()
        for _ in 0..<3 {
            app.tap()
        }
        let status = app.staticTexts["voice.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertFalse(
            app.descendants(matching: .any)["chat.composer"].exists,
            "The composer should be hidden while the voice dock is visible"
        )
        XCTAssertTrue(
            app.buttons["voice.mute"].exists || app.buttons["voice.retry"].exists,
            "The dock should expose mute, or retry when recognition is unavailable"
        )
        attach(app.screenshot(), name: "voice-dock")
        let stop = app.buttons["voice.end"]
        XCTAssertTrue(stop.waitForExistence(timeout: 3), app.debugDescription)
        stop.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: status)
        waitForExpectations(timeout: 5)

        // Reset the adapter so later runs keep the device path.
        openSettings(app)
        let resetRecognition = app.buttons["settings.recognition"]
        if resetRecognition.waitForExistence(timeout: 3) {
            resetRecognition.tap()
            let automatic = app.buttons["Automatic"].firstMatch
            if automatic.waitForExistence(timeout: 2) {
                automatic.tap()
            }
            app.buttons["Done"].tap()
        }
    }

    func testVoiceSettingsExposeServerTTSControls() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if notNow.waitForExistence(timeout: 2) {
            notNow.tap()
        }

        openSettings(app)
        attach(app.screenshot(), name: "settings-screen")

        let serverTTS = app.switches["settings.serverTTS"]
        XCTAssertTrue(serverTTS.waitForExistence(timeout: 5), app.debugDescription)
        if !serverTTS.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(serverTTS.waitForExistence(timeout: 3), app.debugDescription)
        if (serverTTS.value as? String) != "1" {
            serverTTS.tap()
            let enabled = NSPredicate(format: "value == '1'")
            expectation(for: enabled, evaluatedWith: serverTTS)
            waitForExpectations(timeout: 3)
        }

        let voicePicker = app.descendants(matching: .any)["settings.serverVoice"]
        XCTAssertTrue(voicePicker.waitForExistence(timeout: 6), app.debugDescription)
        let preview = app.buttons["settings.previewVoice"]
        if !preview.waitForExistence(timeout: 2) {
            // The Models section pushed the voice preview below the fold.
            app.swipeUp()
        }
        XCTAssertTrue(preview.waitForExistence(timeout: 3), app.debugDescription)
        app.swipeUp()
        XCTAssertTrue(
            app.buttons["settings.importLegacy"].waitForExistence(timeout: 3),
            app.debugDescription
        )
    }

    func testComposerPastesClipboardImageAsAttachment() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6))
        emailField.tap()
        emailField.typeText("native@example.test")

        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        if app.buttons["chat.openDrawer"].exists {
            openDrawer(app)
        }
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        composer.tap()

        UIPasteboard.general.image = UIGraphicsImageRenderer(
            size: CGSize(width: 12, height: 12)
        ).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }

        composer.press(forDuration: 1.0)
        let pasteItem = app.menuItems["Paste"]
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else {
            app.typeKey("v", modifierFlags: .command)
        }

        XCTAssertTrue(
            app.buttons["Remove Pasted Image.jpg"].waitForExistence(timeout: 8),
            app.debugDescription
        )
        attach(app.screenshot(), name: "composer-pasted-image")

        UIPasteboard.general.string = "pasted text"
        composer.press(forDuration: 1.0)
        let textPasteItem = app.menuItems["Paste"]
        XCTAssertTrue(textPasteItem.waitForExistence(timeout: 2))
        textPasteItem.tap()
        XCTAssertEqual(composer.value as? String, "pasted text")
    }

    func testComposerStaysAboveKeyboard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        if app.buttons["chat.openDrawer"].exists {
            openDrawer(app)
        }
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        composer.tap()

        UIPasteboard.general.string = """
        https://x.com/ollama/status/2131443943548260678?a=BELPSNcJvKT8Xb6wxJs&s=12
        Can you help me understand this announcement
        """
        composer.press(forDuration: 1.0)
        let pasteItem = app.menuItems["Paste"]
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else {
            app.typeKey("v", modifierFlags: .command)
        }

        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4), app.debugDescription)
        Thread.sleep(forTimeInterval: 0.8)
        attach(app.screenshot(), name: "composer-keyboard")
        XCTAssertLessThanOrEqual(
            composer.frame.maxY,
            keyboard.frame.minY + 1,
            "The keyboard should not cover the composer"
        )
        XCTAssertGreaterThan(
            composer.frame.maxY,
            keyboard.frame.minY - 120,
            "The composer should sit just above the keyboard, not double-offset"
        )

        app.buttons["chat.send"].tap()
        Thread.sleep(forTimeInterval: 0.25)
        attach(app.screenshot(), name: "composer-send-transition")
        XCTAssertTrue(
            markdownText(app, containing: "Native streaming").waitForExistence(timeout: 15),
            app.debugDescription
        )
    }

    func testNativeToolStatusAndCompletedReasoningLabel() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        if app.buttons["chat.openDrawer"].exists {
            openDrawer(app)
        }
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        composer.tap()
        composer.typeText("Fetch this post")
        app.buttons["chat.send"].tap()

        // Open WebUI's native function-calling path streams the `fetch_url`
        // call without a `status` event; the client derives the row. The
        // active ("Reading…") row can be shorter than the test's snapshot
        // cadence, so assert the settled row and the completed label.
        XCTAssertTrue(
            app.staticTexts["Read the web page"].waitForExistence(timeout: 10),
            app.debugDescription
        )
        let reasoning = app.buttons["chat.reasoning"]
        XCTAssertTrue(reasoning.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(reasoning.label, "Thought process")
        attach(app.screenshot(), name: "tool-status-thought-process")
    }

    /// Captures the evidence set for the tool-status/thinking-dots/composer
    /// work: pasted composer, active tool row, completed thought label, and an
    /// expanded reasoning chain. Kept separate so the assertions in the other
    /// tests stay fast and deterministic.
    func testEvidenceScreenshots() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        if app.buttons["chat.openDrawer"].exists {
            openDrawer(app)
        }
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 12), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        composer.tap()
        UIPasteboard.general.string = """
        https://x.com/ollama/status/2131443943548260678?a=BELPSNcJvKT8Xb6wxJs&s=12
        Can you fetch this post and help me understand the announcement
        """
        composer.press(forDuration: 1.0)
        let pasteItem = app.menuItems["Paste"]
        if pasteItem.waitForExistence(timeout: 2) {
            pasteItem.tap()
        } else {
            app.typeKey("v", modifierFlags: .command)
        }
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4), app.debugDescription)
        Thread.sleep(forTimeInterval: 0.8)
        attach(app.screenshot(), name: "evidence-composer-pasted")

        app.buttons["chat.send"].tap()
        XCTAssertTrue(
            app.staticTexts["Reading the web page"].waitForExistence(timeout: 10),
            app.debugDescription
        )
        attach(app.screenshot(), name: "evidence-fetch-active")

        XCTAssertTrue(
            app.staticTexts["Read the web page"].waitForExistence(timeout: 10),
            app.debugDescription
        )
        let reasoning = app.buttons["chat.reasoning"]
        XCTAssertTrue(reasoning.waitForExistence(timeout: 10), app.debugDescription)
        let firstCompleted = expectation(
            for: NSPredicate(format: "label == %@", "Thought process"),
            evaluatedWith: reasoning
        )
        wait(for: [firstCompleted], timeout: 15)
        attach(app.screenshot(), name: "evidence-fetch-complete")

        reasoning.tap()
        Thread.sleep(forTimeInterval: 0.3)
        attach(app.screenshot(), name: "evidence-thought-expanded")

        // Second turn: prove the web-search label uses the same derived path.
        composer.tap()
        composer.typeText("Search the web for native UI")
        app.buttons["chat.send"].tap()
        XCTAssertTrue(
            app.staticTexts["Searching the web"].waitForExistence(timeout: 10),
            app.debugDescription
        )
        attach(app.screenshot(), name: "evidence-search-active")
        XCTAssertTrue(
            app.staticTexts["Searched the web"].waitForExistence(timeout: 10),
            app.debugDescription
        )
        // Let the answer tokens (including the heading) arrive so the capture
        // shows markdown rendered mid-stream, not just the pre-tool sentence.
        Thread.sleep(forTimeInterval: 0.35)
        attach(app.screenshot(), name: "evidence-search-streaming")

        // The status row settles when the tool finishes, but the turn (and the
        // dots) stay live until the final token. Wait for both completed
        // disclosures before capturing the finished search turn.
        let completedLabels = app.staticTexts.matching(
            NSPredicate(format: "label == %@", "Thought process")
        )
        let bothCompleted = expectation(
            for: NSPredicate(format: "count >= 2"),
            evaluatedWith: completedLabels
        )
        wait(for: [bothCompleted], timeout: 15)
        attach(app.screenshot(), name: "evidence-search-complete")
    }

    /// Drives the debug-only deterministic voice states through the real dock
    /// controls: live listening, speaking/interrupt, mute, retry, end, and the
    /// connected Realtime approval -> minimize -> restore path.
    func testVoiceDemoStates() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass")
        app.buttons["signin.submit"].tap()

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }
        XCTAssertTrue(
            app.buttons["chat.openDrawer"].waitForExistence(timeout: 15),
            app.debugDescription
        )

        let status = app.staticTexts["voice.status"]
        let composer = app.descendants(matching: .any)["chat.composer"]

        func launchDemo(_ mode: String) {
            app.terminate()
            app.launchArguments = ["--ui-testing", "--voice-demo", mode]
            app.launch()
            if notNow.waitForExistence(timeout: 2) {
                notNow.tap()
            }
        }

        launchDemo("standard_listening")
        XCTAssertTrue(status.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(status.label, "Listening")
        XCTAssertFalse(composer.exists)
        XCTAssertTrue(app.buttons["voice.mute"].exists)
        XCTAssertTrue(app.buttons["voice.interrupt"].exists)
        XCTAssertTrue(app.buttons["voice.end"].exists)

        app.buttons["voice.mute"].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 2))
        XCTAssertEqual(status.label, "Mic muted")
        app.buttons["voice.mute"].tap()
        XCTAssertEqual(status.label, "Listening")

        launchDemo("standard_speaking")
        XCTAssertTrue(status.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(status.label, "Speaking")
        XCTAssertTrue(app.staticTexts["voice.caption"].exists)
        app.buttons["voice.interrupt"].tap()
        XCTAssertEqual(status.label, "Listening")

        launchDemo("standard_failed")
        let retry = app.buttons["voice.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(status.label, "Something went wrong")
        retry.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 2))
        XCTAssertEqual(status.label, "Listening")

        app.buttons["voice.end"].tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(status.exists)

        launchDemo("realtime_approval")
        XCTAssertTrue(status.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(status.label, "Review the approval in chat")
        let approvalBanner = app.buttons["realtime.approvalBanner"]
        XCTAssertTrue(approvalBanner.waitForExistence(timeout: 3), app.debugDescription)
        approvalBanner.tap()
        let minimized = app.buttons["realtime.minimizedPill"]
        XCTAssertTrue(minimized.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertTrue(composer.waitForExistence(timeout: 2))
        minimized.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 3))
        XCTAssertEqual(status.label, "Review the approval in chat")
        XCTAssertFalse(composer.exists)

        launchDemo("realtime_speaking")
        XCTAssertTrue(status.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(status.label, "Speaking")
        app.buttons["voice.interrupt"].tap()
        XCTAssertEqual(status.label, "Listening")
        app.buttons["voice.end"].tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 4), app.debugDescription)
    }

    func testSplitViewKeyboardFramesDoNotMoveComposer() throws {
        // The app posts the same keyboard frames iOS can send while another
        // app in Split View owns the keyboard; none may move the composer.
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--link-demo", "--keyboard-split-demo"]
        app.launch()

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 12), app.debugDescription)
        let window = app.windows.firstMatch
        Thread.sleep(forTimeInterval: 1)
        let before = composer.frame
        Thread.sleep(forTimeInterval: 4)
        let after = composer.frame
        attach(app.screenshot(), name: "keyboard-split-frames")

        XCTAssertGreaterThan(
            after.minY,
            window.frame.height * 0.5,
            "A Split View keyboard frame must not push the composer to the top"
        )
        XCTAssertLessThanOrEqual(
            abs(after.maxY - before.maxY),
            10,
            "Another app's keyboard frame must not move the composer"
        )
    }

    /// iPad landscape keeps the permanent split sidebar and caps the composer
    /// and transcript at the 760 pt reading width instead of stretching across
    /// the detail pane.
    func testIPadLandscapeLayoutCapsReadingWidth() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .pad,
            "iPad-only landscape layout check"
        )
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }
        XCUIDevice.shared.orientation = .landscapeLeft

        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 6))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        passwordField.typeText("native-pass\n")

        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 3) {
            notNow.tap()
        }

        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(
            app.buttons["chat.openDrawer"].exists,
            "Landscape iPad should use the permanent split sidebar"
        )

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        Thread.sleep(forTimeInterval: 0.6)
        let window = app.windows.firstMatch.frame
        let composerFrame = composer.frame
        XCTAssertGreaterThan(window.width, 900, "Expected landscape iPad width")
        XCTAssertLessThanOrEqual(
            composerFrame.width,
            760,
            "The landscape iPad composer must be capped at 760 pt"
        )
        XCTAssertLessThan(
            composerFrame.width,
            window.width * 0.72,
            "The landscape iPad composer must not span the window"
        )

        composer.tap()
        composer.typeText("Show me the native streaming response")
        app.buttons["chat.send"].tap()
        let reply = markdownText(app, containing: "Native streaming")
        XCTAssertTrue(reply.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertLessThanOrEqual(
            reply.frame.width,
            760,
            "The landscape iPad transcript must be capped at 760 pt"
        )
        attach(app.screenshot(), name: "ipad-landscape-capped-width")

        XCTAssertTrue(app.buttons["sidebar.settings"].exists)
    }

    func testBareURLsOpenInAppBrowser() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--link-demo"]
        app.launch()

        let link = app.links["https://gemini.google/mac"]
        XCTAssertTrue(link.waitForExistence(timeout: 12), app.debugDescription)
        link.tap()

        let close = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Close", "Done"])
        ).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
        close.tap()
    }

    /// Sending keeps the new message on screen and its long press offers Copy,
    /// Select Text, Share, and Message Info. Copy dismisses through the menu,
    /// and Select swaps in native range selection.
    func testUserMessageLongPressMenuCopiesAndSelects() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--ui-testing-reset", "--ui-testing-no-autofocus"]
        app.launch()

        app.buttons["onboarding.setUpConnection"].tap()
        let urlField = app.textFields["connection.baseURL"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 6))
        urlField.tap()
        urlField.typeText("http://127.0.0.1:8765")
        app.buttons["connection.save"].tap()

        let emailField = app.textFields["signin.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("native@example.test")
        let passwordField = app.secureTextFields["signin.password"]
        passwordField.tap()
        // Return submits the field and dismisses the keyboard, so the system
        // Save Password sheet (if it appears) has tappable buttons.
        passwordField.typeText("native-pass\n")

        let composer = app.descendants(matching: .any)["chat.composer"]
        XCTAssertTrue(
            composer.waitForExistence(timeout: 15),
            app.debugDescription
        )
        // Signing in can leave the keyboard and the system Save Password
        // sheet over the workspace. Backgrounding and returning clears both
        // without touching the signed-in account.
        XCUIDevice.shared.press(.home)
        app.activate()
        Thread.sleep(forTimeInterval: 0.6)
        dismissSystemPrompts(app)

        openDrawer(app)
        let newChat = app.buttons["sidebar.newChat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 5), app.debugDescription)
        newChat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        XCTAssertTrue(composer.waitForExistence(timeout: 8), app.debugDescription)
        dismissSystemPrompts(app)
        composer.tap()
        composer.typeText("Send flight probe")

        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 2))
        send.tap()

        let sent = app.staticTexts["Send flight probe"]
        XCTAssertTrue(sent.waitForExistence(timeout: 6), app.debugDescription)
        // Let the flight land and the reply begin; the sent bubble is the row
        // the long press targets.
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(sent.isHittable, app.debugDescription)

        sent.press(forDuration: 1.0)
        let copy = app.buttons["Copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["Select Text"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["Message Info"].exists, app.debugDescription)
        let share = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Share")
        ).firstMatch
        XCTAssertTrue(share.exists, app.debugDescription)

        let copyHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: copy
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [copyHittable], timeout: 3),
            .completed
        )
        copy.tap()
        // Let the lifted bubble and its menu finish dismissing before the next
        // press, or the second press lands on the dismiss animation.
        let menuClosed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["Copy"]
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [menuClosed], timeout: 3),
            .completed
        )

        sent.press(forDuration: 1.0)
        let select = app.buttons["Select Text"]
        XCTAssertTrue(select.waitForExistence(timeout: 3), app.debugDescription)
        select.tap()

        let selection = app.descendants(matching: .any)["chat.userMessage.selection"]
        XCTAssertTrue(
            selection.waitForExistence(timeout: 3),
            app.debugDescription
        )

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "user-message-menu"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
