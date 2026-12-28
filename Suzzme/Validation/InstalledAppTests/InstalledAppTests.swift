import XCTest

/// Exercises the installed Debug app with its production entry point. This
/// runner never resets the container, signs in, or changes a system permission.
final class InstalledAppTests: XCTestCase {
    @MainActor private func launch(_ mode: String, appearance: String = "light") -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "rehan.Suzzme")
        app.launchArguments = [mode, "-suzzme.appearance", appearance]
        app.launch()
        return app
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        guard app.state == .runningForeground else {
            XCTFail("Suzzme must be in front for a screenshot")
            return
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor func testCompanionNavigation() throws {
        continueAfterFailure = false
        let app = launch("--app")
        let tabs = app.tabBars.firstMatch.buttons
        XCTAssertTrue(tabs["Today"].waitForExistence(timeout: 35))
        XCTAssertTrue(tabs["Today"].isSelected)
        // Only record screenshots of the signed-out state.
        let isGuest = app.buttons["suzzme-companion-sign-in"].waitForExistence(timeout: 5)
        if isGuest { capture(app, "iphone-today") }
        tabs["Summary"].tap()
        XCTAssertTrue(app.navigationBars["Daily Summary"].waitForExistence(timeout: 8))
        if isGuest { capture(app, "iphone-summary") }
        tabs["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
        if isGuest { capture(app, "iphone-settings") }
        let voice = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "Voice")
        ).firstMatch
        XCTAssertTrue(voice.waitForExistence(timeout: 8))
        voice.tap()
        XCTAssertTrue(app.navigationBars["Voice"].waitForExistence(timeout: 8))
        if isGuest { capture(app, "iphone-voice") }
        app.navigationBars.buttons.firstMatch.tap()
        tabs["Today"].tap()
        XCTAssertTrue(tabs["Today"].isSelected)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor func testSignInChoicesAndEmailForm() {
        continueAfterFailure = false
        let app = launch("--auth")
        let google = app.buttons["suzzme-sign-in-google"]
        XCTAssertTrue(google.waitForExistence(timeout: 20))
        XCTAssertTrue(google.isEnabled)
        XCTAssertTrue(app.buttons["suzzme-continue-local"].exists)
        app.buttons["suzzme-sign-in-email"].tap()
        XCTAssertTrue(app.textFields["suzzme-email-address"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.secureTextFields["suzzme-email-password"].exists)
        app.buttons["suzzme-email-submit"].tap()
        XCTAssertTrue(app.staticTexts["Enter your email and password."].waitForExistence(timeout: 8))
    }

    @MainActor func testAppearanceAndSetup() {
        continueAfterFailure = false
        let app = launch("--mascot-selection", appearance: "dark")
        XCTAssertTrue(app.buttons["suzzme-mascot-color-continue"].waitForExistence(timeout: 35))
        capture(app, "iphone-color-dark")
        app.terminate()
        let onboarding = launch("--onboarding", appearance: "dark")
        XCTAssertTrue(onboarding.buttons["Skip setup"].waitForExistence(timeout: 35))
        XCTAssertFalse(onboarding.alerts.firstMatch.exists)
    }
}
