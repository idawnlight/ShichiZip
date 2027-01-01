import XCTest

/// Tests for notification-driven menu and toolbar refresh code paths.
final class MenuRefreshUITests: ShichiZipUITestCase {
    func testDualPaneToggleDoesNotCrash() {
        let window = fileManagerWindow
        XCTAssertTrue(window.waitForExistence(timeout: 10))

        // Enable dual pane
        app.menuBars.menuBarItems["View"].click()
        let dualPaneItem = app.menuBars.menuBarItems["View"].menus.menuItems["2 Panels"]
        if dualPaneItem.waitForExistence(timeout: 3) {
            dualPaneItem.click()
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }

        usleep(500_000)

        // Disable dual pane
        app.menuBars.menuBarItems["View"].click()
        let dualPaneItem2 = app.menuBars.menuBarItems["View"].menus.menuItems["2 Panels"]
        if dualPaneItem2.waitForExistence(timeout: 3) {
            dualPaneItem2.click()
        } else {
            app.typeKey(.escape, modifierFlags: [])
        }

        usleep(500_000)
        XCTAssertTrue(app.state == .runningForeground,
                      "App should survive dual-pane toggle")
    }
}

extension ToolbarStyleMenuUITests {
    func checkLanguageRoundTrip() throws {
        app.menuBars.menuBarItems["Tools"].click()
        app.menuBars.menuBarItems["Tools"].menus.menuItems["Options"].click()
        let popup = app.popUpButtons["settings.language"]
        XCTAssertTrue(popup.waitForExistence(timeout: 10))
        let original = try XCTUnwrap(popup.value as? String)
        XCTAssertEqual(original, "English")
        let settings = app.windows.firstMatch
        let general = app.descendants(matching: .any).matching(identifier: "settings.navigation.general").firstMatch
        let language = "zh-Hans"
        let native = try XCTUnwrap(Locale(identifier: language).localizedString(forIdentifier: language))
        let english = try XCTUnwrap(Locale(identifier: "en").localizedString(forIdentifier: language))
        func select(_ name: String, window: String, page: String, menu: String, toolbar: String) {
            popup.click()
            let choice = popup.menus.menuItems[name]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.click()
            expectation(for: NSPredicate(format: "title CONTAINS %@", window), evaluatedWith: settings)
            expectation(for: NSPredicate(format: "label == %@", page), evaluatedWith: general)
            waitForExpectations(timeout: 5)
            XCTAssertTrue(app.menuBars.menuBarItems[menu].waitForExistence(timeout: 5))
            XCTAssertTrue(app.toolbars.buttons[toolbar].waitForExistence(timeout: 5))
            XCTAssertEqual(app.state, .runningForeground)
        }
        select("\(native) – \(english)", window: "选项", page: "通用", menu: "工具", toolbar: "添加")
        select(original, window: "Options", page: "General", menu: "Tools", toolbar: "Add")
        XCTAssertEqual(popup.value as? String, original)
        app.typeKey("w", modifierFlags: .command)
        waitForRemoval(popup)
        XCTAssertTrue(leftPaneTable.isHittable)
    }
}
