import XCTest

/// Tests for the extract dialog workflow — the flow that previously caused a crash.
final class ExtractDialogUITests: ShichiZipUITestCase {
    private var copyDialog: XCUIElement {
        fileManagerWindow.sheets.containing(.comboBox, identifier: "fileOperation.destinationPath").firstMatch
    }

    func testExtractCopySelectionSubdirectoryAndPassword() throws {
        let archive = try makeSelectionFixture()
        try launchForExtraction(separateFolder: true)
        step("Toolbar Extract and ordinary Copy use different sheets for a ZIP on disk") {
            checkDiskDialogs(for: archive)
        }
        step("Open the ZIP, edit and cancel the separate-folder Copy sheet three times") {
            openArchive(archive)
            checkRepeatedCancellation(for: archive)
        }
        try step("Extract only the selected root entry under the suggested archive name") {
            try checkSelectedFileExtraction(from: archive, separateFolder: true)
        }
        try step("Descend to parent/docs and keep only current paths under docs") {
            try checkSelectedFileExtraction(from: archive, separateFolder: true, subdirectory: "parent/docs")
        }
        try step("Replace wrong password text via Command-A and paste, then extract", checkPasswordPrompt)
    }

    func testExtractWithoutSeparateFolderAtLaunch() throws {
        let archive = try makeSelectionFixture()
        try launchForExtraction(separateFolder: false)
        navigateLeftPane(to: archive.deletingLastPathComponent().path)
        openArchive(archive)
        try checkSelectedFileExtraction(from: archive, separateFolder: false)
    }

    private func launchForExtraction(separateFolder: Bool) throws {
        try launch(preferences: ["FileManager.ToolbarStyle": "expanded", "FileManager.ShowArchiveToolbar": true,
                                 "FileManager.ExtractSplitDestination": separateFolder, "FileManager.ExtractPathMode": 0])
    }

    private func makeSelectionFixture() throws -> URL {
        let directory = try makeTemporaryDirectory(named: "extract")
        try FileManager.default.createDirectory(at: directory.appending(path: "parent/docs"), withIntermediateDirectories: true)
        let paths = ["payload.txt", "unselected.txt", "parent/docs/payload.txt", "parent/docs/unselected.txt"]
        for path in paths { try createTextFile(at: directory.appending(path: path), content: "contents of \(path)") }
        return try createTestArchive(named: "extract", sourceFileNames: paths, in: directory)
    }

    private func openArchive(_ archiveURL: URL) {
        let cell = leftPaneTable.cells.staticTexts[archiveURL.lastPathComponent]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.doubleClick()
        let opened = NSPredicate(format: "value == %@", archiveURL.path)
        wait(for: [XCTNSPredicateExpectation(predicate: opened, object: leftPanePathField)], timeout: 10)
        XCTAssertTrue(leftPaneTable.cells.staticTexts["payload.txt"].waitForExistence(timeout: 5))
    }

    private func checkDiskDialogs(for archiveURL: URL) {
        // Navigate to the directory containing the archive and select it.
        navigateLeftPane(to: archiveURL.deletingLastPathComponent().path)
        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        let archiveCell = table.cells.staticTexts[archiveURL.lastPathComponent]
        XCTAssertTrue(archiveCell.waitForExistence(timeout: 5))
        archiveCell.click()

        // Trigger Extract via the toolbar
        fileManagerWindow.buttons["Extract"].click()

        // The extract dialog should appear with our accessibility-tagged controls
        let extractDialog = fileManagerWindow.sheets.containing(.comboBox, identifier: "extract.destinationPath").firstMatch
        let destinationField = extractDialog.comboBoxes["extract.destinationPath"]
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5),
                      "Extract dialog destination field should appear")

        let pathModePopup = extractDialog.popUpButtons["extract.pathMode"]
        XCTAssertTrue(pathModePopup.exists, "Path mode popup should exist in extract dialog")

        let overwritePopup = extractDialog.popUpButtons["extract.overwriteMode"]
        XCTAssertTrue(overwritePopup.exists, "Overwrite mode popup should exist in extract dialog")

        // Cancel the dialog
        let cancelButton = extractDialog.buttons["modal.button.0"]
        XCTAssertTrue(cancelButton.exists, "Cancel button should exist")
        cancelButton.click()
        waitForRemoval(destinationField)

        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuBarItems["File"].menus.menuItems["Copy To…"].click()
        let dialog = copyDialog
        let copyDestination = dialog.comboBoxes["fileOperation.destinationPath"]
        XCTAssertTrue(copyDestination.waitForExistence(timeout: 5))
        XCTAssertFalse(dialog.checkBoxes["fileOperation.splitDestination"].exists,
                       "Ordinary Copy should not offer extraction-specific folder options")
        dialog.buttons["modal.button.0"].click()
        waitForRemoval(copyDestination)
    }

    private func checkRepeatedCancellation(for archiveURL: URL) {
        let output = archiveURL.deletingLastPathComponent().appending(component: "cancel-output")
        for _ in 0 ..< 3 {
            fileManagerWindow.buttons["Extract"].click()

            let dialog = copyDialog
            let destinationField = dialog.comboBoxes["fileOperation.destinationPath"]
            XCTAssertTrue(destinationField.waitForExistence(timeout: 5),
                          "Extract from an open archive should keep the Copy destination dialog")
            let separateFolder = dialog.checkBoxes["fileOperation.splitDestination"]
            XCTAssertEqual(separateFolder.value as? Int, 1)
            XCTAssertEqual(dialog.textFields["fileOperation.splitName"].value as? String,
                           archiveURL.deletingPathExtension().lastPathComponent)
            XCTAssertFalse(dialog.popUpButtons["extract.pathMode"].exists)
            XCTAssertFalse(dialog.checkBoxes["extract.moveToTrash"].exists)
            destinationField.click()
            destinationField.selectAll()
            destinationField.pasteText(output.path)
            XCTAssertEqual(destinationField.value as? String, output.path)
            dialog.buttons["modal.button.0"].click()
            waitForRemoval(dialog)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func checkSelectedFileExtraction(from archiveURL: URL, separateFolder: Bool, subdirectory: String? = nil) throws {
        let table = leftPaneTable
        for component in subdirectory?.split(separator: "/") ?? [] {
            let folderCell = table.cells.staticTexts[String(component)]
            XCTAssertTrue(folderCell.waitForExistence(timeout: 5))
            folderCell.doubleClick()
        }

        let prefix = subdirectory.map { $0 + "/" } ?? ""
        if let subdirectory {
            let path = NSPredicate(format: "value == %@", archiveURL.path + "/" + subdirectory)
            wait(for: [XCTNSPredicateExpectation(predicate: path, object: leftPanePathField)], timeout: 5)
        }
        XCTAssertTrue(table.cells.staticTexts["unselected.txt"].waitForExistence(timeout: 5))
        let payloadCell = table.cells.staticTexts["payload.txt"]
        XCTAssertTrue(payloadCell.waitForExistence(timeout: 5))
        payloadCell.click()

        // Extract only the selected file, honoring the existing separate-folder preference.
        fileManagerWindow.buttons["Extract"].click()

        let dialog = copyDialog
        let destinationField = dialog.comboBoxes["fileOperation.destinationPath"]
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5))
        XCTAssertEqual(dialog.checkBoxes["fileOperation.splitDestination"].value as? Int,
                       separateFolder ? 1 : 0)
        let suggestedName = subdirectory.map { URL(filePath: $0, directoryHint: .isDirectory).lastPathComponent } ?? "extract"
        XCTAssertEqual(dialog.textFields["fileOperation.splitName"].value as? String,
                       suggestedName)

        let extractDir = archiveURL.deletingLastPathComponent().appending(component: "output-" + suggestedName, directoryHint: .isDirectory)
        destinationField.click()
        destinationField.selectAll()
        destinationField.pasteText(extractDir.path)

        dialog.buttons["modal.button.1"].click()
        waitForRemoval(dialog)
        let outputFolder = separateFolder ? extractDir.appending(component: suggestedName, directoryHint: .isDirectory) : extractDir
        try checkFiles(["payload.txt": "contents of " + prefix + "payload.txt"], in: outputFolder)
        if separateFolder {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: extractDir.path), [suggestedName])
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: archiveURL.path))
    }

    private func checkPasswordPrompt() throws {
        let password = "shichizip-password"
        let payloadName = "secret.txt"
        let payloadContent = "encrypted payload"
        let (archiveURL, directoryURL) = try makeTestArchive(named: "password-shortcuts",
                                                             payloads: [payloadName: payloadContent],
                                                             password: password)

        navigateLeftPane(to: directoryURL.path)
        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        let archiveCell = table.cells.staticTexts[archiveURL.lastPathComponent]
        XCTAssertTrue(archiveCell.waitForExistence(timeout: 5))
        archiveCell.doubleClick()

        let pathField = leftPanePathField
        let openPredicate = NSPredicate(format: "value CONTAINS %@", archiveURL.lastPathComponent)
        let openExpectation = XCTNSPredicateExpectation(predicate: openPredicate, object: pathField)
        wait(for: [openExpectation], timeout: 10)

        fileManagerWindow.buttons["Extract"].click()

        let dialog = copyDialog
        let destinationField = dialog.comboBoxes["fileOperation.destinationPath"]
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5))
        let destinationURL = directoryURL.appendingPathComponent("password-extract", isDirectory: true)
        destinationField.click()
        destinationField.selectAll()
        destinationField.pasteText(destinationURL.path)

        let extractButton = dialog.buttons["modal.button.1"]
        XCTAssertTrue(extractButton.exists)
        extractButton.click()

        let prompt = app.dialogs.containing(.checkBox, identifier: "passwordPrompt.showPassword").firstMatch
        let fieldIDs = ["passwordPrompt.password", "passwordPrompt.passwordPlain"]
        let passwordField = prompt.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier IN %@", fieldIDs)).firstMatch
        XCTAssertTrue(passwordField.waitForExistence(timeout: 10),
                      "Password prompt should appear for encrypted archive extraction")
        let archiveValue = prompt.staticTexts["detailsWell.value.0"]
        XCTAssertTrue(archiveValue.waitForExistence(timeout: 2),
                      "Password prompt should identify the archive that needs a password")
        let promptArchiveText = [archiveValue.label, archiveValue.value as? String]
            .compactMap(\.self)
            .joined(separator: "\n")
        XCTAssertTrue(promptArchiveText.contains(archiveURL.lastPathComponent),
                      "Password prompt should include the archive name")
        passwordField.click()
        passwordField.typeText("wrong-password")
        passwordField.selectAll()
        passwordField.pasteText(password)

        prompt.buttons["modal.button.1"].click()
        waitForRemoval(prompt)
        try checkFiles([payloadName: payloadContent], in: destinationURL.appending(component: "password-shortcuts"))
    }
}

extension DragFromArchiveUITests {
    private func extractHere(_ item: XCUIElement) {
        item.click()
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        file.menus.menuItems["Extract Here"].click()
    }

    func checkExtractHereInBothPanes() throws {
        let source = try makeTemporaryDirectory(named: "extract-here-source")
        let destination = try makeTemporaryDirectory(named: "extract-here-destination")
        // Explicit ZIP entry order makes the second file prompt after the first was written.
        let names = ["a.txt", "b.txt"]
        for name in names { try createTextFile(at: source.appending(component: name), content: name) }
        let fixture = try createTestArchive(named: "partial", sourceFileNames: names, in: source)
        let archive = destination.appending(component: fixture.lastPathComponent)
        try FileManager.default.copyItem(at: fixture, to: archive)
        let first = destination.appending(component: "a.txt")
        let existing = destination.appending(component: "b.txt")
        try createTextFile(at: existing, content: "existing")

        // Keep both panes on the same directory for both the partial and the successful operation.
        let (original, _) = try makeTestArchive(named: "extract-here-open")
        let complete = destination.appending(component: original.lastPathComponent)
        try FileManager.default.copyItem(at: original, to: complete)
        navigateLeftPane(to: destination.path)
        navigatePane(rightPanePathField, to: destination.path)
        let cell = leftPaneTable.cells.staticTexts[archive.lastPathComponent]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        XCTAssertTrue(rightPaneTable.cells.staticTexts[archive.lastPathComponent].waitForExistence(timeout: 5))
        let outputs = [leftPaneTable, rightPaneTable].map { $0.cells.staticTexts[first.lastPathComponent] }
        for item in outputs { XCTAssertFalse(item.exists) }
        extractHere(cell)
        let cancel = app.buttons["modal.button.5"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        XCTAssertEqual(cancel.title, "Cancel")
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "a.txt")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        cancel.click()

        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "a.txt")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        wait(for: outputs.map { XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: $0) }, timeout: 5)
        XCTAssertFalse(app.dialogs.firstMatch.exists)
        waitForTransferToFinish()
        let completeCell = leftPaneTable.cells.staticTexts[complete.lastPathComponent]
        XCTAssertTrue(completeCell.exists)
        XCTAssertTrue(rightPaneTable.cells.staticTexts[complete.lastPathComponent].exists)
        let output = rightPaneTable.cells.staticTexts["payload.txt"]
        XCTAssertFalse(output.exists)
        completeCell.doubleClick()
        let payload = leftPaneTable.cells.staticTexts["payload.txt"]
        XCTAssertTrue(payload.waitForExistence(timeout: 5))
        extractHere(payload)

        XCTAssertTrue(output.waitForExistence(timeout: 8))
        XCTAssertEqual(try String(contentsOf: destination.appending(component: "payload.txt"), encoding: .utf8), "test content")
        XCTAssertTrue((leftPanePathField.value as? String)?.contains(complete.lastPathComponent) == true)
        XCTAssertTrue(payload.exists)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        waitForTransferToFinish()
    }
}
