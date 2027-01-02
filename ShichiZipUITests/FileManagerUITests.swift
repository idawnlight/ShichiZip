import XCTest

/// Tests for the file manager window — the primary UI surface.
final class FileManagerUITests: ShichiZipUITestCase {
    func testFileListNavigationRenameAndDeletePreview() throws {
        let parent = try makeTemporaryDirectory(named: "FileList")
        let child = parent.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        try createTextFile(at: child.appendingPathComponent("hello.txt"), content: "hello")
        try Data(repeating: 0x61, count: 1).write(to: child.appendingPathComponent("alpha-small.bin"))
        try Data(repeating: 0x62, count: 4096).write(to: child.appendingPathComponent("zulu-large.bin"))
        try createTextFile(at: parent.appendingPathComponent("archive.tar.liz"), content: "original data")
        try createTextFile(at: parent.appendingPathComponent("source.txt"), content: "source")
        try createTextFile(at: parent.appendingPathComponent("existing.txt"), content: "existing")
        try launch(preferences: ["FileManager.IsDualPane": false, "FileManager.ListViewInfo.FSFolder": Self.visibleSizeLayout])
        try step("Check the launch path and the system temporary directory spelling") {
            XCTAssertTrue(fileManagerWindow.waitForExistence(timeout: 10))
            XCTAssertTrue(leftPanePathField.waitForExistence(timeout: 5))
            XCTAssertFalse(try XCTUnwrap(leftPanePathField.value as? String).isEmpty)
            navigateLeftPane(to: "/tmp")
            waitForDirectory("/tmp")
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        step("Navigate to three files; check restored geometry, size order and both status fields") {
            navigateLeftPane(to: child.path)
            waitForDirectory(child.path)
            checkFileListing()
        }
        step("Use Up to return to the rename fixtures") {
            let up = app.buttons.matching(identifier: "fileManager.upButton").firstMatch
            XCTAssertTrue(up.waitForExistence(timeout: 5))
            up.click()
            waitForDirectory(parent.path)
        }
        try step("Rename a compound archive by typing immediately and pressing Return") { try checkStemRename(in: parent) }
        try step("Retry a conflicting rename in the same form") { try checkRenameConflict(in: parent) }
        try step("Cancel a five-item deletion with independently scrolling details", checkDeletePreview)
    }

    private func waitForDirectory(_ path: String) {
        let predicate = NSPredicate(format: "value == %@", path)
        wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: leftPanePathField)], timeout: 5)
    }

    private func checkFileListing() {
        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        let largeName = table.staticTexts["zulu-large.bin"]
        let smallName = table.staticTexts["alpha-small.bin"]
        XCTAssertTrue(largeName.waitForExistence(timeout: 5))
        XCTAssertTrue(smallName.waitForExistence(timeout: 5))

        XCTAssertLessThan(largeName.frame.minY,
                          smallName.frame.minY,
                          "Saved size-descending sort should place the larger file above the smaller file")

        let nameTextOffset = largeName.frame.minX - table.frame.minX
        XCTAssertGreaterThan(nameTextOffset,
                             300,
                             "Saved size column width should shift the name column to the right")
        XCTAssertLessThan(nameTextOffset,
                          360,
                          "Saved size column width should be restored within the expected table geometry")
        XCTAssertGreaterThan(largeName.frame.width,
                             300,
                             "Saved name column width should be reflected in the name cell text field")
        let hello = table.cells.staticTexts["hello.txt"]
        XCTAssertTrue(hello.waitForExistence(timeout: 5))
        XCTAssertLessThan(largeName.frame.minY, hello.frame.minY)
        XCTAssertLessThan(hello.frame.minY, smallName.frame.minY)
        let statusLabel = app.staticTexts.matching(identifier: "fileManager.statusLabel").firstMatch
        XCTAssertTrue(statusLabel.waitForExistence(timeout: 5))
        let statusDetailLabel = app.staticTexts.matching(identifier: "fileManager.statusDetailLabel").firstMatch
        XCTAssertTrue(statusDetailLabel.waitForExistence(timeout: 5))

        // Wait for the listing to complete
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS '3'"),
            object: statusLabel,
        )
        wait(for: [expectation], timeout: 5)
    }

    private func beginRename(of file: URL) -> XCUIElement {
        let cell = leftPaneTable.cells.staticTexts[file.lastPathComponent]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.click()
        let fileMenu = app.menuBars.menuBarItems["File"]
        fileMenu.click()
        fileMenu.menus.menuItems["Rename"].click()
        let field = app.textFields["textInputPrompt.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return field
    }

    private func checkStemRename(in directory: URL) throws {
        let source = directory.appendingPathComponent("archive.tar.liz")
        let renamed = directory.appendingPathComponent("2026.tar.liz")
        let field = beginRename(of: source)
        // Type immediately without clicking or selecting. Digits don't start a phonetic composition.
        app.typeText("2026")
        XCTAssertEqual(field.value as? String, renamed.lastPathComponent)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(leftPaneTable.staticTexts[renamed.lastPathComponent].waitForExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "original data")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    private func checkRenameConflict(in directory: URL) throws {
        let source = directory.appendingPathComponent("source.txt")
        let existing = directory.appendingPathComponent("existing.txt")
        let renamed = directory.appendingPathComponent("renamed.txt")

        let field = beginRename(of: source)
        field.selectAll()
        field.pasteText(existing.lastPathComponent)
        let rename = app.buttons["modal.button.1"]
        XCTAssertTrue(rename.isEnabled)
        rename.click()

        let dismiss = app.sheets.buttons["OK"].firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
        let titles = app.sheets.staticTexts.matching(identifier: "modal.title").allElementsBoundByIndex
        XCTAssertTrue(titles.contains { ($0.value as? String ?? $0.label).contains(existing.lastPathComponent) })
        let path = app.sheets.staticTexts["detailsWell.value.0"]
        XCTAssertTrue((path.value as? String ?? path.label).hasSuffix("/" + existing.lastPathComponent))
        let messages = app.sheets.staticTexts.allElementsBoundByIndex.map { $0.value as? String ?? $0.label }
        XCTAssertFalse(messages.contains { $0.contains(source.lastPathComponent) })
        let conflict = CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: existing.path, NSURLErrorKey: existing])
        let reason = try XCTUnwrap((conflict as NSError).localizedFailureReason)
        XCTAssertTrue(messages.contains { $0.contains(reason) })
        XCTAssertTrue(field.exists)
        XCTAssertTrue(rename.exists)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "source")
        dismiss.click()
        waitForRemoval(dismiss)
        XCTAssertEqual(field.value as? String, existing.lastPathComponent)

        field.click()
        field.selectAll()
        field.pasteText(renamed.lastPathComponent)
        rename.click()
        waitForRemoval(field)
        XCTAssertTrue(leftPaneTable.staticTexts[renamed.lastPathComponent].waitForExistence(timeout: 5))
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "source")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "existing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    private func checkDeletePreview() throws {
        let folder = try makeTemporaryDirectory(named: "LongDeletePreview")
        let files = ["a.txt"] + (1 ... 4).map { "item-\($0)-" + String(repeating: "x", count: 235) + ".txt" }
        for name in files { try createTextFile(at: folder.appendingPathComponent(name)) }
        navigateLeftPane(to: folder.path)
        waitForDirectory(folder.path)
        let first = leftPaneTable.cells.staticTexts["a.txt"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.click()
        app.typeKey("a", modifierFlags: .command)
        let fileMenu = app.menuBars.menuBarItems["File"]
        fileMenu.click()
        fileMenu.menus.menuItems["Delete"].click()
        let details = app.descendants(matching: .any).matching(identifier: "modal.details").firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertEqual(details.frame.height, 240, accuracy: 1)
        let cancel = app.buttons["modal.button.0"]
        let remove = app.buttons["modal.button.1"]
        for button in [cancel, remove] {
            XCTAssertTrue(button.isHittable)
            XCTAssertFalse(details.frame.intersects(button.frame))
        }
        cancel.click()
        waitForRemoval(details)
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)), Set(files))
    }

    private static let visibleSizeLayout: Data = {
        let propertyList: [String: Any] = [
            "version": 1,
            "sortKey": "size",
            "ascending": false,
            "columns": [
                ["id": "size", "isVisible": true, "width": 280.0],
                ["id": "name", "isVisible": true, "width": 360.0],
                ["id": "modified", "isVisible": true, "width": 140.0],
                ["id": "created", "isVisible": true, "width": 140.0],
            ],
        ]

        return encodedListLayout(propertyList)
    }()
}

final class FileManagerTransferUITests: ShichiZipUITestCase {
    func testHiddenColumnsHistoryTransfersAndPaneReactivation() throws {
        let first = try makeTemporaryDirectory(named: "HiddenListViewColumns")
        let second = try makeTemporaryDirectory(named: "History-Second")
        let current = try makeTemporaryDirectory(named: "History-Current")
        try Data([0x61]).write(to: first.appending(component: "alpha.bin"))
        let copies = try makeTemporaryDirectory(named: "copy-destination")
        let moves = try makeTemporaryDirectory(named: "move-destination")
        try createTextFile(at: current.appending(component: "copy-source.txt"), content: "copied by paste")
        try createTextFile(at: current.appending(component: "move-source.txt"), content: "moved by dialog")
        try launch(preferences: [
            "FileManager.IsDualPane": false, "FileManager.AutoRefresh": false,
            "FileManager.ListViewInfo.FSFolder": Self.hiddenSizeLayout,
        ])
        step("Restore the hidden size column without reserving its width") {
            navigateLeftPane(to: first.path)
            checkHiddenSizeColumn()
        }
        try step("Delete two history entries across Cancel and a manual refresh") {
            try checkFolderHistory(first: first, second: second, current: current)
        }
        try step("Copy and move via distinct File menu commands") {
            try checkFileTransfers(in: current, copyTo: copies, moveTo: moves)
        }
        try step("Cancel the second move and refresh the source without a watcher", checkCancelledSecondMove)
        try step("Reactivate a closed directory using its button and its address", checkReactivation)
        step("Show, hide and restore the right pane without a reactivation overlay") {
            waitForPaneCount(1)
            for count in [2, 1, 2, 1] { toggleDualPane(expecting: count) }
        }
    }

    private func checkHiddenSizeColumn() {
        let table = leftPaneTable
        XCTAssertTrue(table.waitForExistence(timeout: 10))

        let nameText = table.staticTexts["alpha.bin"]
        XCTAssertTrue(nameText.waitForExistence(timeout: 5))

        let nameTextOffset = nameText.frame.minX - table.frame.minX
        XCTAssertLessThan(nameTextOffset,
                          120,
                          "Hidden size column should not reserve visible space before the name column")
        XCTAssertGreaterThan(nameText.frame.width,
                             300,
                             "Saved name column width should still be restored when a preceding size column is hidden")
    }

    private static let hiddenSizeLayout: Data = {
        let propertyList: [String: Any] = [
            "version": 1,
            "sortKey": "name",
            "ascending": true,
            "columns": [
                ["id": "size", "isVisible": false, "width": 280.0],
                ["id": "name", "isVisible": true, "width": 360.0],
                ["id": "modified", "isVisible": true, "width": 140.0],
                ["id": "created", "isVisible": true, "width": 140.0],
            ],
        ]

        return encodedListLayout(propertyList)
    }()
}

private func encodedListLayout(_ propertyList: [String: Any]) -> Data {
    do {
        return try PropertyListSerialization.data(fromPropertyList: propertyList,
                                                  format: .xml,
                                                  options: 0)
    } catch {
        fatalError("Could not encode list-view defaults for UI test: \(error)")
    }
}
