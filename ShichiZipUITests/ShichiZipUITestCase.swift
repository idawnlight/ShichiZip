import AppKit
import XCTest

/// Base class for ShichiZip UI tests.
///
/// Each journey prepares its fixtures before launching one isolated app process.
@MainActor
class ShichiZipUITestCase: XCTestCase {
    var app: XCUIApplication!
    private var launched = false
    private var directories: [URL] = []

    private(set) var launchDirectory: URL?

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func launch(preferences: [String: Any] = [:], archive: URL? = nil) throws {
        precondition(!launched, "A journey gets exactly one cold launch")
        guard app.state == .notRunning else { throw CocoaError(.executableNotLoadable) }
        let directory = try makeTemporaryDirectory(named: "Launch")
        launchDirectory = directory
        var seed: [String: Any] = [
            "LanguageOverride": "en", "RememberRecentArchives": false,
            "RevealAfterTransfer": false, "RevealAfterExtractInFileManager": false,
            "LaunchOpenRevealAfterExtract": false, "MoveArchiveToTrashAfterExtraction": false,
        ]
        seed.merge(preferences) { _, value in value }
        let data = try PropertyListSerialization.data(fromPropertyList: seed, format: .binary, options: 0)
        app.launchEnvironment["SHICHIZIP_TEST_HOST"] = "1"
        app.launchEnvironment["SHICHIZIP_FORCE_DEFAULT_LAUNCH"] = "1"
        app.launchEnvironment["SHICHIZIP_DISABLE_LIST_VIEW_INFO_PERSISTENCE"] = "1"
        app.launchEnvironment["SHICHIZIP_DISABLE_SMART_QUICK_EXTRACT_REVEAL"] = "1"
        app.launchEnvironment["SHICHIZIP_UI_TEST_PREFERENCES_V1"] = data.base64EncodedString()
        app.launchEnvironment["SHICHIZIP_UI_TEST_DIRECTORY"] = directory.path
        app.launchEnvironment["SHICHIZIP_UI_TEST_LAUNCH_OPEN_ARCHIVES"] = archive?.path
        launched = true
        app.launch()
        // HUD journeys check their own first screen; do not wait for a file-manager window.
        guard archive == nil else { return }
        XCTAssertTrue(fileManagerWindow.waitForExistence(timeout: 10))
        if preferences["FileManager.ToolbarStyle"] as? String == "unified" {
            XCTAssertEqual(fileManagerWindow.title, directory.lastPathComponent)
        } else {
            XCTAssertTrue(leftPanePathField.waitForExistence(timeout: 5))
            XCTAssertEqual(leftPanePathField.value as? String, directory.path)
        }
    }

    override func tearDown() async throws {
        if launched, let app, app.state != .notRunning {
            app.terminate()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        }
        if !launched || app.state == .notRunning {
            for directory in directories {
                try? FileManager.default.removeItem(at: directory)
            }
        }
        app = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    func step(_ title: String, _ body: () throws -> Void) rethrows {
        try XCTContext.runActivity(named: title) { _ in try body() }
    }

    func waitForRemoval(_ element: XCUIElement, timeout: TimeInterval = 5) {
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == NO"), object: element)
        wait(for: [removed], timeout: timeout)
    }

    /// The file manager window (first window shown on launch).
    var fileManagerWindow: XCUIElement {
        app.windows.firstMatch
    }

    /// Returns the left pane's file table.
    var leftPaneTable: XCUIElement {
        app.tables.matching(identifier: "fileManager.tableView").firstMatch
    }

    /// Returns the path field in the left pane.
    var leftPanePathField: XCUIElement {
        app.textFields.matching(identifier: "fileManager.pathField").firstMatch
    }

    var rightPaneTable: XCUIElement {
        fileManagerWindow.tables.matching(identifier: "fileManager.tableView").element(boundBy: 1)
    }

    var rightPanePathField: XCUIElement {
        fileManagerWindow.textFields.matching(identifier: "fileManager.pathField").element(boundBy: 1)
    }

    /// Navigates the left pane to the given directory path by pasting into the path field.
    func navigateLeftPane(to path: String) {
        navigatePane(leftPanePathField, to: path)
    }

    func navigatePane(_ pathField: XCUIElement, to path: String) {
        XCTAssertTrue(pathField.waitForExistence(timeout: 10), "Path field should exist before navigating")
        pathField.click()
        // A transient input source indicator can cover the field on a second hit test.
        app.selectAll()
        app.pasteText(path)
        XCTAssertEqual(pathField.value as? String, path)
        app.typeKey(.return, modifierFlags: [])
    }

    func toggleDualPane(expecting count: Int) {
        let view = app.menuBars.menuBarItems["View"]
        view.click()
        let item = view.menus.menuItems["2 Panels"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        waitForPaneCount(count)
    }

    func waitForPaneCount(_ count: Int) {
        let tables = app.tables.matching(identifier: "fileManager.tableView")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            tables.count == count && !app.buttons["fileManager.reactivateButton"].exists
        }, object: nil)
        wait(for: [ready], timeout: 10)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func waitForTransferToFinish() {
        let complete = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            !app.buttons["operationProgress.cancel"].exists && !app.sheets.firstMatch.exists &&
                !app.dialogs.firstMatch.exists && leftPaneTable.isHittable
        }, object: nil)
        wait(for: [complete], timeout: 15)
    }

    private static let fixtureRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL

    /// Creates a temporary directory for test fixtures and returns its path.
    /// Keep watched fixtures alive until the app has exited.
    func makeTemporaryDirectory(named name: String = "UITest") throws -> URL {
        precondition(!name.contains("/"))
        let url = Self.fixtureRoot
            .appendingPathComponent("ShichiZipUITests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        directories.append(url)
        return url
    }

    /// Creates a simple text file at the given URL.
    func createTextFile(at url: URL, content: String = "test content") throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Archive Creation

    @discardableResult
    func runUITestCLITool(_ executablePath: String,
                          arguments: [String],
                          currentDirectoryURL: URL? = nil,
                          captureStandardOutput: Bool = false) throws -> String
    {
        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()

        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectoryURL
        process.standardOutput = captureStandardOutput ? outputPipe : FileHandle.nullDevice
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        let outputData = captureStandardOutput ? outputPipe.fileHandleForReading.readDataToEndOfFile() : Data()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: outputData, encoding: .utf8) ?? ""
        let errorOutput = String(data: errorData, encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            let details = errorOutput.isEmpty ? "" : ": \(errorOutput)"
            throw NSError(domain: "ShichiZipUITests",
                          code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey:
                              "\(executablePath) failed (status \(process.terminationStatus))\(details)"])
        }

        return output
    }

    /// Creates a `.zip` fixture from files already present in `directory`.
    ///
    /// Returns the URL of the created archive.
    func createTestArchive(named name: String,
                           sourceFileNames: [String],
                           in directory: URL,
                           password: String? = nil) throws -> URL
    {
        let archiveURL = directory.appendingPathComponent("\(name).zip")
        // -q: quiet, -X: omit platform-specific extras, --: end options.
        var arguments = ["-q", "-X"]
        if let password {
            arguments += ["-P", password]
        }
        arguments += [archiveURL.path, "--"] + sourceFileNames

        try runUITestCLITool("/usr/bin/zip",
                             arguments: arguments,
                             currentDirectoryURL: directory)
        return archiveURL
    }

    /// Extracts one entry from a `.zip` fixture using the system-provided unzip.
    func extractArchiveEntry(_ entryName: String,
                             from archiveURL: URL,
                             to destinationDirectory: URL) throws -> URL
    {
        try runUITestCLITool("/usr/bin/unzip",
                             arguments: ["-q", archiveURL.path, entryName, "-d", destinationDirectory.path])
        return destinationDirectory.appendingPathComponent(entryName)
    }

    /// Lists `.zip` fixture contents using the system-provided zipinfo.
    ///
    /// Do not rely on a developer's locally installed 7z binary.
    func listArchiveContents(_ archiveURL: URL) throws -> String {
        try runUITestCLITool("/usr/bin/zipinfo",
                             arguments: ["-1", archiveURL.path],
                             captureStandardOutput: true)
    }

    /// Convenience: creates a temp directory, writes the given payload
    /// files, archives them, then removes the loose source files.
    ///
    /// Returns `(archiveURL, containingDirectory)`.
    func makeTestArchive(named name: String,
                         payloads: [String: String] = ["payload.txt": "test content"],
                         password: String? = nil) throws -> (archive: URL, directory: URL)
    {
        let tempDir = try makeTemporaryDirectory(named: name)
        for (fileName, content) in payloads {
            try createTextFile(at: tempDir.appendingPathComponent(fileName), content: content)
        }

        let archiveURL = try createTestArchive(named: name,
                                               sourceFileNames: Array(payloads.keys),
                                               in: tempDir,
                                               password: password)

        // Remove the loose source files so only the archive is listed.
        for fileName in payloads.keys {
            try FileManager.default.removeItem(at: tempDir.appendingPathComponent(fileName))
        }
        return (archiveURL, tempDir)
    }

    // MARK: - File Polling

    func waitForFile(at url: URL, containing bytes: Data? = nil, timeout: TimeInterval = 15) -> Bool {
        let ready = NSPredicate { _, _ in
            if let bytes { return (try? Data(contentsOf: url)) == bytes }
            return FileManager.default.fileExists(atPath: url.path)
        }
        if ready.evaluate(with: nil) { return true }
        let expectation = XCTNSPredicateExpectation(predicate: ready, object: nil)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    func checkFiles(_ contents: [String: String], in directory: URL) throws {
        for (name, text) in contents {
            let file = directory.appending(component: name)
            XCTAssertTrue(waitForFile(at: file, containing: Data(text.utf8)), "Expected complete output: \(name)")
        }
        waitForTransferToFinish()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), contents.keys.sorted())
    }
}

// MARK: - XCUIElement Helpers

extension XCUIElement {
    /// Select all text in a text field (Cmd-A).
    func selectAll() {
        typeKey("a", modifierFlags: .command)
    }

    /// Pastes text via the pasteboard (much faster than `typeText` for long strings).
    func pasteText(_ text: String) {
        let pasteboard = NSPasteboard.general
        let previous = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        typeKey("v", modifierFlags: .command)
        // Restore previous pasteboard content.
        pasteboard.clearContents()
        if let previous {
            pasteboard.setString(previous, forType: .string)
        }
    }
}
