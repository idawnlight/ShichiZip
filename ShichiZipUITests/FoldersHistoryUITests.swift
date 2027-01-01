import XCTest

extension FileManagerTransferUITests {
    /// Cancel dismisses navigation but commits edits to the history itself.
    func checkFolderHistory(first: URL, second: URL, current: URL) throws {
        navigate(to: second)
        navigate(to: current)
        openFoldersHistory()
        let initialCount = try folderHistoryCount()
        XCTAssertGreaterThanOrEqual(initialCount, 3)
        func delete(_ directory: URL, remaining: Int) {
            let row = historyCell(endingWith: directory.lastPathComponent)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.click()
            deleteButton.click()
            waitForFolderHistoryCount(remaining, message: "Deleting an entry must update the count immediately")
            XCTAssertFalse(row.exists)
            cancelButton.click()
            waitForRemoval(foldersHistoryTable)
            XCTAssertEqual(leftPanePathField.value as? String, current.path)
        }
        delete(first, remaining: initialCount - 1)
        openFoldersHistory()
        XCTAssertEqual(try folderHistoryCount(), initialCount - 1)
        XCTAssertFalse(historyCell(endingWith: first.lastPathComponent).exists)
        delete(current, remaining: initialCount - 2)

        let marker = leftPaneTable.cells.staticTexts["marker.txt"]
        try createTextFile(at: current.appending(component: "marker.txt"))
        XCTAssertFalse(marker.exists, "Auto Refresh must be disabled")
        refreshActivePane()
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        openFoldersHistory()
        XCTAssertEqual(try folderHistoryCount(), initialCount - 2)
        XCTAssertFalse(historyCell(endingWith: first.lastPathComponent).exists)
        XCTAssertFalse(historyCell(endingWith: current.lastPathComponent).exists)
        XCTAssertTrue(historyCell(endingWith: second.lastPathComponent).exists)
        cancelButton.click()
        waitForRemoval(foldersHistoryTable)
        XCTAssertEqual(leftPanePathField.value as? String, current.path)
    }

    private var foldersHistoryTable: XCUIElement {
        app.tables.matching(identifier: "foldersHistory.tableView").firstMatch
    }

    private var deleteButton: XCUIElement {
        app.buttons.matching(identifier: "foldersHistory.deleteButton").firstMatch
    }

    private var cancelButton: XCUIElement {
        app.buttons.matching(identifier: "modal.button.0").firstMatch
    }

    private var statusLabel: XCUIElement {
        app.staticTexts.matching(identifier: "foldersHistory.statusLabel").firstMatch
    }

    /// Locates a history row by the trailing component of its path.
    ///
    /// Matching the full path is impossible: XCUI rejects element
    /// subscripts longer than 128 characters, and the cell text is
    /// middle-truncated. The unique (UUID-bearing) last component is short
    /// and survives truncation, which preserves the path's tail.
    private func historyCell(endingWith component: String) -> XCUIElement {
        let predicate = NSPredicate(format: "label ENDSWITH %@ OR value ENDSWITH %@", component, component)
        return foldersHistoryTable.staticTexts.matching(predicate).firstMatch
    }

    private func navigate(to directory: URL) {
        navigateLeftPane(to: directory.path)
        let predicate = NSPredicate(format: "value CONTAINS %@", directory.lastPathComponent)
        let arrived = XCTNSPredicateExpectation(predicate: predicate, object: leftPanePathField)
        wait(for: [arrived], timeout: 5)
    }

    private func openFoldersHistory() {
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuBarItems["View"].menus.menuItems["Folders History…"].click()
        XCTAssertTrue(foldersHistoryTable.waitForExistence(timeout: 10),
                      "Folders History dialog should appear")
    }

    private func refreshActivePane() {
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuBarItems["View"].menus.menuItems["Refresh"].click()
    }

    private func folderHistoryCount() throws -> Int {
        XCTAssertTrue(statusLabel.waitForExistence(timeout: 5), "Status label should exist")
        let value = (statusLabel.value as? String) ?? statusLabel.label
        let digits = value.prefix { $0.isNumber }
        return try XCTUnwrap(Int(digits), "Status label should begin with a count, got: \(value)")
    }

    private func waitForFolderHistoryCount(_ count: Int, message: String) {
        let predicate = NSPredicate(format: "value BEGINSWITH %@", "\(count) ")
        let reached = XCTNSPredicateExpectation(predicate: predicate, object: statusLabel)
        let result = XCTWaiter().wait(for: [reached], timeout: 5)
        XCTAssertEqual(result, .completed, message)
    }
}
