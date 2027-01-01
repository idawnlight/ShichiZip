import XCTest

/// Tests for hash/checksum calculation and the details dialog.
final class HashUITests: ShichiZipUITestCase {
    /// Verifies the checksum submenu lists expected algorithms,
    /// computes CRC-32, and checks the result in the details dialog.
    func testHashSubmenuAndCRC32Result() throws {
        let tempDir = try makeTemporaryDirectory(named: "hash")
        // CRC-32 of "hash input" = E982ED18
        try createTextFile(at: tempDir.appendingPathComponent("hashme.txt"), content: "hash input")

        navigateLeftPane(to: tempDir.path)

        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        let fileCell = table.cells.staticTexts["hashme.txt"]
        XCTAssertTrue(fileCell.waitForExistence(timeout: 5))
        fileCell.click()

        // Open File menu → Calculate checksum submenu
        app.menuBars.menuBarItems["File"].click()
        let checksumMenu = app.menuBars.menuBarItems["File"].menus.menuItems["Calculate checksum"]
        XCTAssertTrue(checksumMenu.waitForExistence(timeout: 5),
                      "Calculate checksum submenu should exist in File menu")
        checksumMenu.hover()

        // Verify key algorithms are listed
        let crc32Item = checksumMenu.menus.menuItems["CRC-32"]
        XCTAssertTrue(crc32Item.waitForExistence(timeout: 3), "CRC-32 should be in the checksum submenu")
        XCTAssertTrue(checksumMenu.menus.menuItems["SHA-256"].exists, "SHA-256 should be listed")
        XCTAssertTrue(checksumMenu.menus.menuItems["*"].exists, "* (all hashes) should be listed")

        // Click CRC-32 to compute
        crc32Item.click()

        // The details dialog should appear with the hash result
        let dialog = fileManagerWindow.sheets.containing(.button, identifier: "propertiesDialog.copy").firstMatch
        let okButton = dialog.buttons["modal.button.0"]
        XCTAssertTrue(okButton.waitForExistence(timeout: 15),
                      "Hash result dialog should appear with an OK button")

        // Verify the dialog contains the expected CRC-32 value
        let expectedCRC = "E982ED18"
        let valueText = dialog.staticTexts["detailsWell.value.0"]
        XCTAssertTrue(valueText.waitForExistence(timeout: 5), "Checksum value row should exist")
        let renderedText = (valueText.value as? String) ?? valueText.label
        XCTAssertTrue(renderedText.contains(expectedCRC),
                      "Dialog should contain CRC-32 result \(expectedCRC), got: \(renderedText)")

        okButton.click()
        XCTAssertTrue(app.state == .runningForeground)
    }
}
