import XCTest

extension AutoRefreshUITests {
    func checkPreview(of name: String, stagedContent: String? = nil) throws {
        let table = leftPaneTable
        let item = table.cells.staticTexts[name]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        let baseline = app.windows.allElementsBoundByIndex.map(\.title)
        let temporaryRoot = try XCTUnwrap(app.launchEnvironment["SHICHIZIP_UI_TEST_DIRECTORY"])
        let root = URL(fileURLWithPath: temporaryRoot, isDirectory: true)
        func previewDirectories() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("7zQ") }
        }
        XCTAssertTrue(try previewDirectories().isEmpty)
        table.typeKey(" ", modifierFlags: [])
        // The main table also contains the file name. Require a newly presented window
        // with this exact item, not an arbitrary progress sheet or the existing table.
        let opened = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            let windows = app.windows.allElementsBoundByIndex
            return windows.count > baseline.count && windows.contains { window in
                !baseline.contains(window.title) && (window.title.contains(name) || window.label.contains(name)
                    || window.staticTexts[name].exists)
            }
        }, object: nil)
        wait(for: [opened], timeout: 10)
        if let stagedContent {
            let directories = try previewDirectories()
            XCTAssertEqual(directories.count, 1)
            let staged = try XCTUnwrap(directories.first).appendingPathComponent(name)
            XCTAssertEqual(try Data(contentsOf: staged), Data(stagedContent.utf8))
        } else {
            XCTAssertTrue(try previewDirectories().isEmpty)
        }
        app.typeKey(" ", modifierFlags: [])
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            app.windows.allElementsBoundByIndex.map(\.title) == baseline && table.isHittable && item.isHittable
        }, object: nil)
        wait(for: [closed], timeout: 10)
        XCTAssertTrue(try previewDirectories().isEmpty)
        XCTAssertEqual(app.state, .runningForeground)
    }
}
