import XCTest

final class DragFromArchiveUITests: ShichiZipUITestCase {
    func testExtractHereDragPasteAndNestedWriteBack() throws {
        let outer = try makeNestedArchive(named: "drag-out", includeLooseFiles: true)
        let destination = try makeTemporaryDirectory(named: "drag-out-destination")
        try launch(preferences: ["FileManager.IsDualPane": true, "FileManager.ToolbarStyle": "expanded",
                                 "FileManager.AutoRefresh": false])
        step("Require two active tables and two path fields", checkDualPaneLayout)
        try step("Extract Here: second-item cancellation and success from an open archive", checkExtractHereInBothPanes)
        step("Open an outer ZIP and drag one file, then two selected files") {
            openArchive(outer, in: leftPaneTable, field: leftPanePathField)
            navigatePane(rightPanePathField, to: destination.path)
            XCTAssertTrue(rightPaneTable.waitForExistence(timeout: 10))
            checkDragOut(to: destination)
        }
        step("Open the inner ZIP and drag its member onto the same filesystem pane") {
            openInnerArchive(in: outer, table: leftPaneTable, field: leftPanePathField)
            let nested = leftPaneTable.cells.staticTexts["inner_payload.txt"]
            nested.click(forDuration: 1.0, thenDragTo: rightPaneTable)
            XCTAssertTrue(waitForFile(at: destination.appending(component: "inner_payload.txt"),
                                      containing: Data("from nested archive".utf8)))
            waitForTransferToFinish()
        }
        try step("Drag in and paste into a separate ZIP; confirm both updates", checkDragAndPasteIntoArchive)
        try step("Close the right pane and approve write-back of its dirty nested archive", checkNestedWriteBack)
    }

    private func checkDualPaneLayout() {
        let splitView = fileManagerWindow.splitGroups.matching(identifier: "fileManager.splitView").firstMatch
        waitForPaneCount(2)
        XCTAssertTrue(splitView.waitForExistence(timeout: 10),
                      "Split view should exist")
        XCTAssertTrue(leftPaneTable.waitForExistence(timeout: 5),
                      "Left table should exist")
        XCTAssertTrue(rightPaneTable.waitForExistence(timeout: 5),
                      "Right table should exist")
        XCTAssertTrue(leftPanePathField.waitForExistence(timeout: 5),
                      "Left path field should exist")
        XCTAssertTrue(rightPanePathField.waitForExistence(timeout: 5),
                      "Right path field should exist")
    }

    private func openArchive(_ archive: URL, in table: XCUIElement, field: XCUIElement) {
        navigatePane(field, to: archive.deletingLastPathComponent().path)
        let cell = table.cells.staticTexts[archive.lastPathComponent]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.doubleClick()
        let opened = NSPredicate(format: "value == %@", archive.path)
        wait(for: [XCTNSPredicateExpectation(predicate: opened, object: field)], timeout: 10)
    }

    private func openInnerArchive(in outer: URL, table: XCUIElement, field: XCUIElement) {
        let inner = table.cells.staticTexts["inner.zip"]
        XCTAssertTrue(inner.waitForExistence(timeout: 5))
        inner.doubleClick()
        let opened = NSPredicate(format: "value == %@", outer.path + "/inner.zip")
        wait(for: [XCTNSPredicateExpectation(predicate: opened, object: field)], timeout: 10)
        XCTAssertTrue(table.cells.staticTexts["inner_payload.txt"].waitForExistence(timeout: 5))
    }

    private func makeNestedArchive(named name: String, includeLooseFiles: Bool = false) throws -> URL {
        let directory = try makeTemporaryDirectory(named: name)
        try createTextFile(at: directory.appending(component: "inner_payload.txt"), content: "from nested archive")
        let inner = try createTestArchive(named: "inner", sourceFileNames: ["inner_payload.txt"], in: directory)
        var names = [inner.lastPathComponent]
        if includeLooseFiles {
            let payloads = ["payload.txt": "Drag-out test content.", "alpha.txt": "alpha", "beta.txt": "beta"]
            for (name, contents) in payloads { try createTextFile(at: directory.appending(component: name), content: contents) }
            names += payloads.keys.sorted()
        }
        return try createTestArchive(named: name, sourceFileNames: names, in: directory)
    }

    private func confirmArchiveTransfer() {
        let confirmButton = app.buttons.matching(identifier: "modal.button.1").firstMatch
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 10),
                      "Archive transfer confirmation dialog should appear")
        confirmButton.click()
        confirmUnencryptedZipUpdate()
    }

    private func confirmUnencryptedZipUpdate() {
        let encryptionPopup = app.popUpButtons.matching(identifier: "archiveUpdateEncryption.encryption").firstMatch
        XCTAssertTrue(encryptionPopup.waitForExistence(timeout: 10),
                      "Updating a ZIP should request this operation's encryption")
        XCTAssertEqual(encryptionPopup.value as? String, "None")
        let dialog = app.dialogs.containing(.popUpButton, identifier: "archiveUpdateEncryption.encryption").firstMatch
        dialog.buttons.matching(identifier: "modal.button.1").firstMatch.click()
        waitForRemoval(encryptionPopup)
    }

    private func checkDragOut(to destinationDir: URL) {
        // Locate the entry inside the archive.
        let payloadCell = leftPaneTable.cells.staticTexts["payload.txt"]
        XCTAssertTrue(payloadCell.waitForExistence(timeout: 5),
                      "payload.txt should be visible inside the opened archive")

        // Drag from archive (left) to filesystem (right).
        payloadCell.click(forDuration: 1.0, thenDragTo: rightPaneTable)

        // Verify extraction on disk.
        let extractedFile = destinationDir.appendingPathComponent("payload.txt")
        XCTAssertTrue(waitForFile(at: extractedFile, containing: Data("Drag-out test content.".utf8)))
        waitForTransferToFinish()
        // The app should remain responsive after drag-out (no deadlock).
        XCTAssertEqual(app.state, .runningForeground,
                       "App should still be in the foreground after drag-out")
        XCTAssertTrue(leftPaneTable.isHittable,
                      "Left table should remain hittable after drag-out")

        // Locate both entries inside the archive.
        let alphaCell = leftPaneTable.cells.staticTexts["alpha.txt"]
        let betaCell = leftPaneTable.cells.staticTexts["beta.txt"]
        XCTAssertTrue(alphaCell.waitForExistence(timeout: 5))
        XCTAssertTrue(betaCell.waitForExistence(timeout: 5))

        // Build a multi-selection: click the first, Cmd-click the second.
        alphaCell.click()
        XCUIElement.perform(withKeyModifiers: .command) {
            betaCell.click()
        }

        // Drag the multi-selection to the right pane.
        // click(forDuration:thenDragTo:) initiates a drag of the
        // *current selection* starting from the clicked row.
        alphaCell.click(forDuration: 1.0, thenDragTo: rightPaneTable)

        // Verify both files extracted.
        let alphaExtracted = destinationDir.appendingPathComponent("alpha.txt")
        let betaExtracted = destinationDir.appendingPathComponent("beta.txt")

        XCTAssertTrue(waitForFile(at: alphaExtracted, containing: Data("alpha".utf8)))
        XCTAssertTrue(waitForFile(at: betaExtracted, containing: Data("beta".utf8)))
        waitForTransferToFinish()
    }

    private func checkDragAndPasteIntoArchive() throws {
        // Create the archive (right pane) with one existing file.
        let (archiveURL, tempDir) = try makeTestArchive(named: "dragintoarchive",
                                                        payloads: ["existing.txt": "already here"])

        // Create a loose file in the same temp dir (left pane source).
        let newFile = tempDir.appendingPathComponent("added.txt")
        try createTextFile(at: newFile, content: "newly added")

        let pastedFile = tempDir.appending(component: "pasted.txt")
        try createTextFile(at: pastedFile, content: "clipboard payload")
        openArchive(archiveURL, in: rightPaneTable, field: rightPanePathField)

        // Left pane: navigate to the temp dir (shows added.txt).
        navigatePane(leftPanePathField, to: tempDir.path)
        XCTAssertTrue(leftPaneTable.waitForExistence(timeout: 10))

        let addedCell = leftPaneTable.cells.staticTexts["added.txt"]
        XCTAssertTrue(addedCell.waitForExistence(timeout: 5),
                      "added.txt should appear in the left pane")

        // Drag the file from filesystem (left) into the archive (right).
        addedCell.click(forDuration: 1.0, thenDragTo: rightPaneTable)

        confirmArchiveTransfer()

        // Wait for the archive to be updated — the new file should
        // appear in the right pane's listing.
        let addedInArchive = rightPaneTable.cells.staticTexts["added.txt"]
        XCTAssertTrue(addedInArchive.waitForExistence(timeout: 15),
                      "added.txt should appear inside the archive after drag-in")

        waitForTransferToFinish()
        try checkArchive(archiveURL, contents: ["added.txt": "newly added", "existing.txt": "already here"])
        let pastedCell = leftPaneTable.cells.staticTexts[pastedFile.lastPathComponent]
        XCTAssertTrue(pastedCell.waitForExistence(timeout: 5),
                      "pasted.txt should appear in the left pane")
        pastedCell.click()
        let existingCell = rightPaneTable.cells.staticTexts["existing.txt"]
        XCTAssertTrue(existingCell.waitForExistence(timeout: 5),
                      "Existing archive item should be visible before paste")
        app.typeKey("c", modifierFlags: .command)
        existingCell.click()
        app.typeKey("v", modifierFlags: .command)

        confirmArchiveTransfer()

        let pastedInArchive = rightPaneTable.cells.staticTexts[pastedFile.lastPathComponent]
        XCTAssertTrue(pastedInArchive.waitForExistence(timeout: 15),
                      "pasted.txt should appear inside the archive after paste")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pastedFile.path),
                      "Clipboard paste into an archive should copy, not move, the source file")

        waitForTransferToFinish()
        XCTAssertEqual(try Data(contentsOf: pastedFile), Data("clipboard payload".utf8))
        try checkArchive(archiveURL, contents: ["added.txt": "newly added", "existing.txt": "already here", "pasted.txt": "clipboard payload"])
    }

    private func checkArchive(_ archive: URL, contents: [String: String]) throws {
        let listing = try listArchiveContents(archive).split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(listing.sorted(), contents.keys.sorted())
        for (name, text) in contents {
            XCTAssertEqual(try unzipFixtureEntry(name, from: archive), Data(text.utf8))
        }
    }

    private func checkNestedWriteBack() throws {
        let outer = try makeNestedArchive(named: "write-back")
        let tempDir = outer.deletingLastPathComponent()
        let addedFileURL = tempDir.appendingPathComponent("added_to_nested.txt")
        try createTextFile(at: addedFileURL, content: "nested writeback payload")
        openArchive(outer, in: rightPaneTable, field: rightPanePathField)
        openInnerArchive(in: outer, table: rightPaneTable, field: rightPanePathField)
        navigatePane(leftPanePathField, to: tempDir.path)
        XCTAssertTrue(leftPaneTable.waitForExistence(timeout: 10))

        let addedCell = leftPaneTable.cells.staticTexts[addedFileURL.lastPathComponent]
        XCTAssertTrue(addedCell.waitForExistence(timeout: 5),
                      "Loose file should be visible in the left pane")
        addedCell.click(forDuration: 1.0, thenDragTo: rightPaneTable)

        confirmArchiveTransfer()

        let addedInNestedArchive = rightPaneTable.cells.staticTexts[addedFileURL.lastPathComponent]
        XCTAssertTrue(addedInNestedArchive.waitForExistence(timeout: 15),
                      "Dragged file should appear in the nested archive before pane deactivation")

        waitForTransferToFinish()
        // Unlike a clean toggle this one cannot finish until the outer ZIP update is confirmed.
        let view = app.menuBars.menuBarItems["View"]
        view.click()
        view.menus.menuItems["2 Panels"].click()
        confirmUnencryptedZipUpdate()
        waitForPaneCount(1)
        waitForTransferToFinish()
        let verificationDirectory = tempDir.appendingPathComponent("verify", isDirectory: true)
        try FileManager.default.createDirectory(at: verificationDirectory,
                                                withIntermediateDirectories: true)
        let inner = try extractArchiveEntry("inner.zip", from: outer, to: verificationDirectory)
        try checkArchive(inner, contents: ["inner_payload.txt": "from nested archive", "added_to_nested.txt": "nested writeback payload"])
    }
}
