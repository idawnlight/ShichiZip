import XCTest

final class UnifiedToolbarUITests: ShichiZipUITestCase {
    override var launchesInSetUp: Bool { false }

    func testUnifiedPathEditingDisplayModesAndGroupVisibility() throws {
        let root = try makeTemporaryDirectory(named: "ToolbarTitle").appending(component: "Toolbar")
        let directory = root.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try launch(preferences: ["FileManager.ToolbarStyle": "unified", "FileManager.ToolbarShowButtonText": false])
        XCTAssertTrue(fileManagerWindow.waitForExistence(timeout: 10))
        fileManagerWindow.buttons["Up One Level"].rightClick()
        app.menuItems["Icon Only"].click()
        try step("Open and dismiss the title editor", checkRightClickOnTitleOpensPathEditor)
        step("Click outside without navigating", checkClickOutsidePathEditorCancelsWithoutNavigating)
        try step("Correct an invalid path with restored keyboard focus", checkInvalidPathKeepsEditorOpenForCorrection)
        try step("Edit the exact path inside an archive", checkArchiveSubfolderUsesOriginalAddressBarPath)
        step("Return to a physical directory") {
            openPathEditor()
            let field = fileManagerWindow.textFields["fileManager.titlePathField"]
            field.selectAll()
            field.pasteText(root.path)
            app.typeKey(.return, modifierFlags: [])
            waitForPathEditorToClose()
            let child = leftPaneTable.cells.staticTexts[directory.lastPathComponent]
            XCTAssertTrue(child.waitForExistence(timeout: 5))
            child.click()
        }
        step("Enter and exit path editing in all native display modes", checkPathEditingPreservesNativeDisplayModes)
        step("Hide and restore both toolbar groups around navigation") { checkToolbarGroups(folder: directory) }
    }

    private func checkToolbarGroups(folder: URL) {
        XCTAssertTrue(fileManagerWindow.waitForExistence(timeout: 10))
        setToolbar("Archive Toolbar", button: "Add", visible: true)
        setToolbar("Standard Toolbar", button: "Copy", visible: true)
        let toolbar = fileManagerWindow
        XCTAssertTrue(toolbar.buttons["Test"].exists)
        XCTAssertTrue(toolbar.buttons["Info"].exists)
        let up = fileManagerWindow.buttons["Up One Level"]
        let add = toolbar.buttons["Add"]
        XCTAssertEqual(up.frame.midY, add.frame.midY, accuracy: 1)
        up.hover()
        openPathEditor()
        XCTAssertTrue(fileManagerWindow.textFields["fileManager.titlePathField"].waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        waitForPathEditorToClose()
        XCTAssertTrue(toolbar.buttons["Add"].waitForExistence(timeout: 5))
        XCTAssertTrue(toolbar.buttons["Copy"].exists)
        let originalContentTop = leftPaneTable.frame.minY
        setToolbar("Archive Toolbar", button: "Add", visible: false)
        setToolbar("Standard Toolbar", button: "Copy", visible: false)
        XCTAssertTrue(up.isHittable)
        XCTAssertEqual(leftPaneTable.frame.minY, originalContentTop, accuracy: 1)

        checkNavigationWithHiddenToolbars(folder: folder)
        setToolbar("Archive Toolbar", button: "Add", visible: true)
        setToolbar("Standard Toolbar", button: "Copy", visible: true)
    }

    private func checkNavigationWithHiddenToolbars(folder: URL) {
        let window = fileManagerWindow
        let up = window.buttons["Up One Level"]
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        XCTAssertTrue(up.isHittable)
        XCTAssertGreaterThanOrEqual(up.frame.width, 28)
        XCTAssertGreaterThanOrEqual(up.frame.height, 30)
        let close = window.buttons["_XCUI:CloseWindow"]
        XCTAssertEqual(up.frame.midY, close.frame.midY, accuracy: 2)
        XCTAssertFalse(leftPanePathField.exists && leftPanePathField.isHittable)
        let contentTop = leftPaneTable.frame.minY

        openPathEditor()
        let path = window.textFields["fileManager.titlePathField"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(path.frame.width, window.frame.width * 0.7)
        XCTAssertEqual(leftPaneTable.frame.minY, contentTop, accuracy: 1)
        app.typeKey(.escape, modifierFlags: [])
        waitForPathEditorToClose()
        XCTAssertTrue(up.waitForExistence(timeout: 5))

        openPathEditor()
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        path.selectAll()
        path.pasteText(folder.path)
        path.typeText("\r")
        let titleMatches = NSPredicate(format: "title == %@", folder.lastPathComponent)
        expectation(for: titleMatches, evaluatedWith: window)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(up.isHittable)
        up.click()
        let parentMatches = NSPredicate(format: "title == %@", folder.deletingLastPathComponent().lastPathComponent)
        expectation(for: parentMatches, evaluatedWith: window)
        waitForExpectations(timeout: 10)
    }

    private func checkClickOutsidePathEditorCancelsWithoutNavigating() {
        let window = fileManagerWindow
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        let originalTitle = window.title
        let up = window.buttons["Up One Level"]
        openPathEditor()
        let path = window.textFields["fileManager.titlePathField"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        path.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(path.exists)
        path.selectAll()
        path.pasteText("/Users")
        // Status text does not take keyboard focus, so ending editing alone is insufficient.
        let status = window.staticTexts.matching(identifier: "fileManager.statusLabel").firstMatch
        XCTAssertTrue(status.isHittable)
        status.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        waitForPathEditorToClose()
        XCTAssertTrue(up.waitForExistence(timeout: 5))
        XCTAssertFalse(path.exists)
        XCTAssertEqual(window.title, originalTitle)
    }

    private func checkArchiveSubfolderUsesOriginalAddressBarPath() throws {
        let directory = try makeTemporaryDirectory(named: "ToolbarArchivePath")
        let nested = directory.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try createTextFile(at: nested.appendingPathComponent("payload.txt"))
        let archive = try createTestArchive(named: "navigation", sourceFileNames: ["nested/payload.txt"], in: directory)
        let window = fileManagerWindow
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        openPathEditor()
        let path = window.textFields["fileManager.titlePathField"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        path.selectAll()
        path.pasteText(archive.path)
        path.typeText("\r")
        let folder = leftPaneTable.cells.staticTexts["nested"]
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        folder.doubleClick()
        XCTAssertTrue(leftPaneTable.cells.staticTexts["payload.txt"].waitForExistence(timeout: 5))
        openPathEditor()
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        XCTAssertEqual(path.value as? String, archive.path + "/nested")
        app.typeKey(.escape, modifierFlags: [])
        waitForPathEditorToClose()
    }

    private func checkPathEditingPreservesNativeDisplayModes() {
        let window = fileManagerWindow
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        setToolbar("Archive Toolbar", button: "Add", visible: true)
        let up = window.buttons["Up One Level"]
        let path = window.textFields["fileManager.titlePathField"]
        var editorHeight: CGFloat?
        for mode in ["Icon and Text", "Text Only", "Icon Only"] {
            let add = window.buttons["Add"]
            XCTAssertTrue(add.isEnabled)
            // With captions visible, the middle of the AX frame can fall between the icon and label.
            add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.33)).rightClick()
            let choice = app.menuItems[mode]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.click()
            let originalWidth = up.frame.width
            let originalActionFrame = add.frame
            let contentTop = leftPaneTable.frame.minY
            openPathEditor()
            XCTAssertTrue(path.waitForExistence(timeout: 5))
            XCTAssertEqual(path.frame.midY, window.buttons["_XCUI:CloseWindow"].frame.midY, accuracy: 2)
            if let editorHeight {
                XCTAssertEqual(path.frame.height, editorHeight, accuracy: 1)
            } else {
                editorHeight = path.frame.height
            }
            XCTAssertGreaterThan(path.frame.width, window.frame.width * 0.7)
            XCTAssertEqual(leftPaneTable.frame.minY, contentTop, accuracy: 1)
            app.typeKey(.escape, modifierFlags: [])
            waitForPathEditorToClose()
            XCTAssertTrue(up.waitForExistence(timeout: 5))
            XCTAssertEqual(up.frame.width, originalWidth, accuracy: 1)
            XCTAssertEqual(window.buttons["Add"].frame, originalActionFrame)
            XCTAssertEqual(leftPaneTable.frame.minY, contentTop, accuracy: 1)
        }
    }

    private func checkRightClickOnTitleOpensPathEditor() throws {
        let window = fileManagerWindow
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        let originalTitle = window.title
        openPathEditor()
        let path = window.textFields["fileManager.titlePathField"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        let displayedPath = try XCTUnwrap(path.value as? String)
        XCTAssertEqual((displayedPath as NSString).lastPathComponent, originalTitle)
        app.typeKey(.escape, modifierFlags: [])
        waitForPathEditorToClose()
    }

    private func checkInvalidPathKeepsEditorOpenForCorrection() throws {
        let window = fileManagerWindow
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        let originalTitle = window.title
        openPathEditor()
        let path = window.textFields["fileManager.titlePathField"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        let folder = try makeTemporaryDirectory(named: "CorrectedPath")
        let missingPath = folder.appendingPathComponent(UUID().uuidString).path
        path.selectAll()
        path.pasteText(missingPath)
        app.typeKey(.return, modifierFlags: [])
        let dismissButtons = app.windows.buttons.matching(identifier: "modal.button.0")
        XCTAssertTrue(dismissButtons.firstMatch.waitForExistence(timeout: 5))
        let dismiss = try XCTUnwrap(dismissButtons.allElementsBoundByIndex.first {
            $0.isHittable && !$0.frame.isEmpty && !$0.frame.isInfinite
        })
        XCTAssertTrue(path.exists)
        dismiss.click()
        expectation(for: NSPredicate(format: "exists == NO"), evaluatedWith: dismiss)
        waitForExpectations(timeout: 5)
        expectation(for: NSPredicate(format: "hittable == YES"), evaluatedWith: path)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(path.value as? String, missingPath)
        XCTAssertEqual(window.title, originalTitle)
        // Do not click or target the field: the sheet must have restored focus.
        app.selectAll()
        app.pasteText(folder.path)
        XCTAssertEqual(path.value as? String, folder.path)
        app.typeKey(.return, modifierFlags: [])
        waitForPathEditorToClose()
        XCTAssertEqual(window.title, folder.lastPathComponent)
    }

    private func openPathEditor() {
        let window = fileManagerWindow
        let title = window.staticTexts["fileManager.locationTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.isHittable)
        let frame = title.frame
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertLessThan(frame.width, window.frame.width)
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
        XCTAssertTrue(window.textFields["fileManager.titlePathField"].waitForExistence(timeout: 5))
        XCTAssertTrue(window.textFields["fileManager.titlePathField"].isHittable)
    }

    private func waitForPathEditorToClose() {
        let path = fileManagerWindow.textFields["fileManager.titlePathField"]
        expectation(for: NSPredicate(format: "exists == NO"), evaluatedWith: path)
        expectation(for: NSPredicate(format: "hittable == YES"), evaluatedWith: fileManagerWindow.buttons["Up One Level"])
        waitForExpectations(timeout: 5)
    }

    private func setToolbar(_ title: String, button: String, visible: Bool) {
        let item = fileManagerWindow.buttons[button]
        guard item.exists != visible else { return }
        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Toolbars"].hover()
        app.menuItems[title].click()
        expectation(for: NSPredicate(format: "exists == %@", NSNumber(value: visible)), evaluatedWith: item)
        waitForExpectations(timeout: 5)
    }
}

/// Use writable, normal defaults. Both style toggles and language writes must take effect.
final class ToolbarStyleMenuUITests: ShichiZipUITestCase {
    override var launchesInSetUp: Bool { false }

    func testToolbarStyleSubtitleAndLiveLanguageChanges() throws {
        let root = try makeTemporaryDirectory(named: "WindowSubtitle")
        let folder = root.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try launch()
        XCTAssertTrue(fileManagerWindow.waitForExistence(timeout: 10))
        let startedExpanded = leftPanePathField.isHittable
        step("Toggle Unified Style both ways; restore the original style") {
            if !startedExpanded { checkSubtitle(in: folder) }
            for expanded in [!startedExpanded, startedExpanded] {
                toggleToolbarMenuItem("Unified Style")
                expectation(for: NSPredicate(format: "hittable == %@", NSNumber(value: expanded)), evaluatedWith: leftPanePathField)
                waitForExpectations(timeout: 5)
                if !expanded, startedExpanded { checkSubtitle(in: folder) }
            }
            XCTAssertEqual(leftPanePathField.isHittable, startedExpanded)
        }
        try step("Switch Options, menus and toolbars to Chinese and back", checkLanguageRoundTrip)
    }

    private func checkSubtitle(in folder: URL) {
        let window = fileManagerWindow
        let title = window.descendants(matching: .any).matching(identifier: "fileManager.locationTitle").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.rightClick()
        let path = window.textFields["fileManager.titlePathField"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        path.selectAll()
        path.pasteText(folder.path)
        path.typeText("\r")
        expectation(for: NSPredicate(format: "exists == NO"), evaluatedWith: path)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(window.title.contains(folder.path))
        toggleToolbarMenuItem("Show Full Path")
        expectation(for: NSPredicate(format: "title CONTAINS %@", folder.path), evaluatedWith: window)
        waitForExpectations(timeout: 10)
        window.buttons["Up One Level"].click()
        let parentPath = folder.deletingLastPathComponent().path
        expectation(for: NSPredicate(format: "title CONTAINS %@", parentPath), evaluatedWith: window)
        expectation(for: NSPredicate(format: "NOT (title CONTAINS %@)", folder.path), evaluatedWith: window)
        waitForExpectations(timeout: 10)
        toggleToolbarMenuItem("Show Full Path")
        XCTAssertFalse(window.title.contains(parentPath))
    }

    private func toggleToolbarMenuItem(_ title: String) {
        app.menuBars.menuBarItems["View"].click()
        app.menuItems["Toolbars"].hover()
        app.menuItems[title].click()
    }
}
