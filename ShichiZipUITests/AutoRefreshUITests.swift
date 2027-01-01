import XCTest

final class AutoRefreshUITests: ShichiZipUITestCase {
    override var launchesInSetUp: Bool { false }

    func testExternalChangesChecksumAndQuickLook() throws {
        let (archive, directory) = try makeTestArchive(named: "QuickLook", payloads: ["readme.txt": "Archive content for preview"])
        let existingFile = directory.appendingPathComponent("doomed.txt")
        try createTextFile(at: existingFile)
        try launch(preferences: ["FileManager.AutoRefresh": true, "FileManagerShortcutPreset": 0])
        navigateLeftPane(to: directory.path)
        try step("Observe create, delete and rename without a manual refresh") {
            try checkExternalChanges(in: directory, deleting: existingFile)
        }
        step("Compute CRC-32 of the renamed file via File → Calculate checksum") { checkChecksum(of: "renamed.txt") }
        try step("Preview a local file and return to its table") { try checkPreview(of: "renamed.txt") }
        try step("Open the ZIP, preview the member and release its staged file") {
            let cell = leftPaneTable.cells.staticTexts[archive.lastPathComponent]
            XCTAssertTrue(cell.waitForExistence(timeout: 5))
            cell.doubleClick()
            let opened = NSPredicate(format: "value CONTAINS %@", archive.lastPathComponent)
            wait(for: [XCTNSPredicateExpectation(predicate: opened, object: leftPanePathField)], timeout: 10)
            try checkPreview(of: "readme.txt", stagedContent: "Archive content for preview")
        }
    }

    private func checkExternalChanges(in tempDir: URL, deleting existingFile: URL) throws {
        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        XCTAssertTrue(table.cells.staticTexts["doomed.txt"].waitForExistence(timeout: 5))

        // 1. Create a file externally — should appear
        try createTextFile(at: tempDir.appendingPathComponent("appeared.txt"), content: "hash input")
        XCTAssertTrue(table.cells.staticTexts["appeared.txt"].waitForExistence(timeout: 5),
                      "Externally created file should appear via auto refresh")

        // 2. Delete a file externally — should disappear
        try FileManager.default.removeItem(at: existingFile)
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: table.cells.staticTexts["doomed.txt"],
        )
        wait(for: [gone], timeout: 5)

        // 3. Rename a file externally — old name gone, new name visible
        try FileManager.default.moveItem(at: tempDir.appendingPathComponent("appeared.txt"),
                                         to: tempDir.appendingPathComponent("renamed.txt"))
        XCTAssertTrue(table.cells.staticTexts["renamed.txt"].waitForExistence(timeout: 5),
                      "Renamed file should appear via auto refresh")
        XCTAssertFalse(table.cells.staticTexts["appeared.txt"].exists,
                       "Old file name should no longer be visible")
    }
}
