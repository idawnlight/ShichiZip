#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif
import XCTest

final class FileManagerArchiveExtractionTests: XCTestCase {
    func testOpenArchiveInputKeepsPromptRowsAndRejectsAReopenedArchive() async throws {
        let root = try makeTemporaryDirectory(named: "captured-selection")
        let sources = [root.appending(component: "a.txt"), root.appending(component: "b.txt")]
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let archiveURL = root.appending(component: "captured.7z")
        try createArchive(at: archiveURL, from: sources)
        let archive = SZArchive()
        try archive.open(atPath: archiveURL.path, session: SZOperationSession())
        defer { archive.close() }
        let entries = try await FileManagerArchiveListing.itemsAsync(from: archive,
                                                                     session: SZOperationSession(),
                                                                     reopenBeforeListing: false)
        let level = FileManagerArchiveLevel(
            filesystemDirectory: root,
            archivePath: archiveURL.path,
            displayPathPrefix: archiveURL.path,
            archive: archive,
            operationGate: FileManagerArchiveOperationGate(),
            allEntries: entries,
            entryProperties: [],
            currentSubdir: "",
            temporaryDirectory: nil,
            nestedIdentity: nil,
            nestedWriteBackInfo: nil,
        )
        let table = FileManagerPaneTableModel(archiveItems: entries, showsParentRow: true)
        let selection = FileManagerPaneSelectionState(tableModel: table, selectedRowIndexes: [1])
        let input = try XCTUnwrap(FileManagerArchiveOperationInput(level: level, selection: selection, action: .copy))
        XCTAssertEqual(input.items.map(\.name), entries.prefix(1).map(\.name))
        XCTAssertEqual(input.sourceInfo.previewItems, input.items.map(\.name))
        XCTAssertEqual(input.baseDirectoryURL, archiveURL.deletingLastPathComponent())
        XCTAssertNil(input.suggestedExtractFolderName)
        XCTAssertNoThrow(try input.validate(against: level))
        XCTAssertThrowsError(try input.validate(against: nil))
        XCTAssertThrowsError(try input.validate(against: level.replacingCurrentSubdir("other")))
        let noSelection = FileManagerPaneSelectionState(tableModel: table, selectedRowIndexes: [])
        XCTAssertNil(FileManagerArchiveOperationInput(level: level, selection: noSelection, action: .copy))
        let extract = try XCTUnwrap(FileManagerArchiveOperationInput(level: level, selection: noSelection, action: .extract))
        XCTAssertEqual(extract.items.map(\.index), entries.map(\.index))
        XCTAssertEqual(input.items.count, 1)
        XCTAssertEqual(extract.suggestedExtractFolderName, archiveURL.deletingPathExtension().lastPathComponent)
        let parentOnly = FileManagerPaneSelectionState(tableModel: table, selectedRowIndexes: [0])
        XCTAssertTrue(parentOnly.hasArchiveItemsForSelectionOrDisplayed)
        XCTAssertEqual(parentOnly.archiveItemsForSelectionOrDisplayedItems.map(\.index), entries.map(\.index))
        let stale = FileManagerPaneSelectionState(tableModel: table, selectedRowIndexes: [table.rowCount])
        XCTAssertFalse(stale.hasArchiveItemsForSelectionOrDisplayed)
        XCTAssertNil(FileManagerArchiveOperationInput(level: level, selection: stale, action: .extract))

        func capabilities() -> FileManagerPaneCapabilities {
            let state = FileManagerPaneCommandState(isInsideArchive: true, supportsInPlaceArchiveMutation: false,
                                                    canStartArchiveOperation: level.operationGate.canStartOperation,
                                                    canGoUp: true, canSelectVisibleItems: true, canDeselectSelection: true,
                                                    canShowFoldersHistory: false)
            return FileManagerPaneCapabilities(selection: selection, commandState: state)
        }
        XCTAssertTrue(capabilities().canCopySelection)
        XCTAssertTrue(capabilities().canExtractSelectionOrArchive)
        XCTAssertTrue(capabilities().canTestArchiveSelection)
        try withExtendedLifetime(XCTUnwrap(level.operationGate.acquireLease())) {
            XCTAssertFalse(capabilities().canCopySelection)
            XCTAssertFalse(capabilities().canExtractSelectionOrArchive)
            XCTAssertFalse(capabilities().canTestArchiveSelection)
            XCTAssertNil(FileManagerArchiveOperationInput(level: level, selection: selection, action: .copy))
            XCTAssertThrowsError(try extract.validate(against: level))
        }
        level.operationGate.beginClosing()
        XCTAssertNil(FileManagerArchiveOperationInput(level: level, selection: selection, action: .extract))
        XCTAssertThrowsError(try input.validate(against: level))
        level.operationGate.cancelClosing()
        XCTAssertNoThrow(try input.validate(against: level))

        archive.close()
        try archive.open(atPath: archiveURL.path, session: SZOperationSession())
        XCTAssertThrowsError(try input.validate(against: level))
        XCTAssertThrowsError(try extract.validate(against: level))
    }

    func testEntryIndicesExpandDirectorySelections() {
        let directory = makeArchiveItem(index: 1,
                                        path: "payload/",
                                        isDirectory: true)
        let child = makeArchiveItem(index: 2,
                                    path: "payload/file.txt")
        let nestedChild = makeArchiveItem(index: 3,
                                          path: "payload/nested/file.txt")
        let sibling = makeArchiveItem(index: 4,
                                      path: "other.txt")

        let indices = FileManagerArchiveExtraction.entryIndices(for: [directory],
                                                                allEntries: [directory, child, nestedChild, sibling])

        XCTAssertEqual(indices.map(\.intValue), [1, 2, 3])
    }

    func testEntryIndicesExpandSyntheticDirectorySelections() {
        let syntheticDirectory = makeArchiveItem(index: -1,
                                                 path: "payload/nested",
                                                 isDirectory: true)
        let nestedChild = makeArchiveItem(index: 3,
                                          path: "payload/nested/file.txt")
        let sibling = makeArchiveItem(index: 4,
                                      path: "payload/other.txt")

        let entries = [nestedChild, sibling]
        let indices = FileManagerArchiveExtraction.entryIndices(for: [syntheticDirectory],
                                                                allEntries: entries,
                                                                hierarchy: ArchiveHierarchy(entries: entries))

        XCTAssertEqual(indices.map(\.intValue), [3])
    }

    func testEntryIndicesUseArchiveHierarchyComponentIdentity() {
        let composedDirectoryName = "caf\u{00E9}"
        let decomposedDirectoryName = "cafe\u{0301}"
        let syntheticDirectory = makeArchiveItem(index: -1,
                                                 path: composedDirectoryName,
                                                 isDirectory: true)
        let selectedChild = makeArchiveItem(index: 3,
                                            path: "\(composedDirectoryName)/selected.txt")
        let canonicallyEquivalentSibling = makeArchiveItem(
            index: 4,
            path: "\(decomposedDirectoryName)/sibling.txt",
        )
        XCTAssertNotEqual(
            SZArchive.fileNameComparisonKey(forArchivePathComponent: composedDirectoryName),
            SZArchive.fileNameComparisonKey(forArchivePathComponent: decomposedDirectoryName),
        )

        let indices = FileManagerArchiveExtraction.entryIndices(
            for: [syntheticDirectory],
            allEntries: [selectedChild, canonicallyEquivalentSibling],
        )

        XCTAssertEqual(indices.map(\.intValue), [3])
    }

    func testPathPrefixUsesCurrentSubdirAndDuplicateRoot() {
        let context = makeContext(currentSubdir: "root")
        let destinationURL = URL(fileURLWithPath: "/tmp/Payload", isDirectory: true)
        let items = [makeArchiveItem(index: 1,
                                     path: "root/Payload/file.txt")]

        XCTAssertEqual(FileManagerArchiveExtraction.pathPrefixToStrip(for: items,
                                                                      context: context,
                                                                      destinationURL: destinationURL,
                                                                      pathMode: .currentPaths,
                                                                      eliminateDuplicates: false),
                       "root")
        XCTAssertEqual(FileManagerArchiveExtraction.pathPrefixToStrip(for: items,
                                                                      context: context,
                                                                      destinationURL: destinationURL,
                                                                      pathMode: .currentPaths,
                                                                      eliminateDuplicates: true),
                       "root/Payload")
    }

    func testPrepareBuildsPreparedExtractionSettings() throws {
        let item = makeArchiveItem(index: 7,
                                   path: "root/Payload/file.txt")
        let context = makeContext(allEntries: [item],
                                  currentSubdir: "root",
                                  quarantineSourceArchivePath: "/tmp/source.7z")
        let destinationURL = URL(fileURLWithPath: "/tmp/Payload", isDirectory: true)

        let prepared = try XCTUnwrap(FileManagerArchiveExtraction.prepare(items: [item],
                                                                          context: context,
                                                                          destinationURL: destinationURL,
                                                                          overwriteMode: .ask,
                                                                          pathMode: .currentPaths,
                                                                          password: "secret",
                                                                          preserveNtSecurityInfo: true,
                                                                          eliminateDuplicates: true,
                                                                          inheritDownloadedFileQuarantine: true))

        XCTAssertEqual(prepared.entryIndices.map(\.intValue), [7])
        XCTAssertEqual(prepared.destinationURL.path, destinationURL.path)
        XCTAssertEqual(prepared.settings.pathPrefixToStrip, "root/Payload")
        XCTAssertEqual(prepared.settings.sourceArchivePathForQuarantine, "/tmp/source.7z")
        XCTAssertEqual(prepared.settings.password, "secret")
        XCTAssertTrue(prepared.settings.preserveNtSecurityInfo)
    }

    func testPreparedExtractionReportsAutoRenamedFilesInsteadOfExistingFiles() throws {
        for overwriteMode in [SZOverwriteMode.ask, .rename] {
            let prepared = try makePreparedExtraction(names: ["report.txt"],
                                                      overwriteMode: overwriteMode)
            let existingURL = prepared.destinationURL.appendingPathComponent("report.txt")
            try Data("existing".utf8).write(to: existingURL)
            let session = SZOperationSession()
            var askedToOverwrite = false
            session.choiceRequestHandler = { _ in
                askedToOverwrite = true
                return 4
            }

            let outputs = try prepared.perform(session: session, collectOutputURLs: true)

            XCTAssertEqual(outputs.count, 1)
            let extractedURL = try XCTUnwrap(outputs.first)
            XCTAssertNotEqual(extractedURL.path, existingURL.path)
            XCTAssertEqual(try Data(contentsOf: extractedURL), Data("report.txt".utf8))
            XCTAssertEqual(try Data(contentsOf: existingURL), Data("existing".utf8))
            XCTAssertEqual(askedToOverwrite, overwriteMode == .ask)
            XCTAssertEqual(FileOperationTransferReveal.itemURLs(for: outputs, in: prepared.destinationURL).map(\.path),
                           [extractedURL.path])
        }
    }

    func testPreparedExtractionReportsEveryOutputBeyondTheDialogPreviewLimit() throws {
        let names = (1 ... 8).map { "item-\($0).txt" }
        let prepared = try makePreparedExtraction(names: names)

        let outputs = try prepared.perform(session: nil, collectOutputURLs: true)
        let revealedItems = FileOperationTransferReveal.itemURLs(for: outputs, in: prepared.destinationURL)

        XCTAssertEqual(outputs.count, names.count)
        XCTAssertEqual(Set(outputs.map(\.lastPathComponent)), Set(names))
        XCTAssertEqual(revealedItems.count, names.count)
        XCTAssertEqual(Set(revealedItems.map(\.lastPathComponent)), Set(names))
    }

    func testPreparedExtractionOmitsSkippedFiles() throws {
        let prepared = try makePreparedExtraction(names: ["existing.txt", "new.txt"],
                                                  overwriteMode: .skip)
        let existingURL = prepared.destinationURL.appendingPathComponent("existing.txt")
        try Data("preserved".utf8).write(to: existingURL)

        let outputs = try prepared.perform(session: nil, collectOutputURLs: true)

        XCTAssertEqual(outputs.map(\.lastPathComponent), ["new.txt"])
        XCTAssertEqual(try Data(contentsOf: existingURL), Data("preserved".utf8))
    }

    func testPreparedExtractionHasNothingToRevealWhenEveryFileIsSkipped() throws {
        let prepared = try makePreparedExtraction(names: ["existing.txt"],
                                                  overwriteMode: .skip)
        try Data("preserved".utf8).write(to: prepared.destinationURL.appendingPathComponent("existing.txt"))

        let outputs = try prepared.perform(session: nil, collectOutputURLs: true)

        XCTAssertTrue(outputs.isEmpty)
        XCTAssertTrue(FileOperationTransferReveal.itemURLs(for: outputs, in: prepared.destinationURL).isEmpty)
    }

    func testPreparedExtractionReturnsPublishedRatherThanStagingURLs() throws {
        let names = ["first.txt", "second.txt"]
        let prepared = try makePreparedExtraction(names: names, destinationExists: false)

        let outputs = try prepared.perform(session: nil, collectOutputURLs: true)

        XCTAssertEqual(Set(outputs.map(\.path)),
                       Set(names.map { prepared.destinationURL.appendingPathComponent($0).path }))
        for output in outputs {
            XCTAssertEqual(try Data(contentsOf: output), Data(output.lastPathComponent.utf8))
        }
        let remainingItems = try FileManager.default.contentsOfDirectory(atPath: prepared.destinationURL.deletingLastPathComponent().path)
        XCTAssertFalse(remainingItems.contains { $0.hasPrefix(FileManagerTemporaryDirectorySupport.extractionSidecarPrefix) })
    }

    func testPreparedExtractionCanSkipOutputCollection() throws {
        let prepared = try makePreparedExtraction(names: ["payload.txt"], destinationExists: false)

        let outputs = try prepared.perform(session: nil, collectOutputURLs: false)

        XCTAssertTrue(outputs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: prepared.destinationURL.appendingPathComponent("payload.txt")),
                       Data("payload.txt".utf8))
    }

    func testPreparedExtractionReportsEmptyDirectoriesAndSymbolicLinks() throws {
        let root = try makeTemporaryDirectory(named: "extraction-output-links")
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("empty", isDirectory: true),
                                                withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: source.appendingPathComponent("file.txt"))
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path,
                                                   withDestinationPath: "file.txt")
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("dangling").path,
                                                   withDestinationPath: "missing.txt")
        let archiveURL = root.appendingPathComponent("source.zip")
        try createZipFixture(at: archiveURL,
                             currentDirectory: source,
                             entryPaths: ["empty/", "file.txt", "link", "dangling"],
                             preserveSymlinks: true)
        let prepared = try makePreparedExtraction(archiveURL: archiveURL,
                                                  destinationURL: root.appendingPathComponent("Destination", isDirectory: true))

        let outputs = try prepared.perform(session: nil, collectOutputURLs: true)

        XCTAssertEqual(Set(outputs.map(\.lastPathComponent)), ["empty", "file.txt", "link", "dangling"])
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: prepared.destinationURL.appendingPathComponent("link").path),
                       "file.txt")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: prepared.destinationURL.appendingPathComponent("dangling").path),
                       "missing.txt")
        XCTAssertEqual(FileOperationTransferReveal.itemURLs(for: outputs, in: prepared.destinationURL).count, 4)
    }

    func testOutputCollectionPropagatesExtractionFailure() throws {
        let destination = try makeTemporaryDirectory(named: "extraction-output-failure")

        XCTAssertThrowsError(try SZArchive().extractEntriesWithOutputURLs([0],
                                                                          toPath: destination.path,
                                                                          settings: SZExtractionSettings(),
                                                                          session: nil))
    }

    func testMaterializationUsesOffendingPathForInvalidOutputAndFinalPathForMissingOutput() throws {
        let root = try makeTemporaryDirectory(named: "extraction-invalid-output")
        let finalURL = root.appending(component: "output")
        let materialization = try XCTUnwrap(try FileManagerExtractionMaterialization.prepareNewDestination(
            finalURL: finalURL, publishRootIsDirectory: false,
        ))
        let outside = root.appending(component: "outside")
        XCTAssertThrowsError(try materialization.publishedURL(for: outside)) {
            let failure = $0 as NSError
            XCTAssertEqual(failure.domain, NSCocoaErrorDomain)
            XCTAssertEqual(failure.code, NSFileReadCorruptFileError)
            XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, outside.path)
            XCTAssertNil(failure.userInfo[NSLocalizedDescriptionKey])
        }
        XCTAssertThrowsError(try materialization.finish(operationError: nil)) {
            let failure = $0 as NSError
            XCTAssertEqual(failure.domain, NSCocoaErrorDomain)
            XCTAssertEqual(failure.code, NSFileNoSuchFileError)
            XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, finalURL.path)
            XCTAssertNil(failure.userInfo[NSLocalizedDescriptionKey])
        }
    }

    func testMaterializationRecoveryPreservesArchiveIssuesAndUnderlyingError() throws {
        let root = try makeTemporaryDirectory(named: "extraction-recovery")
        let materialization = try XCTUnwrap(try FileManagerExtractionMaterialization.prepareNewDestination(
            finalURL: root.appending(component: "output"), publishRootIsDirectory: false,
        ))
        let partial = materialization.sidecarURL.appending(component: "partial")
        try Data().write(to: partial)
        let cause = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        let issue = SZArchiveUpdateIssue(stage: .extract, path: "partial", errorCode: EIO, message: nil)
        let source = root.appending(component: "source.zip")
        let operation = NSError(domain: SZArchiveErrorDomain, code: SZArchiveError.Code.partialFailure.rawValue, userInfo: [
            NSFilePathErrorKey: source.path,
            NSLocalizedFailureReasonErrorKey: "Unreadable entry.",
            NSLocalizedRecoverySuggestionErrorKey: "Check the source archive.",
            NSUnderlyingErrorKey: cause,
            SZArchiveErrorIssuesKey: [issue],
            SZArchiveErrorTotalIssueCountKey: NSNumber(value: UInt64(1)),
            SZArchiveErrorIssuesTruncatedKey: false,
        ])
        do {
            try materialization.finish(operationError: operation)
            XCTFail("Missing publish root should leave recoverable output")
        } catch {
            let failure = error as NSError
            XCTAssertEqual(failure.domain, operation.domain)
            XCTAssertEqual(failure.code, operation.code)
            XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, source.path)
            XCTAssertEqual(failure.localizedFailureReason, operation.localizedFailureReason)
            XCTAssertEqual(failure.userInfo[NSUnderlyingErrorKey] as? NSError, cause)
            XCTAssertEqual(failure.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue], [issue])
            XCTAssertEqual(failure.userInfo[SZArchiveErrorTotalIssueCountKey] as? UInt64, 1)
            XCTAssertEqual(failure.userInfo[SZArchiveErrorIssuesTruncatedKey] as? Bool, false)
            let location = try recoveredLocation(in: root, containing: "partial")
            XCTAssertEqual(failure.localizedRecoverySuggestion, "Check the source archive.\n\n" + location)
        }
    }

    func testMissingPublishRootReportsFinalPathEvenWhenOtherOutputIsRecoverable() throws {
        let root = try makeTemporaryDirectory(named: "extraction-missing-root")
        let finalURL = root.appending(component: "output")
        let materialization = try XCTUnwrap(try FileManagerExtractionMaterialization.prepareNewDestination(
            finalURL: finalURL, publishRootIsDirectory: false,
        ))
        try Data().write(to: materialization.sidecarURL.appending(component: "partial"))
        do {
            try materialization.finish(operationError: nil)
            XCTFail("The expected output is missing despite the partial data")
        } catch {
            let failure = error as NSError
            XCTAssertEqual(failure.domain, NSCocoaErrorDomain)
            XCTAssertEqual(failure.code, NSFileNoSuchFileError)
            XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, finalURL.path)
            let location = try recoveredLocation(in: root, containing: "partial")
            XCTAssertTrue(try XCTUnwrap(failure.localizedRecoverySuggestion).hasSuffix(location))
        }
    }

    func testMaterializationPublishFailureRetainsRenameErrorAndRecoverableOutput() throws {
        let root = try makeTemporaryDirectory(named: "extraction-publish-error")
        let finalURL = root.appending(component: "output")
        let materialization = try XCTUnwrap(try FileManagerExtractionMaterialization.prepareNewDestination(
            finalURL: finalURL, publishRootIsDirectory: false,
        ))
        try Data().write(to: materialization.publishRootURL)
        try FileManager.default.createDirectory(at: finalURL, withIntermediateDirectories: false)
        let operation = NSError(domain: SZArchiveErrorDomain, code: SZArchiveError.Code.partialFailure.rawValue)
        do {
            try materialization.finish(operationError: operation)
            XCTFail("A file cannot replace a directory")
        } catch {
            let failure = error as NSError
            XCTAssertEqual(failure.domain, NSPOSIXErrorDomain)
            XCTAssertEqual(failure.code, Int(EISDIR))
            XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, finalURL.path)
            XCTAssertEqual(failure.userInfo[NSUnderlyingErrorKey] as? NSError, operation)
            let location = try recoveredLocation(in: root, containing: finalURL.lastPathComponent)
            XCTAssertTrue(try XCTUnwrap(failure.localizedRecoverySuggestion).hasSuffix(location))
        }
    }

    private func recoveredLocation(in root: URL, containing file: String) throws -> String {
        // Preserve the supplied path spelling (e.g. /var rather than /private/var).
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        let recovery = try XCTUnwrap(names.lazy.filter { !$0.hasPrefix(".") }.map { root.appending(component: $0) }
            .first { FileManager.default.fileExists(atPath: $0.appending(component: file).path) })
        let location = SZL10n.string("app.extract.recoveryLocation", recovery.path)
        XCTAssertTrue(location.contains(recovery.path))
        return location
    }

    func testRevealSelectionCollapsesNestedOutputsAndKeepsExternalPaths() {
        let destination = URL(fileURLWithPath: "/tmp/output", isDirectory: true)
        let external = URL(fileURLWithPath: "/tmp/output-other/file.txt")
        let outputs = [
            destination.appendingPathComponent("folder/first.txt"),
            destination.appendingPathComponent("folder/second.txt"),
            destination.appendingPathComponent("file.txt"),
            destination.appendingPathComponent("file.txt"),
            external,
        ]

        XCTAssertEqual(FileOperationTransferReveal.itemURLs(for: outputs, in: destination).map(\.path),
                       [destination.appendingPathComponent("folder").path,
                        destination.appendingPathComponent("file.txt").path,
                        external.path])
    }

    private func makePreparedExtraction(names: [String],
                                        destinationExists: Bool = true,
                                        overwriteMode: SZOverwriteMode = .ask) throws -> FileManagerPreparedExtraction
    {
        let root = try makeTemporaryDirectory(named: "extraction-output-paths")
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let destination = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        if destinationExists {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        }
        let sourceURLs = names.map { source.appendingPathComponent($0) }
        for sourceURL in sourceURLs {
            try Data(sourceURL.lastPathComponent.utf8).write(to: sourceURL)
        }
        let archiveURL = root.appendingPathComponent("source.7z")
        try createArchive(at: archiveURL, from: sourceURLs)
        return try makePreparedExtraction(archiveURL: archiveURL,
                                          destinationURL: destination,
                                          overwriteMode: overwriteMode)
    }

    private func makePreparedExtraction(archiveURL: URL,
                                        destinationURL: URL,
                                        overwriteMode: SZOverwriteMode = .ask) throws -> FileManagerPreparedExtraction
    {
        let archive = SZArchive()
        try archive.open(atPath: archiveURL.path, session: nil)
        addTeardownBlock { archive.close() }
        let entries = try FileManagerArchiveListing.items(from: archive, session: nil)
        let context = FileManagerArchiveExtractionContext(archive: archive,
                                                          allEntries: entries,
                                                          currentSubdir: "",
                                                          quarantineSourceArchivePath: nil)
        return try XCTUnwrap(FileManagerArchiveExtraction.prepare(items: entries,
                                                                  context: context,
                                                                  destinationURL: destinationURL,
                                                                  overwriteMode: overwriteMode,
                                                                  pathMode: .currentPaths,
                                                                  password: nil,
                                                                  preserveNtSecurityInfo: false,
                                                                  eliminateDuplicates: false,
                                                                  inheritDownloadedFileQuarantine: false))
    }

    private func makeContext(allEntries: [ArchiveItem] = [],
                             currentSubdir: String = "",
                             quarantineSourceArchivePath: String? = nil) -> FileManagerArchiveExtractionContext
    {
        FileManagerArchiveExtractionContext(archive: SZArchive(),
                                            allEntries: allEntries,
                                            currentSubdir: currentSubdir,
                                            quarantineSourceArchivePath: quarantineSourceArchivePath)
    }

    private func makeArchiveItem(index: Int,
                                 path: String,
                                 isDirectory: Bool = false) -> ArchiveItem
    {
        ArchiveItem(index: index,
                    path: path,
                    name: path.split(separator: "/").last.map(String.init) ?? path,
                    size: 0,
                    packedSize: 0,
                    modifiedDate: nil,
                    createdDate: nil,
                    accessedDate: nil,
                    crc: 0,
                    isDirectory: isDirectory,
                    isEncrypted: false,
                    isAnti: false,
                    method: "",
                    attributes: 0,
                    position: 0,
                    block: 0,
                    comment: "")
    }
}
