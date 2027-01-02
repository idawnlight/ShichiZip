import XCTest

/// Updates existing ZIPs through the real Copy To / Move To workflow.
final class ZipUpdateEncryptionUITests: ShichiZipUITestCase {
    func testMoveCancellationAndZipUpdateChoices() throws {
        let source = try makeTemporaryDirectory(named: "zip-sources")
        let updated = ["added.txt": "Added through the encryption dialog.", "replace.txt": "Replaced through the same encryption choice."]
        for (name, text) in updated { try createTextFile(at: source.appending(component: name), content: text) }
        func makeFixture(_ name: String, encrypted: Bool = true) throws -> Fixture {
            let password = encrypted ? "original-" + name : nil
            let kept = "This entry must remain unchanged."
            let (archive, directory) = try makeTestArchive(named: name,
                                                           payloads: ["keep.txt": kept, "replace.txt": "Original contents."],
                                                           password: password)
            return Fixture(root: directory, archive: archive, source: source, oldPassword: password,
                           keptPayload: kept, updatedPayloads: updated)
        }
        let cancel = try makeFixture("cancel-move")
        let legacy = try makeFixture("legacy")
        let plain = try makeFixture("choose-none")
        let encrypted = try makeFixture("choose-aes")
        let unencrypted = try makeFixture("plain-to-aes", encrypted: false)
        try launch(preferences: ["FileManager.IsDualPane": false, "SZShowPasswordInPrompts": false])
        navigateLeftPane(to: source.path)
        try step("Move: cancel after entering a password, keeping the entire ZIP and both sources") {
            try checkCancelledMove(cancel)
        }
        try step("Copy: use ZipCrypto and read the two updates with the new password") {
            try checkZipCrypto(legacy)
        }
        try step("Copy: switch from visible password to None, commit and verify plain updates") {
            try checkNone(plain)
        }
        try step("Copy: validate an empty password, choose AES-256 and read back through the app") {
            try checkAES(encrypted)
        }
        try step("Copy: start with a plain ZIP, enable AES-256 and read back through a fresh prompt") {
            navigateLeftPane(to: source.path)
            try checkPlainToAES(unencrypted)
        }
    }

    private func checkCancelledMove(_ fixture: Fixture) throws {
        let originalData = try Data(contentsOf: fixture.archive)
        beginUpdate(fixture, move: true)

        selectEncryption("AES-256")
        enterUpdatePassword("cancelled-password")
        app.buttons.matching(identifier: "modal.button.0").firstMatch.click()
        waitForOperationToFinish()

        XCTAssertEqual(try Data(contentsOf: fixture.archive), originalData,
                       "Cancelling the encryption choice must not change the archive")
        for (name, contents) in fixture.updatedPayloads {
            let sourceURL = fixture.source.appendingPathComponent(name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path),
                          "Cancelling Move To must preserve \(name)")
            XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), contents)
        }
        XCTAssertFalse(app.buttons.matching(identifier: "modal.button.0").firstMatch.exists,
                       "Cancelling must return to the file manager without an error dialog")
    }

    private func checkZipCrypto(_ fixture: Fixture) throws {
        let originalData = try Data(contentsOf: fixture.archive)
        beginUpdate(fixture)

        selectEncryption("ZipCrypto")
        let password = "new-zipcrypto-password"
        enterUpdatePassword(password)
        confirmUpdate()
        waitForOperationToFinish()

        let entries = try assertUntouchedEntryPreserved(fixture, originalData: originalData)
        for (name, contents) in fixture.updatedPayloads {
            let entry = try XCTUnwrap(entries[name])
            XCTAssertTrue(entry.isEncrypted)
            XCTAssertNotEqual(entry.method, 99, "\(name) must not silently become AES")
            XCTAssertNil(entry.aesStrength)
            XCTAssertEqual(try unzipFixtureEntry(name, from: fixture.archive, password: password), Data(contents.utf8))
            XCTAssertEqual(try String(contentsOf: fixture.source.appendingPathComponent(name), encoding: .utf8), contents,
                           "Copy To must retain the source files")
        }
    }

    private func checkNone(_ fixture: Fixture) throws {
        let originalData = try Data(contentsOf: fixture.archive)
        beginUpdate(fixture)

        enterUpdatePassword("must-not-be-used")
        let reveal = app.checkBoxes["archiveUpdateEncryption.showPassword"]
        reveal.click()
        let plain = app.textFields["archiveUpdateEncryption.passwordPlain"]
        XCTAssertTrue(plain.waitForExistence(timeout: 5))
        XCTAssertEqual(plain.value as? String, "must-not-be-used")
        selectEncryption("None")
        let passwordField = app.secureTextFields.matching(identifier: "archiveUpdateEncryption.password").firstMatch
        XCTAssertTrue(passwordField.exists)
        XCTAssertFalse(passwordField.isEnabled)
        XCTAssertFalse(reveal.isEnabled)
        waitForRemoval(plain)
        confirmUpdate()
        waitForOperationToFinish()

        let entries = try assertUntouchedEntryPreserved(fixture, originalData: originalData)
        for (name, contents) in fixture.updatedPayloads {
            let entry = try XCTUnwrap(entries[name])
            XCTAssertFalse(entry.isEncrypted)
            XCTAssertNotEqual(entry.method, 99)
            XCTAssertNil(entry.aesStrength)
            XCTAssertEqual(try unzipFixtureEntry(name, from: fixture.archive), Data(contents.utf8))
        }
    }

    private func checkAES(_ fixture: Fixture) throws {
        let originalData = try Data(contentsOf: fixture.archive)
        beginUpdate(fixture)

        confirmUpdate()
        assertValidationKeepsArchiveUnchanged(fixture.archive, originalData: originalData, message: "Enter password")

        selectEncryption("AES-256")
        let password = "new-aes-password"
        enterUpdatePassword(password)
        let showPassword = app.checkBoxes.matching(identifier: "archiveUpdateEncryption.showPassword").firstMatch
        XCTAssertTrue(showPassword.exists)
        showPassword.click()
        let plainField = app.textFields.matching(identifier: "archiveUpdateEncryption.passwordPlain").firstMatch
        XCTAssertTrue(plainField.waitForExistence(timeout: 5))
        XCTAssertEqual(plainField.value as? String, password)
        showPassword.click()
        XCTAssertTrue(app.secureTextFields.matching(identifier: "archiveUpdateEncryption.password").firstMatch.isHittable)

        confirmUpdate()
        waitForOperationToFinish()

        let entries = try assertUntouchedEntryPreserved(fixture, originalData: originalData)
        for name in fixture.updatedPayloads.keys {
            let entry = try XCTUnwrap(entries[name])
            XCTAssertTrue(entry.isEncrypted)
            XCTAssertEqual(entry.method, 99, "\(name) should use ZIP AES")
            XCTAssertEqual(entry.aesStrength, 3, "\(name) should use AES-256")
        }
        // System unzip cannot read AES, so use the app to verify the selected
        // password and both updated files' contents.
        try extractUpdatedEntriesThroughUI(fixture, password: password)
    }

    private func checkPlainToAES(_ fixture: Fixture) throws {
        let originalData = try Data(contentsOf: fixture.archive)
        beginUpdate(fixture, expectedEncryption: "None")

        let passwordField = app.secureTextFields.matching(identifier: "archiveUpdateEncryption.password").firstMatch
        let showPassword = app.checkBoxes.matching(identifier: "archiveUpdateEncryption.showPassword").firstMatch
        XCTAssertTrue(passwordField.exists)
        XCTAssertFalse(passwordField.isEnabled)
        XCTAssertFalse(showPassword.isEnabled)

        selectEncryption("AES-256")
        XCTAssertTrue(passwordField.isEnabled)
        XCTAssertTrue(showPassword.isEnabled)
        let password = "encrypt-plain-zip-password"
        enterUpdatePassword(password)
        confirmUpdate()
        waitForOperationToFinish()

        let entries = try assertUntouchedEntryPreserved(fixture, originalData: originalData)
        XCTAssertFalse(try XCTUnwrap(entries["keep.txt"]).isEncrypted,
                       "The untouched plaintext entry must remain unencrypted")
        for name in fixture.updatedPayloads.keys {
            let entry = try XCTUnwrap(entries[name])
            XCTAssertTrue(entry.isEncrypted)
            XCTAssertEqual(entry.method, 99, "\(name) should use ZIP AES")
            XCTAssertEqual(entry.aesStrength, 3, "\(name) should use AES-256")
        }
        try extractUpdatedEntriesThroughUI(fixture, password: password)
    }

    // MARK: - File manager operations

    private var encryptionPopup: XCUIElement {
        app.popUpButtons.matching(identifier: "archiveUpdateEncryption.encryption").firstMatch
    }

    private var continueButton: XCUIElement {
        app.buttons.matching(identifier: "modal.button.1").firstMatch
    }

    private func confirmUpdate() {
        let dialog = app.dialogs.containing(.popUpButton, identifier: "archiveUpdateEncryption.encryption").firstMatch
        let button = dialog.buttons.matching(identifier: "modal.button.1").firstMatch
        XCTAssertTrue(button.isHittable)
        button.click()
    }

    private func beginUpdate(_ fixture: Fixture, move: Bool = false, expectedEncryption: String = "ZipCrypto") {
        XCTAssertEqual(leftPanePathField.value as? String, fixture.source.path)
        checkCopySources(fixture)
        selectFiles(fixture.updatedPayloads.keys.sorted())
        runDestinationDialog(menuItem: move ? "Move To…" : "Copy To…", destination: fixture.archive)

        let sheet = fileManagerWindow.sheets.containing(.staticText, identifier: "detailsWell.value.0").firstMatch
        let confirm = sheet.buttons["modal.button.1"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertEqual(confirm.title, move ? "Move" : "Add")
        XCTAssertEqual(sheet.staticTexts["detailsWell.value.0"].value as? String, fixture.archive.lastPathComponent)
        confirm.click()

        waitForRemoval(sheet)
        XCTAssertTrue(encryptionPopup.waitForExistence(timeout: 10),
                      "Updating a ZIP should request this operation's encryption")
        XCTAssertEqual(encryptionPopup.value as? String, expectedEncryption,
                       "The default encryption should reflect the ZIP's existing entries")
    }

    private func selectFiles(_ names: [String]) {
        for (index, name) in names.enumerated() {
            let cell = leftPaneTable.cells.staticTexts[name]
            XCTAssertTrue(cell.waitForExistence(timeout: 5))
            if index == 0 {
                cell.click()
            } else {
                XCUIElement.perform(withKeyModifiers: .command) {
                    cell.click()
                }
            }
        }
    }

    private func runDestinationDialog(menuItem: String, destination: URL) {
        app.menuBars.menuBarItems["File"].click()
        let item = app.menuBars.menuBarItems["File"].menus.menuItems[menuItem]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()

        let destinationField = app.comboBoxes.matching(identifier: "fileOperation.destinationPath").firstMatch
        XCTAssertTrue(destinationField.waitForExistence(timeout: 5))
        destinationField.click()
        destinationField.selectAll()
        destinationField.pasteText(destination.path)
        continueButton.click()
        waitForRemoval(destinationField, timeout: 10)
    }

    private func selectEncryption(_ title: String) {
        encryptionPopup.click()
        let item = encryptionPopup.menuItems[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        let selectionFinished = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            encryptionPopup.value as? String == title && !item.exists
        }, object: nil)
        wait(for: [selectionFinished], timeout: 5)
    }

    private func enterUpdatePassword(_ password: String) {
        let field = passwordField(prefix: "archiveUpdateEncryption")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        field.selectAll()
        field.pasteText(password)
    }

    private func passwordField(prefix: String) -> XCUIElement {
        let secure = app.secureTextFields.matching(identifier: "\(prefix).password").firstMatch
        if secure.exists, secure.isHittable {
            return secure
        }
        return app.textFields.matching(identifier: "\(prefix).passwordPlain").firstMatch
    }

    private func assertValidationKeepsArchiveUnchanged(_ archive: URL, originalData: Data, message: String,
                                                       file: StaticString = #filePath, line: UInt = #line)
    {
        let errorTitle = app.staticTexts[message].firstMatch
        XCTAssertTrue(errorTitle.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(encryptionPopup.exists, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: archive), originalData, file: file, line: line)
        let errorSheet = app.sheets.containing(.staticText, identifier: message).firstMatch
        XCTAssertTrue(errorSheet.exists, file: file, line: line)
        errorSheet.buttons.matching(identifier: "modal.button.0").firstMatch.click()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: errorTitle)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed, file: file, line: line)
    }

    private func waitForOperationToFinish() {
        waitForRemoval(encryptionPopup, timeout: 15)
        waitForTransferToFinish()
    }

    private func extractUpdatedEntriesThroughUI(_ fixture: Fixture, password: String) throws {
        navigateLeftPane(to: fixture.archive.deletingLastPathComponent().path)
        let archiveCell = leftPaneTable.cells.staticTexts[fixture.archive.lastPathComponent]
        XCTAssertTrue(archiveCell.waitForExistence(timeout: 5))
        archiveCell.doubleClick()
        let archiveOpened = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", fixture.archive.lastPathComponent),
            object: leftPanePathField,
        )
        wait(for: [archiveOpened], timeout: 10)
        selectFiles(fixture.updatedPayloads.keys.sorted())

        let output = fixture.root.appendingPathComponent("extracted", isDirectory: true)
        runDestinationDialog(menuItem: "Copy To…", destination: output)
        let secure = app.secureTextFields.matching(identifier: "passwordPrompt.password").firstMatch
        let plain = app.textFields.matching(identifier: "passwordPrompt.passwordPlain").firstMatch
        let promptAppeared = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            secure.exists || plain.exists
        }, object: nil)
        wait(for: [promptAppeared], timeout: 10)
        let field = passwordField(prefix: "passwordPrompt")
        field.click()
        field.selectAll()
        field.pasteText(password)
        continueButton.click()
        try checkFiles(fixture.updatedPayloads, in: output)
    }

    // MARK: - Fixtures and independent archive verification

    private struct Fixture {
        let root: URL
        let archive: URL
        let source: URL
        let oldPassword: String?
        let keptPayload: String
        let updatedPayloads: [String: String]
    }

    private func checkCopySources(_ fixture: Fixture) {
        for (name, contents) in fixture.updatedPayloads {
            XCTAssertEqual(try Data(contentsOf: fixture.source.appending(component: name)), Data(contents.utf8))
        }
    }

    private func assertUntouchedEntryPreserved(_ fixture: Fixture, originalData: Data) throws -> [String: ZipFixtureRecord] {
        checkCopySources(fixture)
        let updated = try Data(contentsOf: fixture.archive)
        let entries = try uniqueZipFixtureRecords(in: updated)
        let originals = try uniqueZipFixtureRecords(in: originalData)
        XCTAssertEqual(Set(entries.keys), ["keep.txt", "replace.txt", "added.txt"])
        let previous = try XCTUnwrap(originals["keep.txt"])
        let kept = try XCTUnwrap(entries["keep.txt"])
        XCTAssertEqual(kept.isEncrypted, fixture.oldPassword != nil)
        XCTAssertEqual(updated[kept.packedDataRange], originalData[previous.packedDataRange],
                       "The untouched entry must retain its original stored payload")
        XCTAssertEqual(try unzipFixtureEntry("keep.txt", from: fixture.archive, password: fixture.oldPassword),
                       Data(fixture.keptPayload.utf8))
        return entries
    }
}
