import XCTest

final class SettingsWindowUITests: ShichiZipUITestCase {
    override var launchesInSetUp: Bool { false }

    func testSettingsTemporaryFilesAndBenchmark() throws {
        try launch()
        step("Options navigation, resize and RPM search", checkOptions)
        step("Inspect only the private temporary root", checkTemporaryFilesWindow)
        step("Benchmark: auto-start, stop, restart and close while running", checkBenchmark)
    }

    private func checkOptions() {
        openSettings()

        let window = app.windows.firstMatch
        let title = window.staticTexts["Options"]
        let languagePicker = window.popUpButtons.matching(identifier: "settings.language").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(languagePicker.isHittable)
        XCTAssertGreaterThanOrEqual(languagePicker.frame.minY, title.frame.maxY)

        let widthBeforeResize = window.frame.width
        let rightEdge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -1, dy: 0))
        let inwardDragTarget = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: widthBeforeResize * 0.6, dy: 0))
        rightEdge.click(forDuration: 0.2, thenDragTo: inwardDragTarget)

        let initialWindowFrame = window.frame
        XCTAssertLessThan(initialWindowFrame.width, widthBeforeResize - 1,
                          "Dragging the right edge must actually shrink the window.")
        XCTAssertGreaterThanOrEqual(initialWindowFrame.width, 660)

        settingsNavigation("archives").click()
        app.typeKey(.downArrow, modifierFlags: [])
        let preset = window.descendants(matching: .any).matching(
            identifier: "settings.shortcutPreset",
        ).firstMatch
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        XCTAssertTrue(preset.isHittable)
        XCTAssertTrue(window.frame.contains(preset.frame))

        let fileTypesNavigation = settingsNavigation("fileTypes")
        XCTAssertTrue(fileTypesNavigation.waitForExistence(timeout: 10))
        XCTAssertTrue(fileTypesNavigation.isHittable)
        fileTypesNavigation.click()

        let searchField = app.searchFields.matching(
            identifier: "settings.fileTypeSearch",
        ).firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        XCTAssertTrue(searchField.isHittable)
        XCTAssertEqual(window.frame.width, initialWindowFrame.width, accuracy: 1)
        XCTAssertEqual(window.frame.height, initialWindowFrame.height, accuracy: 1)
        XCTAssertTrue(fileTypesNavigation.isHittable)
        let unrelatedType = window.staticTexts["7Z Archive"]
        XCTAssertTrue(unrelatedType.waitForExistence(timeout: 5))
        searchField.click()
        // A phonetic input method can leave synthesized letters in composition.
        app.pasteText("rpm")
        XCTAssertEqual(searchField.value as? String, "rpm")

        XCTAssertTrue(window.staticTexts["Linux RPM Archive"].waitForExistence(timeout: 10))
        XCTAssertTrue(window.staticTexts[".rpm"].waitForExistence(timeout: 10))
        XCTAssertFalse(unrelatedType.exists)

        settingsNavigation("extensions").click()
        XCTAssertTrue(
            app.textFields.matching(
                identifier: "settings.quickLook.expansionDepth",
            ).firstMatch.waitForExistence(timeout: 5),
        )

        app.typeKey("w", modifierFlags: .command)
        waitForRemoval(settingsNavigation("extensions"))
        XCTAssertTrue(leftPaneTable.isHittable)
    }

    private func checkTemporaryFilesWindow() {
        // Open via Tools menu
        app.menuBars.menuBarItems["Tools"].click()
        app.menuBars.menuBarItems["Tools"].menus.menuItems["Delete Temporary Files…"].click()

        // The window should appear with its table and controls
        let table = app.tables.matching(identifier: "deleteTempFiles.tableView").firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 10),
                      "Delete Temporary Files table should appear")

        // The path field is a non-editable NSTextField, which XCUI may
        // expose as either a textField or staticText depending on its state.
        let pathField = app.descendants(matching: .any)
            .matching(identifier: "deleteTempFiles.pathField").firstMatch
        XCTAssertTrue(pathField.waitForExistence(timeout: 5), "Path field should exist")

        let statusLabel = app.staticTexts.matching(identifier: "deleteTempFiles.statusLabel").firstMatch
        XCTAssertTrue(statusLabel.exists, "Status label should exist")

        let deleteButton = app.buttons.matching(identifier: "deleteTempFiles.deleteButton").firstMatch
        XCTAssertTrue(deleteButton.exists, "Delete button should exist")

        let refreshButton = app.buttons.matching(identifier: "deleteTempFiles.refreshButton").firstMatch
        XCTAssertTrue(refreshButton.exists, "Refresh button should exist")

        let expectedDirectory = app.launchEnvironment["SHICHIZIP_UI_TEST_DIRECTORY"].map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        XCTAssertNotNil(expectedDirectory)
        XCTAssertEqual(pathField.value as? String, expectedDirectory)
        app.typeKey("w", modifierFlags: .command)
        waitForRemoval(table)
        XCTAssertTrue(leftPaneTable.isHittable)
    }
}

private extension SettingsWindowUITests {
    func openSettings() {
        XCTAssertTrue(fileManagerWindow.waitForExistence(timeout: 10))
        app.menuBars.menuBarItems["Tools"].click()
        app.menuBars.menuBarItems["Tools"].menus.menuItems["Options"].click()
        XCTAssertTrue(settingsNavigation("general").waitForExistence(timeout: 10))
    }

    func settingsNavigation(_ destination: String) -> XCUIElement {
        app.descendants(matching: .any).matching(
            identifier: "settings.navigation.\(destination)",
        ).firstMatch
    }
}
