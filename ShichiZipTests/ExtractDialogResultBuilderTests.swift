import AppKit
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

final class ExtractDialogResultBuilderTests: XCTestCase {
    @MainActor
    func testPreviewClearsUnusablePathsAndMatchesSubmittedDestination() throws {
        let root = try makeTemporaryDirectory(named: "extract-live-preview")
        let state = makeState(destinationPath: " First/../Output ", splitDestination: true, splitName: "  Archive  ")
        let content = ExtractDialogContentController(
            state: state, pathModeOptions: [], overwriteModeOptions: [], destinationHistoryEntries: [],
            baseDirectory: root, sourceArchiveAvailableForMoveToTrash: false,
            sourceArchiveAvailableForQuarantineInheritance: false,
        )
        func field(_ id: String, in view: NSView) -> NSTextField? {
            if view.accessibilityIdentifier() == id { return view as? NSTextField }
            for child in view.subviews {
                if let result = field(id, in: child) { return result }
            }
            return nil
        }
        let path = try XCTUnwrap(content.preferredFirstResponder as? NSTextField)
        let name = try XCTUnwrap(field("extract.splitName", in: content.view))
        let preview = try XCTUnwrap(field("extract.resolvedPath", in: content.view))
        let submitted = try content.resultBuilder.buildResult(from: state).result.destinationURL
        XCTAssertTrue(submitted.hasDirectoryPath)
        XCTAssertEqual(preview.stringValue, submitted.path + "/")

        let shortSize = content.view.fittingSize
        path.stringValue = String(repeating: "long-segment/", count: 20)
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: path))
        XCTAssertEqual(content.view.fittingSize, shortSize)
        XCTAssertTrue(preview.usesSingleLineMode)
        XCTAssertEqual(preview.lineBreakMode, .byTruncatingMiddle)
        XCTAssertEqual(preview.toolTip, root.path + "/" + path.stringValue + "Archive/")
        path.stringValue = state.destinationPath
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: path))

        // The combo box posts its selection notification before replacing the visible text.
        content.comboBoxSelectionDidChange(Notification(name: NSComboBox.selectionDidChangeNotification, object: path))
        path.stringValue = "History"
        _ = RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(preview.stringValue, root.path + "/History/Archive/")
        path.stringValue = state.destinationPath
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: path))

        for invalid in ["", ".", "..", "a/b"] {
            name.stringValue = invalid
            name.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: name))
            XCTAssertTrue(preview.stringValue.isEmpty)
            XCTAssertNil(preview.toolTip)
        }
        name.stringValue = "Other"
        name.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: name))
        XCTAssertEqual(preview.stringValue, root.path + "/Output/Other/")

        path.stringValue = "  "
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: path))
        XCTAssertTrue(preview.stringValue.isEmpty)
        XCTAssertNil(preview.toolTip)
        content.updateStateFromControls()
        XCTAssertThrowsError(try content.resultBuilder.buildResult(from: content.state))
    }

    func testLexicalResolutionTreatsBaseAsDirectoryAndPreservesDirectoryHint() throws {
        let root = URL(filePath: "/example/missing", directoryHint: .notDirectory)
        let builder = ExtractDialogResultBuilder(baseDirectory: root)
        let url = try builder.lexicalBaseURL(from: "a/../b")
        XCTAssertTrue(url.hasDirectoryPath)
        XCTAssertEqual(url.path, "/example/missing/b")
        XCTAssertEqual(try builder.lexicalBaseURL(from: "~").path, URL.homeDirectory.path)
        XCTAssertEqual(try builder.lexicalBaseURL(from: "/").path(percentEncoded: false), "/")
    }

    func testOnlyEmptyPasswordIsMissingAndWhitespaceIsPreserved() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-password")
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)
        var state = makeState(destinationPath: tempRoot.path)

        XCTAssertNil(try builder.buildResult(from: state).result.password)
        for password in ["  secret \n", " \t\n"] {
            state.password = password
            XCTAssertEqual(try builder.buildResult(from: state).result.password, password)
        }
    }

    func testRelativeDestinationResolvesUnderBaseDirectoryWithoutCreatingDirectory() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-relative-destination")
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)

        let resolved = try builder.buildResult(from: makeState(destinationPath: "Nested/Output"))
        let expectedURL = tempRoot.appendingPathComponent("Nested/Output").standardizedFileURL

        XCTAssertEqual(resolved.baseDestinationURL.path, expectedURL.path)
        XCTAssertEqual(resolved.result.destinationURL.path, expectedURL.path)
        XCTAssertFalse(directoryExists(at: expectedURL))
    }

    func testExistingFileDestinationIsRejected() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-file-destination")
        let fileURL = tempRoot.appendingPathComponent("payload.txt")
        try Data("payload".utf8).write(to: fileURL)
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)

        XCTAssertThrowsError(try builder.buildResult(from: makeState(destinationPath: fileURL.path))) { error in
            let cocoaError = error as NSError
            XCTAssertEqual(cocoaError.domain, NSCocoaErrorDomain)
            XCTAssertEqual(cocoaError.code, NSFileWriteUnknownError)
            XCTAssertEqual(cocoaError.userInfo[NSFilePathErrorKey] as? String, fileURL.path)
            XCTAssertNil(cocoaError.userInfo[NSLocalizedDescriptionKey])
            let underlying = cocoaError.userInfo[NSUnderlyingErrorKey] as? NSError
            XCTAssertEqual(underlying?.domain, NSPOSIXErrorDomain)
            XCTAssertEqual(underlying?.code, Int(ENOTDIR))
        }
    }

    func testSplitDestinationAppendsTrimmedFolderName() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-split-destination")
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)

        let resolved = try builder.buildResult(from: makeState(destinationPath: tempRoot.path,
                                                               splitDestination: true,
                                                               splitName: "  Archive Output  "))

        XCTAssertEqual(resolved.baseDestinationURL, tempRoot.standardizedFileURL)
        XCTAssertEqual(resolved.result.destinationURL,
                       tempRoot.appendingPathComponent("Archive Output", isDirectory: true).standardizedFileURL)
        XCTAssertFalse(directoryExists(at: resolved.result.destinationURL))
    }

    func testEmptySplitDestinationNameIsRejected() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-empty-split-name")
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)

        XCTAssertThrowsError(try builder.buildResult(from: makeState(destinationPath: tempRoot.path,
                                                                     splitDestination: true,
                                                                     splitName: " \t\n")))
        { error in
            let cocoaError = error as NSError
            XCTAssertEqual(cocoaError.domain, NSCocoaErrorDomain)
            XCTAssertEqual(cocoaError.code, NSFileWriteInvalidFileNameError)
        }
    }

    func testRevealAfterExtractInFileManagerChoiceIsReturned() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-reveal-in-finder")
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)
        var state = makeState(destinationPath: tempRoot.path)
        state.revealAfterExtractInFileManager = true

        let resolved = try builder.buildResult(from: state)

        XCTAssertTrue(resolved.result.revealAfterExtractInFileManager)
    }

    func testSplitDestinationRejectsPathComponentsAndFilesButAllowsExistingDirectories() throws {
        let tempRoot = try makeTemporaryDirectory(named: "extract-dialog-invalid-split-name")
        let builder = ExtractDialogResultBuilder(baseDirectory: tempRoot)
        for name in [".", "..", "Nested/Output"] {
            XCTAssertThrowsError(try builder.buildResult(from: makeState(destinationPath: tempRoot.path,
                                                                         splitDestination: true,
                                                                         splitName: name)))
        }

        let outputURL = tempRoot.appendingPathComponent("Output")
        try Data("payload".utf8).write(to: outputURL)
        let state = makeState(destinationPath: tempRoot.path, splitDestination: true, splitName: "Output")
        XCTAssertThrowsError(try builder.buildResult(from: state))
        try FileManager.default.removeItem(at: outputURL)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: false)
        XCTAssertEqual(try builder.buildResult(from: state).result.destinationURL, outputURL.standardizedFileURL)
    }

    private func makeState(destinationPath: String,
                           splitDestination: Bool = false,
                           splitName: String = "Archive") -> ExtractDialogState
    {
        ExtractDialogState(destinationPath: destinationPath,
                           pathMode: .fullPaths,
                           overwriteMode: .ask,
                           password: "",
                           preserveNtSecurityInfo: false,
                           eliminateDuplicates: true,
                           destinationFolder: ExtractDestinationFolder(isEnabled: splitDestination, name: splitName),
                           showPassword: false,
                           moveArchiveToTrashAfterExtraction: false,
                           inheritDownloadedFileQuarantine: false,
                           revealAfterExtractInFileManager: false)
    }

    private func directoryExists(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
