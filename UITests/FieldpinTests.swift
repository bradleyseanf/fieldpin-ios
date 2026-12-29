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
        tap(app.buttons["guide.coffee"])
        XCTAssertTrue(app.navigationBars["Support Fieldpin"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Buy me a coffee"].exists)
        capture("Support")
        // Duo presents Back in the system rail, outside the title bar.
        let back = app.buttons["BackButton"]
        tap(back.exists ? back : app.navigationBars["Support Fieldpin"].buttons.firstMatch)
        let policy = app.descendants(matching: .any)["guide.privacy"]
        for _ in 0..<3 where !policy.exists { app.swipeUp() }
        XCTAssertTrue(policy.waitForExistence(timeout: 5))
        capture("Privacy")
        // Scrolling the Duo sheet hides the title and Done until you scroll back.
        if !app.buttons["guide.done"].isHittable { app.swipeDown() }
        tap(app.buttons["guide.done"])
        tap(app.buttons["setup.explore"])
        // TabView becomes a system toolbar on the compact Duo display.
        let home = app.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        let destinations = app.tabBars.buttons["Home"].exists ? app.tabBars.buttons : app.toolbars.buttons
        XCTAssertTrue(destinations["Home"].isSelected)
        capture("Dashboard")
        tap(destinations["Maps"])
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
        tap(app.buttons["maps.workout"])
        XCTAssertTrue(app.switches["area.workout"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["workout.automatic"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["watch.store.workout"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["watch.store.wayloom"].exists)
        tap(app.buttons["workout.done"])
        tap(app.buttons["Map options"])
        tap(app.buttons["Planned routes"])
        XCTAssertTrue(app.buttons["routes.import"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["Reservoir loop"].exists)
        capture("Routes")
        tap(app.buttons["routes.help"])
        XCTAssertTrue(app.navigationBars["Using routes"].waitForExistence(timeout: 4))
        tap(app.buttons["routes.help.close"])
        tap(app.buttons["routes.close"])
        tap(destinations["Camera"])
        XCTAssertTrue(app.buttons["camera.open"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["camera.pair"].exists)
        capture("Camera")
        tap(app.buttons["Camera options"])
        XCTAssertTrue(app.switches["Live view"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Video sound"].exists)
        capture("Options")
        tap(app.buttons["Done"])
        tap(destinations["Home"])
        tap(app.buttons["dashboard.controls"])
        XCTAssertTrue(destinations["Controls"].isSelected)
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
        tap(destinations["Home"])
        tap(destinations["Controls"])
        XCTAssertTrue(app.textFields["home.address"].exists)
        tap(destinations["Watch"])
        XCTAssertTrue(app.buttons["watch.choose"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["setup.explore"].exists)
        let workout = app.buttons["watch.product.workout"]
        if !workout.isHittable { app.swipeUp() }
        tap(workout)
        XCTAssertTrue(app.staticTexts["workout.automatic"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Wayloom app required."].exists)
        XCTAssertFalse(app.switches["area.workout"].isEnabled)
        capture("Workout setup")
        let manual = app.buttons["Map screen missing?"]
        if !manual.isHittable { app.swipeUp() }
        XCTAssertFalse(app.staticTexts["workout.layout"].exists)
        tap(manual)
        let layout = app.staticTexts["workout.layout"]
        if !layout.waitForExistence(timeout: 2) { app.swipeUp() }
        XCTAssertTrue(layout.waitForExistence(timeout: 4))
        XCTAssertTrue(app.otherElements["Run or Walk, then Settings"].exists)
        XCTAssertTrue(app.otherElements["Data Screens, then Add New"].exists)
        let lastStep = app.otherElements["Connect IQ Fields, then Wayloom Workout"]
        if !lastStep.isHittable { app.swipeUp() }
        XCTAssertTrue(lastStep.waitForExistence(timeout: 4))
        capture("Workout steps")
        if !app.buttons["workout.done"].isHittable { app.swipeDown() }
        tap(app.buttons["workout.done"])
        XCTAssertTrue(app.buttons["watch.product.wayloom"].waitForExistence(timeout: 5))
        capture("Watch")
        if !app.buttons["watch.install"].isHittable { app.swipeUp() }
        tap(app.buttons["watch.install"])
        XCTAssertTrue(app.navigationBars["Install watch apps"].waitForExistence(timeout: 5))
        for key in ["wayloom", "stillcue", "roomtap", "thermlet", "workout"] {
            let row = app.descendants(matching: .any)["guide.store." + key]
            if !row.exists { app.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 4), key)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        }
        let files = NSPredicate(format: "label CONTAINS[c] 'USB' OR label CONTAINS[c] '.zip' OR label CONTAINS[c] '.prg'")
        XCTAssertFalse(app.staticTexts.matching(files).firstMatch.exists)
        if !manual.isHittable { app.swipeUp() }
        XCTAssertTrue(manual.waitForExistence(timeout: 4))
        capture("Connect IQ")
        if !app.buttons["Done"].isHittable { app.swipeDown() }
        tap(app.buttons["Done"])
        if !app.buttons["watch.product.wayloom"].isHittable { app.swipeDown() }
        tap(app.buttons["watch.product.wayloom"])
        XCTAssertTrue(app.navigationBars["Watch app"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["watch.store.wayloom"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.switches["area.workout"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.switches["area.workout"].isEnabled)
        capture("Workout")
        if !app.buttons["workout.help"].isHittable { app.swipeUp() }
        tap(app.buttons["workout.help"])
        XCTAssertTrue(app.descendants(matching: .any)["watch.store.workout"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["workout.automatic"].exists)
        capture("Workout from Wayloom")
        tap(app.buttons["workout.done"])
        if !app.buttons["Open Maps"].isHittable { app.swipeDown() }
        tap(app.buttons["Open Maps"])
        XCTAssertTrue(destinations["Maps"].waitForExistence(timeout: 4))
        XCTAssertTrue(destinations["Maps"].isSelected)
    }
}
