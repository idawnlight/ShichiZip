import XCTest

extension SettingsWindowUITests {
    func checkBenchmark() {
        app.menuBars.menuBarItems["Tools"].click()
        app.menuBars.menuBarItems["Tools"].menus.menuItems["Benchmark"].click()

        let dictPopup = app.popUpButtons.matching(identifier: "benchmark.dictionary").firstMatch
        XCTAssertTrue(dictPopup.waitForExistence(timeout: 10),
                      "Benchmark dictionary popup should appear")

        let threadsPopup = app.popUpButtons.matching(identifier: "benchmark.threads").firstMatch
        XCTAssertTrue(threadsPopup.exists, "Threads popup should exist")

        let passesPopup = app.popUpButtons.matching(identifier: "benchmark.passes").firstMatch
        XCTAssertTrue(passesPopup.exists, "Passes popup should exist")

        let memoryLabel = app.staticTexts.matching(identifier: "benchmark.memoryLabel").firstMatch
        XCTAssertTrue(memoryLabel.exists, "Memory label should exist")

        let restartBtn = app.buttons.matching(identifier: "benchmark.restartButton").firstMatch
        XCTAssertTrue(restartBtn.exists, "Restart button should exist")

        let stopBtn = app.buttons.matching(identifier: "benchmark.stopButton").firstMatch
        XCTAssertTrue(stopBtn.exists, "Stop button should exist")

        let enabled = NSPredicate(format: "isEnabled == YES")
        let elapsed = app.staticTexts["benchmark.elapsedLabel"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
        let ticking = NSPredicate(format: "value MATCHES '[1-9][0-9]* s'")
        for _ in 0 ..< 2 {
            wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: stopBtn)], timeout: 10)
            // Do not accept the initial zero or the fractional final duration.
            wait(for: [XCTNSPredicateExpectation(predicate: ticking, object: elapsed)], timeout: 10)
            stopBtn.click()
            wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: restartBtn)], timeout: 15)
            restartBtn.click()
        }
        wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: stopBtn)], timeout: 10)
        app.typeKey(.escape, modifierFlags: [])
        waitForRemoval(dictPopup)
        XCTAssertTrue(leftPaneTable.isHittable)
        XCTAssertEqual(app.state, .runningForeground)
    }
}
