import AppKit
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class FileManagerPaneCoordinatorHostTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try skipIfAffectedByIsolatedDeinitTaskLocalRuntimeBug()
    }

    func testDirectoryPresentationSortsRowsAndRestoresRevealedSelection() async throws {
        let directory = try makeTemporaryDirectory(named: "host-directory")
        let alpha = directory.appendingPathComponent("alpha.txt")
        try "alpha".write(to: alpha, atomically: true, encoding: .utf8)
        try "beta".write(to: directory.appendingPathComponent("beta.txt"), atomically: true, encoding: .utf8)
        let pane = FileManagerPaneController()
        let view = try XCTUnwrap(pane.view as? FileManagerPaneView)
        sortByDescendingNameWithoutSaving(view.tableView)
        view.pathField.stringValue = "stale"
        view.statusView.clear()

        XCTAssertTrue(pane.loadDirectory(directory))

        XCTAssertEqual(view.pathField.stringValue, directory.standardizedFileURL.path)
        XCTAssertEqual(displayedNames(in: pane, tableView: view.tableView), ["beta.txt", "alpha.txt"])
        XCTAssertFalse(view.statusView.summaryLabel.stringValue.isEmpty)
        let unselectedSummary = view.statusView.summaryLabel.stringValue

        let revealed = await pane.revealFileSystemItemURLs([alpha])
        XCTAssertTrue(revealed)
        await waitForSelection(of: alpha, in: pane)

        XCTAssertEqual(pane.selectedFileURLs().map(\.standardizedFileURL.path), [alpha.standardizedFileURL.path])
        XCTAssertEqual(view.tableView.selectedRow, 1 + (pane.showsParentRow ? 1 : 0))
        XCTAssertEqual(displayedNames(in: pane, tableView: view.tableView), ["beta.txt", "alpha.txt"])
        XCTAssertNotEqual(view.statusView.summaryLabel.stringValue, unselectedSummary)
    }

    func testArchivePresentationNavigatesAndReturnsToHostDirectory() async throws {
        let directory = try makeTemporaryDirectory(named: "host-archive")
        let folder = directory.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for name in ["alpha.txt", "beta.txt"] {
            try name.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let archiveURL = directory.appendingPathComponent("sample.7z")
        try createArchive(at: archiveURL, from: [folder])
        let pane = FileManagerPaneController()
        let view = try XCTUnwrap(pane.view as? FileManagerPaneView)
        XCTAssertTrue(pane.loadDirectory(directory))
        let fileSystemColumns = view.tableView.tableColumns.map(\.identifier)
        let result = try await openArchive(archiveURL, in: pane)

        if case .opened = result {
            XCTAssertEqual(view.pathField.stringValue, archiveURL.path)
            XCTAssertEqual(displayedNames(in: pane, tableView: view.tableView), ["folder"])
            if let level = pane.currentArchiveLevel {
                let columns = FileManagerColumn.archiveColumns(entryProperties: level.entryProperties)
                let folderTypeID = FileManagerViewPreferences.archiveListViewFolderTypeID(formatName: level.archive.formatName)
                let expectedColumns = FileManagerViewPreferences.resolvedListViewColumns(
                    columns,
                    using: FileManagerViewPreferences.listViewInfo(forFolderTypeID: folderTypeID),
                ).map { NSUserInterfaceItemIdentifier($0.column.id.rawValue) }
                XCTAssertEqual(view.tableView.tableColumns.map(\.identifier), expectedColumns)
                try checkCommandsWhileArchiveIsBusy(in: pane, table: view.tableView, gate: level.operationGate)
            } else {
                XCTFail("Opening an archive must install its current level")
            }
            sortByDescendingNameWithoutSaving(view.tableView)
            view.statusView.clear()

            pane.navigateArchiveSubdir("folder")

            XCTAssertEqual(view.pathField.stringValue, archiveURL.path + "/folder")
            XCTAssertEqual(displayedNames(in: pane, tableView: view.tableView), ["beta.txt", "alpha.txt"])
            XCTAssertFalse(view.statusView.summaryLabel.stringValue.isEmpty)

            let revealed = await pane.revealFileSystemItemURLs([archiveURL])
            XCTAssertTrue(revealed)
            await waitForSelection(of: archiveURL, in: pane)

            XCTAssertFalse(pane.isInsideArchive)
            XCTAssertEqual(view.pathField.stringValue, directory.standardizedFileURL.path)
            XCTAssertEqual(view.tableView.tableColumns.map(\.identifier), fileSystemColumns)
            XCTAssertEqual(Set(displayedNames(in: pane, tableView: view.tableView)), ["folder", "sample.7z"])
            XCTAssertEqual(pane.selectedFileURLs().map(\.standardizedFileURL.path), [archiveURL.standardizedFileURL.path])
        } else {
            XCTFail("Expected the real archive to open in the pane")
        }
        let didClose = await pane.closeAllArchives(showError: false)
        XCTAssertTrue(didClose)
    }

    func testSelectedSubdirectoryExtractionSuggestsTheLeafAndWritesOnlyCurrentPaths() async throws {
        let root = try makeTemporaryDirectory(named: "selected-subdirectory")
        let files = ["parent/docs/payload.txt", "parent/docs/unselected.txt", "elsewhere.txt"]
        try FileManager.default.createDirectory(at: root.appending(path: "parent/docs"), withIntermediateDirectories: true)
        for path in files { try Data(path.utf8).write(to: root.appending(path: path)) }
        let archive = root.appending(component: "documents.zip")
        try createZipFixture(at: archive, currentDirectory: root, entryPaths: files)
        let pane = FileManagerPaneController()
        let view = try XCTUnwrap(pane.view as? FileManagerPaneView)
        guard case .opened = try await openArchive(archive, in: pane) else { return XCTFail("Expected a ZIP") }
        pane.navigateArchiveSubdir("parent/docs")
        let names = displayedNames(in: pane, tableView: view.tableView)
        XCTAssertEqual(Set(names), ["payload.txt", "unselected.txt"])
        let row = try XCTUnwrap(names.firstIndex(of: "payload.txt")) + (pane.showsParentRow ? 1 : 0)
        view.tableView.selectRowIndexes([row], byExtendingSelection: false)
        let input = try XCTUnwrap(pane.archiveOperationInput(for: .extract))
        XCTAssertEqual(input.suggestedExtractFolderName, "docs")
        XCTAssertEqual(input.items.map(\.name), ["payload.txt"])
        XCTAssertEqual(input.sourceInfo.location, archive.path + "/parent/docs")
        let destination = root.appending(path: "output/docs", directoryHint: .isDirectory)
        do {
            let prepared = try pane.prepareExtraction(of: input, to: destination)
            XCTAssertEqual(prepared.settings.pathMode, .currentPaths)
            try prepared.perform(session: SZOperationSession())
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["payload.txt"])
        XCTAssertEqual(try Data(contentsOf: destination.appending(component: "payload.txt")), Data(files[0].utf8))
        let closed = await pane.closeAllArchives(showError: false)
        XCTAssertTrue(closed)
    }

    func testCancelledSecondEntryKeepsFirstOutputAndRefreshesOnlyMatchingDirectories() async throws {
        let source = try makeTemporaryDirectory(named: "partial-source")
        let folder = try makeTemporaryDirectory(named: "partial-destination")
        let names = ["a.txt", "b.txt"]
        for name in names { try Data(name.utf8).write(to: source.appending(component: name)) }
        let archiveURL = folder.appending(component: "partial.zip")
        try createZipFixture(at: archiveURL, currentDirectory: source, entryPaths: names)
        let first = folder.appending(component: names[0])
        let second = folder.appending(component: names[1])
        try Data("old".utf8).write(to: second)
        let left = FileManagerPaneController()
        let right = FileManagerPaneController()
        let leftTable = try XCTUnwrap((left.view as? FileManagerPaneView)?.tableView)
        let rightTable = try XCTUnwrap((right.view as? FileManagerPaneView)?.tableView)
        XCTAssertTrue(left.loadDirectory(folder))
        XCTAssertTrue(right.loadDirectory(folder))
        let rows = leftTable.numberOfRows
        let archive = SZArchive()
        try archive.open(atPath: archiveURL.path, session: nil)
        defer { archive.close() }
        let settings = SZExtractionSettings()
        settings.overwriteMode = .ask
        let session = SZOperationSession()
        var requests = 0
        session.choiceRequestHandler = { request in
            requests += 1
            XCTAssertEqual(request.cancelButtonIndex, 5)
            XCTAssertEqual(try? Data(contentsOf: first), Data(names[0].utf8))
            return request.cancelButtonIndex
        }
        XCTAssertThrowsError(try FileManagerArchiveExtraction.performFullArchiveExtraction(archive, to: folder,
                                                                                           settings: settings, session: session))
        {
            XCTAssertTrue(szIsUserCancellation($0))
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(try Data(contentsOf: first), Data(names[0].utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("old".utf8))
        let routing = FileManagerPaneRoutingContext(leftPane: left, rightPane: right, isDualPane: true,
                                                    trackedActivePane: right, firstResponderView: nil)
        routing.refreshPaneDisplayingDirectory(folder)
        let refresh = NSPredicate(format: "numberOfRows == %ld", rows + 1)
        await fulfillment(of: [leftTable, rightTable].map { XCTNSPredicateExpectation(predicate: refresh, object: $0) }, timeout: 5)
        for (pane, table) in [(left, leftTable), (right, rightTable)] {
            XCTAssertEqual(Set(displayedNames(in: pane, tableView: table)), ["a.txt", "b.txt", "partial.zip"])
        }
        XCTAssertTrue(right.loadDirectory(source))
        try Data().write(to: source.appending(component: "not-refreshed"))
        try Data().write(to: folder.appending(component: "refreshed"))
        routing.refreshPaneDisplayingDirectory(folder)
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "numberOfRows == %ld", rows + 2), object: leftTable)
        await fulfillment(of: [updated], timeout: 5)
        XCTAssertEqual(Set(displayedNames(in: right, tableView: rightTable)), Set(names))
    }

    func testExtractHereRefreshesTheHostFolderAndPreservesBothSelections() async throws {
        let source = try makeArchive(named: "extract-here")
        let folder = try makeTemporaryDirectory(named: "extract-here-host")
        let archive = folder.appending(component: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: archive)
        let pane = FileManagerPaneController()
        let other = FileManagerPaneController()
        let window = NSWindow(contentViewController: pane)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        defer { window.close() }
        window.orderFront(nil)
        let view = try XCTUnwrap(pane.view as? FileManagerPaneView)
        let table = try XCTUnwrap((other.view as? FileManagerPaneView)?.tableView)
        XCTAssertTrue(other.loadDirectory(folder))
        table.selectRowIndexes([other.showsParentRow ? 1 : 0], byExtendingSelection: false)
        let initialRows = table.numberOfRows
        guard case .opened = try await openArchive(archive, in: pane) else {
            return XCTFail("Expected the archive to open in the source pane")
        }
        view.tableView.selectRowIndexes([pane.showsParentRow ? 1 : 0], byExtendingSelection: false)
        let routing = FileManagerPaneRoutingContext(leftPane: pane, rightPane: other, isDualPane: true,
                                                    trackedActivePane: pane, firstResponderView: nil)
        FileManagerPaneMutationCommandSupport.extractHere(in: pane, refreshPaneDisplayingDirectory: routing.refreshPaneDisplayingDirectory)
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "numberOfRows == %ld", initialRows + 1), object: table)
        await fulfillment(of: [updated], timeout: 5)
        XCTAssertEqual(Set(displayedNames(in: other, tableView: table)), [archive.lastPathComponent, "payload.txt"])
        XCTAssertEqual(other.selectedFileURLs(), [archive.standardizedFileURL])
        XCTAssertEqual(view.pathField.stringValue, archive.path)
        XCTAssertEqual(pane.selectedArchiveItems().map(\.name), ["payload.txt"])
        XCTAssertNil(window.attachedSheet)
        let closed = await pane.closeAllArchives(showError: false)
        XCTAssertTrue(closed)
        XCTAssertEqual(try String(contentsOf: folder.appending(component: "payload.txt"), encoding: .utf8), "payload")
    }

    func testFailedExtractHereRefreshesTheOriginalDestinationBeforeShowingTheError() async throws {
        let folder = try makeTemporaryDirectory(named: "extract-here-failed")
        let other = try makeTemporaryDirectory(named: "extract-here-moved-away")
        let archive = folder.appending(component: "invalid.7z")
        try Data("not an archive".utf8).write(to: archive)
        let pane = FileManagerPaneController()
        let window = NSWindow(contentViewController: pane)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        defer { window.close() }
        window.orderFront(nil)
        let table = try XCTUnwrap((pane.view as? FileManagerPaneView)?.tableView)
        XCTAssertTrue(pane.loadDirectory(folder))
        table.selectRowIndexes([pane.showsParentRow ? 1 : 0], byExtendingSelection: false)
        let refreshed = expectation(description: "Refresh the captured destination after failure")
        FileManagerPaneMutationCommandSupport.extractHere(in: pane) { url in
            XCTAssertEqual(url, folder.standardizedFileURL)
            XCTAssertNil(window.attachedSheet)
            refreshed.fulfill()
        }
        // Navigate before the asynchronous command runs; do not refresh the new location.
        XCTAssertTrue(pane.loadDirectory(other))
        await fulfillment(of: [refreshed], timeout: 5)
        let error = try XCTUnwrap(window.attachedSheet?.windowController as? SZModalDialogController)
        error.cancelModalPresentation()
        XCTAssertEqual(pane.currentDirectoryURL, other.standardizedFileURL)
    }

    private func openArchive(_ archiveURL: URL, in pane: FileManagerPaneController) async throws -> FileManagerArchiveOpenResult {
        let openGeneration = try XCTUnwrap(pane.beginArchiveOpen())
        let prepared = FileManagerArchiveOpenService.prepareArchiveOpen(
            url: archiveURL,
            hostDirectory: archiveURL.deletingLastPathComponent(),
            temporaryDirectory: nil,
            displayPathPrefix: archiveURL.path,
            nestedWriteBackInfo: nil,
            openMode: .defaultBehavior,
            session: SZOperationSession(),
        )
        return await pane.finishArchiveOpen(prepared,
                                            temporaryDirectory: nil,
                                            preserveTemporaryDirectoryOnUnsupported: false,
                                            replaceCurrentState: false,
                                            showError: false,
                                            expectedOpenGeneration: openGeneration)
    }

    private func checkCommandsWhileArchiveIsBusy(in pane: FileManagerPaneController, table: NSTableView,
                                                 gate: FileManagerArchiveOperationGate) throws
    {
        table.deselectAll(nil)
        XCTAssertTrue(pane.snapshot.capabilities.canExtractSelectionOrArchive)
        XCTAssertFalse(pane.snapshot.capabilities.canCopySelection)
        table.selectRowIndexes([pane.showsParentRow ? 1 : 0], byExtendingSelection: false)
        func checkCommands(enabled: Bool) {
            let snapshot = pane.snapshot
            let commands = snapshot.capabilities
            XCTAssertEqual(commands.canExtractSelectionOrArchive, enabled)
            XCTAssertEqual(commands.canCopySelection, enabled)
            XCTAssertEqual(commands.canTestArchiveSelection, enabled)
            XCTAssertEqual(commands.canRenameSelection, enabled)
            XCTAssertEqual(commands.canDeleteSelection, enabled)
            XCTAssertEqual(commands.canCreateFolderHere, enabled)
            XCTAssertEqual(commands.canAddSelectedItemsToArchive, enabled)
            XCTAssertEqual(snapshot.acceptsFilePaste, enabled)
            XCTAssertEqual(snapshot.currentArchiveDestinationDisplayPath != nil, enabled)
            XCTAssertTrue(commands.canShowSelectedItemProperties)
        }
        checkCommands(enabled: true)
        try withExtendedLifetime(XCTUnwrap(gate.acquireLease())) {
            checkCommands(enabled: false)
        }
        checkCommands(enabled: true)
        gate.beginClosing()
        checkCommands(enabled: false)
        gate.cancelClosing()
        checkCommands(enabled: true)
    }

    private func sortByDescendingNameWithoutSaving(_ tableView: NSTableView) {
        let delegate = tableView.delegate
        tableView.delegate = nil
        tableView.sortDescriptors = [NSSortDescriptor(key: "name", ascending: false,
                                                      selector: #selector(NSString.localizedStandardCompare(_:)))]
        tableView.delegate = delegate
    }

    private func displayedNames(in pane: FileManagerPaneController, tableView: NSTableView) -> [String] {
        (0 ..< tableView.numberOfRows).compactMap { row in
            switch pane.paneItem(at: row) {
            case let .filesystem(item): item.name
            case let .archive(item): item.name
            case .parent, nil: nil
            }
        }
    }

    private func waitForSelection(of url: URL, in pane: FileManagerPaneController) async {
        for _ in 0 ..< 200 {
            if pane.selectedFileURLs().map(\.standardizedFileURL.path) == [url.standardizedFileURL.path] {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
