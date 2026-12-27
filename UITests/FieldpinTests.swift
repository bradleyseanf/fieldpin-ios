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
        capture("Watch")
        tap(app.buttons["Help and privacy"])
        XCTAssertTrue(app.descendants(matching: .any)["guide.privacy"].waitForExistence(timeout: 5))
        tap(app.buttons["Done"])
        tap(app.tabBars.buttons["Routes"])
        XCTAssertTrue(app.staticTexts["Reservoir loop"].waitForExistence(timeout: 6))
        capture("Routes")
        tap(app.buttons["How to add a map"])
        XCTAssertTrue(app.navigationBars["Using routes"].waitForExistence(timeout: 4))
        tap(app.buttons["Done"])
        tap(app.tabBars.buttons["Camera"])
        XCTAssertTrue(app.buttons["camera.open"].waitForExistence(timeout: 5))
        capture("Camera")
        tap(app.buttons["Camera options"])
        XCTAssertTrue(app.switches["Watch preview"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Video sound"].exists)
        capture("Options")
        tap(app.buttons["Done"])
        tap(app.tabBars.buttons["Home"])
        XCTAssertTrue(app.buttons["home.connect"].waitForExistence(timeout: 5))
        capture("Home")
        tap(app.buttons["home.connect"])
        XCTAssertTrue(app.navigationBars["Home Assistant"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Find devices"].isEnabled)
        capture("Home setup")
        tap(app.buttons["Cancel"])
        tap(app.tabBars.buttons["Watch"])
        XCTAssertTrue(app.buttons["watch.choose"].exists)
    }
}
