import Foundation
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

final class FileManagerPaneSnapshotTests: XCTestCase {
    func testOpenAcceptsAnyVisibleSelectionIncludingParentAndSelectAll() {
        let items = ["a", "b", "c"].map {
            FileSystemItem(url: URL(filePath: "/tmp/\($0)", directoryHint: .notDirectory), resourceValues: nil)
        }
        let table = FileManagerPaneTableModel(fileSystemItems: items, showsParentRow: true)
        let commandState = FileManagerPaneCommandState(
            isInsideArchive: false,
            supportsInPlaceArchiveMutation: false,
            canStartArchiveOperation: false,
            canGoUp: true,
            canSelectVisibleItems: true,
            canDeselectSelection: true,
            canShowFoldersHistory: false,
        )
        let cases: [(rows: IndexSet, count: Int, singleName: String?, canOpen: Bool)] = [
            ([2], 1, "b", true),
            ([1, 3], 2, nil, true),
            ([0], 0, nil, true),
            ([0, 2], 1, "b", true),
            (IndexSet(integersIn: 1 ..< table.rowCount), 3, nil, true),
            (IndexSet(integersIn: 0 ..< table.rowCount), 3, nil, true),
            ([], 0, nil, false),
            ([table.rowCount], 0, nil, false),
        ]
        for (rows, count, singleName, canOpen) in cases {
            let selection = FileManagerPaneSelectionState(tableModel: table, selectedRowIndexes: rows)
            let capabilities = FileManagerPaneCapabilities(selection: selection, commandState: commandState)
            XCTAssertEqual(capabilities.canOpenSelection, canOpen, "rows: \(rows)")
            XCTAssertEqual(selection.realItemCount, count)
            XCTAssertEqual(selection.singleRealItem?.fileSystemItem?.name, singleName)
            XCTAssertEqual(capabilities.canCopySelection, count > 0)
        }
    }

    func testLargeSelectionCountsOnlyRealVisibleRows() {
        let items = (0 ..< 1000).map { idx in
            FileSystemItem(
                url: URL(filePath: "/tmp/source/file-\(idx).txt", directoryHint: .notDirectory),
                resourceValues: nil,
            )
        }
        let tableModel = FileManagerPaneTableModel(fileSystemItems: items, showsParentRow: true)
        let selection = FileManagerPaneSelectionState(
            tableModel: tableModel,
            selectedRowIndexes: IndexSet(integersIn: 0 ..< 1100),
        )

        XCTAssertTrue(selection.hasSelection)
        XCTAssertEqual(selection.realItemCount, 1000)
        XCTAssertEqual(selection.fileSystemItemCount, 1000)
        XCTAssertNil(selection.singleRealItem)
        XCTAssertNil(selection.archiveCandidateURL)
        let displayed = tableModel.displayedStatusSummary
        XCTAssertEqual(tableModel.selectedStatusSummary(in: selection.selectedRowIndexes, displayed: displayed), displayed)
        XCTAssertEqual(tableModel.selectedStatusSummary(in: [0, 3, 1000, 1001], displayed: displayed)?.fileCount, 2)
        XCTAssertNil(tableModel.selectedStatusSummary(in: [0, 1001], displayed: displayed))
    }

    func testMutationValidationDoesNotProbeNestedArchiveFingerprints() {
        let archive = SZArchive()
        let identity = FileManagerNestedArchiveIdentity.root(topLevelArchiveURL: URL(filePath: "/tmp/source.7z"))
        var probes = 0
        func checkDirty() -> Bool {
            probes += 1
            return true
        }
        let snapshot = FileManagerNestedArchiveOpenSnapshot(archiveIdentifier: ObjectIdentifier(archive),
                                                            identity: identity,
                                                            isDirty: checkDirty())
        XCTAssertTrue(FileManagerNestedArchiveConflictDetector.hasConflictingOpenInstance(for: identity, in: [snapshot]))
        XCTAssertEqual(probes, 0)
        XCTAssertTrue(FileManagerNestedArchiveConflictDetector.hasDirtyOpenInstance(for: identity, in: [snapshot]))
        XCTAssertEqual(probes, 1)
    }
}
