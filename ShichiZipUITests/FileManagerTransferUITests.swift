import XCTest

/// UI coverage for filesystem copy/move destination dialogs.
extension FileManagerTransferUITests {
    func checkFileTransfers(in sourceDir: URL, copyTo copyDestinationDir: URL, moveTo moveDestinationDir: URL) throws {
        let copySourceURL = sourceDir.appendingPathComponent("copy-source.txt")
        let moveSourceURL = sourceDir.appendingPathComponent("move-source.txt")
        let copyCell = leftPaneTable.cells.staticTexts[copySourceURL.lastPathComponent]
        XCTAssertTrue(copyCell.waitForExistence(timeout: 5),
                      "Copy source should be visible before opening Copy To")
        copyCell.click()
        runFileOperationDialog(menuItemTitle: "Copy To…", destinationPath: copyDestinationDir.path)

        let copiedURL = copyDestinationDir.appendingPathComponent(copySourceURL.lastPathComponent)
        XCTAssertTrue(waitForFile(at: copiedURL, containing: Data("copied by paste".utf8)),
                      "Copy To should copy the selected file into the chosen destination")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copySourceURL.path),
                      "Copy To should keep the source file")
        XCTAssertEqual(try String(contentsOf: copiedURL, encoding: .utf8), "copied by paste")

        waitForTransferToFinish()
        let moveCell = leftPaneTable.cells.staticTexts[moveSourceURL.lastPathComponent]
        XCTAssertTrue(moveCell.waitForExistence(timeout: 5),
                      "Move source should be visible before opening Move To")
        moveCell.click()
        runFileOperationDialog(menuItemTitle: "Move To…", destinationPath: moveDestinationDir.path)

        let movedURL = moveDestinationDir.appendingPathComponent(moveSourceURL.lastPathComponent)
        XCTAssertTrue(waitForFile(at: movedURL, containing: Data("moved by dialog".utf8)),
                      "Move To should move the selected file into the chosen destination")
        waitForTransferToFinish()
        XCTAssertFalse(FileManager.default.fileExists(atPath: moveSourceURL.path),
                       "Move To should remove the source file")
        XCTAssertEqual(try String(contentsOf: movedURL, encoding: .utf8), "moved by dialog")
    }

    func checkCancelledSecondMove() throws {
        let source = try makeTemporaryDirectory(named: "partial-move-source")
        let destination = try makeTemporaryDirectory(named: "partial-move-destination")
        let a = source.appending(component: "a.txt")
        let b = source.appending(component: "b.txt")
        for item in [a, b] { try createTextFile(at: item, content: item.lastPathComponent) }
        navigateLeftPane(to: source.path)
        let cellA = leftPaneTable.cells.staticTexts[a.lastPathComponent]
        let cellB = leftPaneTable.cells.staticTexts[b.lastPathComponent]
        XCTAssertTrue(cellA.waitForExistence(timeout: 5))
        XCTAssertTrue(cellB.waitForExistence(timeout: 5))
        // Transfers follow the current sort order, not necessarily ascending names.
        let (first, second) = cellA.frame.minY < cellB.frame.minY ? (a, b) : (b, a)
        let existing = destination.appending(component: second.lastPathComponent)
        try createTextFile(at: existing, content: "existing")
        let firstCell = leftPaneTable.cells.staticTexts[first.lastPathComponent]
        firstCell.click()
        app.typeKey("a", modifierFlags: .command)
        runFileOperationDialog(menuItemTitle: "Move To…", destinationPath: destination.path)

        let cancel = app.buttons["modal.button.4"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        XCTAssertEqual(cancel.title, "Cancel")
        let moved = destination.appending(component: first.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), first.lastPathComponent)
        cancel.click()
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: firstCell)], timeout: 5)
        XCTAssertTrue(leftPaneTable.cells.staticTexts[second.lastPathComponent].exists)
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), second.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        waitForTransferToFinish()
    }

    private func runFileOperationDialog(menuItemTitle: String, destinationPath: String) {
        app.menuBars.menuBarItems["File"].click()
        let menuItem = app.menuBars.menuBarItems["File"].menus.menuItems[menuItemTitle]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5),
                      "\(menuItemTitle) menu item should be available")
        menuItem.click()

        let destinationField = app.comboBoxes.matching(identifier: "fileOperation.destinationPath").firstMatch
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5),
                      "File operation destination field should appear")
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5),
                      "File operation destination dialog should be presented as a sheet")
        XCTAssertFalse(app.checkBoxes["fileOperation.splitDestination"].exists)
        destinationField.click()
        destinationField.selectAll()
        destinationField.pasteText(destinationPath)

        let actionButton = app.buttons.matching(identifier: "modal.button.1").firstMatch
        XCTAssertTrue(actionButton.waitForExistence(timeout: 5),
                      "File operation confirmation button should appear")
        actionButton.click()
        waitForRemoval(destinationField)
    }
}
