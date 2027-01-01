import XCTest

/// Base class for ShichiZip UI tests.
///
/// Provides a launched app instance and common helpers for
/// navigating the file manager, opening archives, and interacting
/// with dialogs.
@MainActor
class ShichiZipUITestCase: XCTestCase {
    var app: XCUIApplication!
    private var launched = false
    private var directories: [URL] = []

    var launchesInSetUp: Bool { true }
    var initialPreferences: [String: Any] { [:] }

    private static let defaultLaunchEnvironment: [String: String] = [
        "SHICHIZIP_TEST_HOST": "1",
        "SHICHIZIP_FORCE_DEFAULT_LAUNCH": "1",
        "SHICHIZIP_DISABLE_LIST_VIEW_INFO_PERSISTENCE": "1",
        "SHICHIZIP_DISABLE_SMART_QUICK_EXTRACT_REVEAL": "1",
    ]

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        if launchesInSetUp { try launch() }
    }

    func launch(preferences: [String: Any] = [:], archive: URL? = nil) throws {
        precondition(!launched, "A journey gets exactly one cold launch")
        let baseline: [String: Any] = [
            "LanguageOverride": "en", "RememberRecentArchives": false,
            "RevealAfterTransfer": false, "RevealAfterExtractInFileManager": false,
            "LaunchOpenRevealAfterExtract": false, "MoveArchiveToTrashAfterExtraction": false,
        ]
        let seed = baseline.merging(initialPreferences) { _, value in value }.merging(preferences) { _, value in value }
        let data = try PropertyListSerialization.data(fromPropertyList: seed, format: .binary, options: 0)
        app.launchEnvironment.merge(Self.defaultLaunchEnvironment) { _, new in new }
        app.launchEnvironment["SHICHIZIP_UI_TEST_PREFERENCES_V1"] = data.base64EncodedString()
        app.launchEnvironment["SHICHIZIP_UI_TEST_DIRECTORY"] = try makeTemporaryDirectory(named: "Launch").path
        app.launchEnvironment["SHICHIZIP_UI_TEST_LAUNCH_OPEN_ARCHIVES"] = archive?.path
        launched = true
        app.launch()
    }

    override func tearDown() async throws {
        if launched, let app, app.state != .notRunning {
            app.terminate()
            XCTAssertTrue(app.wait(for: .notRunning, timeout: 5))
        }
        if !launched || app.state == .notRunning {
            for directory in directories { try? FileManager.default.removeItem(at: directory) }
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

    /// Navigates the left pane to the given directory path by pasting into the path field.
    func navigateLeftPane(to path: String) {
        let pathField = leftPanePathField
        pathField.click()
        pathField.selectAll()
        pathField.pasteText(path)
        pathField.typeText("\r")
    }

    /// Creates a temporary directory for test fixtures and returns its path.
    /// Keep watched fixtures alive until the app has exited.
    func makeTemporaryDirectory(named name: String = "UITest") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShichiZipUITests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url)
        return url
    }

    /// Creates a simple text file at the given URL.
    func createTextFile(at url: URL, content: String = "test content") throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Waits for a UI element to exist, with a configurable timeout.
    @discardableResult
    func waitForElement(_ element: XCUIElement,
                        timeout: TimeInterval = 10,
                        message: String? = nil) -> Bool
    {
        let exists = element.waitForExistence(timeout: timeout)
        if !exists, let message {
            XCTFail(message)
        }
        return exists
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
    /// All UI-test archive fixtures are `.zip` archives produced via `/usr/bin/zip`,
    /// so zipinfo (shipped with macOS) is always sufficient. Do not branch on a
    /// locally installed 7z binary; test behavior should not depend on developer tools.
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

    /// Polls for a file at `url` until it appears or `timeout` expires.
    func waitForFile(at url: URL, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: url.path) {
                return true
            }
            usleep(500_000)
        }
        return false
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
