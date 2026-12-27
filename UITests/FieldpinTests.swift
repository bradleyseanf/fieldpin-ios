import XCTest

@MainActor
final class FieldpinTests: XCTestCase {
    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func tap(_ e: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard e.waitForExistence(timeout: 6) else {
            XCTFail("Missing \(e.description)", file: file, line: line)
            return
        }
        e.tap()
    }

    func testPhoneScreens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["watch.choose"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        capture("Setup")
        tap(app.buttons["Help and privacy"])
        XCTAssertTrue(app.staticTexts["By Bradley Florence"].waitForExistence(timeout: 5))
        capture("About")
        let policy = app.descendants(matching: .any)["guide.privacy"]
        for _ in 0..<3 where !policy.exists { app.swipeUp() }
        XCTAssertTrue(policy.waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        tap(app.buttons["setup.explore"])
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Home"].isSelected)
        capture("Dashboard")
        tap(app.tabBars.buttons["Maps"])
        XCTAssertTrue(app.buttons["Map options"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Reservoir loop"].exists)
        if app.buttons["Explore saved map"].exists {
            capture("Area")
            tap(app.buttons["Explore saved map"])
            XCTAssertTrue(app.buttons["Reset"].waitForExistence(timeout: 5))
            tap(app.buttons["Done"])
        } else {
            XCTAssertTrue(app.buttons["area.download"].waitForExistence(timeout: 5))
            capture("Maps")
            tap(app.buttons["How maps work"])
            XCTAssertTrue(app.navigationBars["Using maps"].waitForExistence(timeout: 5))
            tap(app.buttons["Done"])
        }
        tap(app.buttons["Map options"])
        tap(app.buttons["Planned routes"])
        XCTAssertTrue(app.buttons["routes.import"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Reservoir loop"].exists)
        capture("Routes")
        tap(app.buttons["routes.help"])
        XCTAssertTrue(app.navigationBars["Using routes"].waitForExistence(timeout: 4))
        tap(app.buttons["routes.help.close"])
        tap(app.buttons["routes.close"])
        tap(app.tabBars.buttons["Camera"])
        XCTAssertTrue(app.buttons["camera.open"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["camera.pair"].exists)
        capture("Camera")
        tap(app.buttons["Camera options"])
        XCTAssertTrue(app.switches["Live view"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Video sound"].exists)
        capture("Options")
        tap(app.buttons["Done"])
        tap(app.tabBars.buttons["Home"])
        tap(app.buttons["dashboard.controls"])
        XCTAssertTrue(app.tabBars.buttons["Controls"].isSelected)
        XCTAssertTrue(app.textFields["home.address"].waitForExistence(timeout: 5))
        let learn = app.descendants(matching: .any)["home.learn"]
        XCTAssertTrue(learn.waitForExistence(timeout: 3))
        XCTAssertEqual(learn.label, "What is Home Assistant?")
        XCTAssertGreaterThanOrEqual(learn.frame.height, 44)
        XCTAssertFalse(app.buttons["home.signin"].isEnabled)
        XCTAssertEqual(app.secureTextFields.count, 0)
        capture("Controls")
        tap(app.textFields["home.address"])
        app.textFields["home.address"].typeText("192.168.1.8")
        XCTAssertTrue(app.buttons["home.signin"].isEnabled)
        XCTAssertTrue(app.staticTexts["home.destination"].waitForExistence(timeout: 3))
        tap(app.buttons["home.keyboard.done"])
        XCTAssertTrue(app.staticTexts["home.privacy"].exists)
        capture("Controls entry")
        tap(app.tabBars.buttons["Home"])
        tap(app.tabBars.buttons["Controls"])
        XCTAssertTrue(app.textFields["home.address"].exists)
        tap(app.tabBars.buttons["Watch"])
        XCTAssertTrue(app.buttons["watch.choose"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["setup.explore"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'watch.product.'")).count, 4)
        capture("Watch")
        tap(app.buttons["watch.product.wayloom"])
        XCTAssertTrue(app.navigationBars["Watch app"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Wayloom Workout'")).firstMatch.exists)
        capture("Workout")
        tap(app.buttons["Open Maps"])
        XCTAssertTrue(app.tabBars.buttons["Maps"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.tabBars.buttons["Maps"].isSelected)
    }
}
