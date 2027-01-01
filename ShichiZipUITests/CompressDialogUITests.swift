import XCTest

/// Tests for the compress (Add to Archive) dialog.
final class CompressDialogUITests: ShichiZipUITestCase {
    func testAddOptionsValidationRoundTripsAndWarningAcknowledgement() throws {
        let longPath = try makeTemporaryDirectory(named: String(repeating: "long-compress-path-", count: 7))
        try createTextFile(at: longPath.appending(component: "file1.txt"))
        try launch(preferences: ["FileManager.ExtractSplitDestination": true])
        navigateLeftPane(to: longPath.path)
        let file = leftPaneTable.cells.staticTexts["file1.txt"]
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        file.click()
        step("Add and cancel: long path, slider and password controls") { checkAddAndCancel(checkControls) }
        try step("Reopen Add: accept advanced options, reject later edits with Escape") {
            try checkAddAndCancel(checkAdvancedOptions)
        }
        try step("Reopen Add: reject mismatched passwords without dismissing the form") {
            try checkAddAndCancel(checkValidation)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: longPath.path), ["file1.txt"])
        XCTAssertEqual(app.state, .runningForeground)
        try step("Add two files as 7z, open the archive and extract both through File") {
            try checkRoundTrip(format: "7z", payloads: ["alpha.txt": "alpha content", "beta.txt": "beta content"])
        }
        try step("Add a single file as ZIP, reopen and extract its contents") {
            try checkRoundTrip(format: "zip", payloads: ["data.txt": "zip test data"])
        }
        try step("Acknowledge a real unreadable input and inspect the committed ZIP", checkUnreadableInput)
    }

    private var archivePathField: XCUIElement { app.comboBoxes["compress.archivePath"] }

    private func checkAddAndCancel(_ check: () throws -> Void) rethrows {
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuBarItems["File"].menus.menuItems["Add"].click()
        XCTAssertTrue(archivePathField.waitForExistence(timeout: 5))
        try check()
        let cancel = app.buttons["modal.button.0"]
        XCTAssertTrue(cancel.isHittable)
        cancel.click()
        waitForRemoval(archivePathField)
        XCTAssertTrue(leftPaneTable.isHittable)
    }

    private func checkControls() {
        let formatPopup = app.popUpButtons.matching(identifier: "compress.format").firstMatch
        XCTAssertTrue(formatPopup.exists, "Format popup should exist")

        let levelPopup = app.popUpButtons.matching(identifier: "compress.level").firstMatch
        XCTAssertTrue(levelPopup.exists, "Compression level popup should exist")

        let methodPopup = app.popUpButtons.matching(identifier: "compress.method").firstMatch
        XCTAssertTrue(methodPopup.exists, "Method popup should exist")

        let slider = app.sliders["compress.levelSlider"]
        XCTAssertTrue(slider.exists)
        XCTAssertGreaterThan(slider.frame.width, 0)
        let show = app.checkBoxes["compress.showPassword"]
        let encrypt = app.checkBoxes["compress.encryptNames"]
        XCTAssertTrue(show.exists && encrypt.exists)
        let gap = encrypt.frame.minY - show.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(gap, 12)
        let path = app.staticTexts["compress.sourcePath"]
        XCTAssertTrue(path.exists)
        let browse = app.buttons["compress.browseButton"]
        XCTAssertTrue(browse.isHittable)
        XCTAssertLessThan(path.frame.maxX, browse.frame.maxX)
        XCTAssertTrue(app.buttons["compress.advancedOptions"].isHittable)
    }

    private func checkAdvancedOptions() throws {
        let advanced = app.buttons["compress.advancedOptions"]
        let option = app.checkBoxes["compress.advanced.preserveAccessTime"]
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        XCTAssertEqual(advanced.title, "Advanced Options…")
        advanced.click()
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        let titles = app.sheets.staticTexts.matching(identifier: "modal.title").allElementsBoundByIndex
            .map { $0.value as? String ?? $0.label }
        XCTAssertTrue(titles.contains("Advanced Options"))
        XCTAssertFalse(titles.contains("Advanced Options…"))
        let initial = try XCTUnwrap(option.value as? Int)
        option.click()
        app.buttons["OK"].click()
        waitForRemoval(option)
        for _ in 0 ..< 2 {
            XCTAssertTrue(advanced.isHittable)
            advanced.click()
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            XCTAssertEqual(option.value as? Int, 1 - initial)
            option.click()
            app.typeKey(.escape, modifierFlags: [])
            waitForRemoval(option)
        }
    }

    private func checkValidation() throws {
        let target = try XCTUnwrap(archivePathField.value as? String)
        let securePasswordField = app.secureTextFields.matching(identifier: "compress.password").firstMatch
        let plainPasswordField = app.textFields.matching(identifier: "compress.passwordPlain").firstMatch
        let passwordField = securePasswordField.waitForExistence(timeout: 2) && securePasswordField.isHittable
            ? securePasswordField
            : plainPasswordField
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.click()
        passwordField.pasteText("one")

        let secureConfirmationField = app.secureTextFields.matching(identifier: "compress.confirmPassword").firstMatch
        let plainConfirmationField = app.textFields.matching(identifier: "compress.confirmPasswordPlain").firstMatch
        let confirmationField = secureConfirmationField.waitForExistence(timeout: 2) && secureConfirmationField.isHittable
            ? secureConfirmationField
            : plainConfirmationField
        XCTAssertTrue(confirmationField.waitForExistence(timeout: 5))
        confirmationField.click()
        confirmationField.pasteText("two")

        let okButton = app.buttons.matching(identifier: "modal.button.1").firstMatch
        XCTAssertTrue(okButton.exists)
        okButton.click()

        let errorTitle = app.staticTexts["Passwords do not match"].firstMatch
        XCTAssertTrue(errorTitle.waitForExistence(timeout: 5),
                      "Validation errors should be presented without dismissing the Compress dialog")
        XCTAssertTrue(archivePathField.exists,
                      "Compress dialog should remain open after failed validation")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target))
        let form = app.sheets.containing(.comboBox, identifier: "compress.archivePath").firstMatch
        let error = form.sheets.containing(.staticText, identifier: "Passwords do not match").firstMatch
        XCTAssertTrue(error.exists)
        let acknowledge = error.buttons["modal.button.0"]
        XCTAssertEqual(acknowledge.title, "OK")
        acknowledge.click()
        waitForRemoval(errorTitle)
        XCTAssertEqual(archivePathField.value as? String, target)
        XCTAssertTrue(passwordField.isHittable)
    }

    private func checkRoundTrip(format: String, payloads: [String: String]) throws {
        let directory = try makeTemporaryDirectory(named: "RoundTrip-\(format)")
        for (name, text) in payloads { try createTextFile(at: directory.appending(component: name), content: text) }
        let names = payloads.keys.sorted()
        let archive = try compressFiles(names, in: directory, format: format)
        XCTAssertTrue(archive.hasSuffix(".\(format)"))
        verifyArchiveContents(archivePath: archive, expectedFiles: names)
        let output = try extractViaApp(archivePath: archive)
        try checkFiles(payloads, in: output)
    }

    /// Selects files in the left pane, opens the Add dialog, optionally
    /// changes format, clicks OK, and waits for the archive to appear.
    /// Returns the archive path on disk.
    private func compressFiles(_ fileNames: [String],
                               in directory: URL,
                               format: String) throws -> String
    {
        navigateLeftPane(to: directory.path)
        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        // Select file(s)
        let firstCell = table.cells.staticTexts[fileNames[0]]
        XCTAssertTrue(firstCell.waitForExistence(timeout: 5))
        firstCell.click()

        for name in fileNames.dropFirst() {
            let cell = table.cells.staticTexts[name]
            XCTAssertTrue(cell.waitForExistence(timeout: 5))
            XCUIElement.perform(withKeyModifiers: .command) {
                cell.click()
            }
        }

        // Open Add to Archive
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuBarItems["File"].menus.menuItems["Add"].click()

        let archivePathField = app.comboBoxes.matching(identifier: "compress.archivePath").firstMatch
        XCTAssertTrue(archivePathField.waitForExistence(timeout: 5))

        // Change format if not the default
        let formatPopup = app.popUpButtons.matching(identifier: "compress.format").firstMatch
        XCTAssertTrue(formatPopup.exists)
        formatPopup.click()
        formatPopup.menuItems[format].click()

        let changed = NSPredicate(format: "value ENDSWITH %@", ".\(format)")
        wait(for: [XCTNSPredicateExpectation(predicate: changed, object: archivePathField)], timeout: 5)
        let archivePath = try XCTUnwrap(archivePathField.value as? String)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archivePath))

        // Click OK
        let okButton = app.buttons.matching(identifier: "modal.button.1").firstMatch
        XCTAssertTrue(okButton.exists)
        okButton.click()

        // Wait for the archive to appear on disk
        XCTAssertTrue(waitForFile(at: URL(fileURLWithPath: archivePath)),
                      "Archive should be created at \(archivePath)")
        waitForTransferToFinish()
        return archivePath
    }

    /// Opens the archive in the app's file manager (assumes the pane
    /// is already showing the directory that contains it) and asserts
    /// the expected file names appear in the table.
    private func verifyArchiveContents(archivePath: String,
                                       expectedFiles: [String])
    {
        let archiveURL = URL(fileURLWithPath: archivePath)

        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        let archiveCell = table.cells.staticTexts[archiveURL.lastPathComponent]
        XCTAssertTrue(archiveCell.waitForExistence(timeout: 5),
                      "Archive should appear in file list")
        archiveCell.doubleClick()

        // Wait for the archive to open
        let pathField = leftPanePathField
        let openPredicate = NSPredicate(format: "value CONTAINS %@",
                                        archiveURL.lastPathComponent)
        let openExpectation = XCTNSPredicateExpectation(predicate: openPredicate,
                                                        object: pathField)
        wait(for: [openExpectation], timeout: 10)

        // Every expected file should be visible inside the archive
        for fileName in expectedFiles {
            let cell = table.cells.staticTexts[fileName]
            XCTAssertTrue(cell.waitForExistence(timeout: 5),
                          "\(fileName) should be visible inside the archive")
        }
    }

    /// Extracts the currently open archive into its suggested separate folder.
    /// Returns the extraction directory URL.
    private func extractViaApp(archivePath: String) throws -> URL {
        let archiveURL = URL(fileURLWithPath: archivePath)

        // Open the Copy dialog used for archive contents.
        app.menuBars.menuBarItems["File"].click()
        app.menuBars.menuBarItems["File"].menus.menuItems["Extract…"].click()

        let destinationField = app.comboBoxes.matching(identifier: "fileOperation.destinationPath").firstMatch
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5))

        let archiveStem = archiveURL.deletingPathExtension().lastPathComponent
        XCTAssertEqual(app.checkBoxes.matching(identifier: "fileOperation.splitDestination").firstMatch.value as? Int, 1)
        XCTAssertEqual(app.textFields.matching(identifier: "fileOperation.splitName").firstMatch.value as? String, archiveStem)
        let extractDir = archiveURL.deletingLastPathComponent()
            .appendingPathComponent("\(archiveStem)-extracted", isDirectory: true)
        let outputDir = extractDir.appendingPathComponent(archiveStem, isDirectory: true)
        destinationField.click()
        destinationField.selectAll()
        destinationField.pasteText(extractDir.path)

        let extractButton = app.buttons.matching(identifier: "modal.button.1").firstMatch
        XCTAssertTrue(extractButton.exists)
        extractButton.click()

        waitForRemoval(destinationField)
        return outputDir
    }
}
