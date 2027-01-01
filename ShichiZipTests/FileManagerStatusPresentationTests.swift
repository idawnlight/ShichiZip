#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif
import AppKit
import XCTest

final class FileManagerStatusPresentationTests: XCTestCase {
    func testFileSystemStatusSeparatesVisibleCountsFromShownFileSize() {
        let displayed = makeSummary(fileCount: 2,
                                    folderCount: 1,
                                    fileSize: 42)

        let content = FileManagerItemPresentation.statusBarContent(
            displayed: displayed,
            selected: nil,
            location: .fileSystem,
        )

        XCTAssertEqual(content.summary,
                       summaryPair(itemCount(2, singular: "app.fileManager.statusFile", plural: "app.fileManager.statusFiles"),
                                   itemCount(1, singular: "app.fileManager.statusFolder", plural: "app.fileManager.statusFolders")))
        XCTAssertEqual(content.detail,
                       SZL10n.string("app.fileManager.statusShownFilesSize", sizeString(42)))
    }

    func testFileSystemStatusOmitsSizeWhenNoFilesAreShown() {
        let content = FileManagerItemPresentation.statusBarContent(
            displayed: makeSummary(folderCount: 2),
            selected: nil,
            location: .fileSystem,
        )

        XCTAssertNil(content.detail)
    }

    func testArchiveStatusUsesWholeArchiveUncompressedSize() {
        let content = FileManagerItemPresentation.statusBarContent(
            displayed: makeSummary(fileCount: 1,
                                   folderCount: 2,
                                   fileSize: 10),
            selected: nil,
            location: .archive(uncompressedSize: 1024),
        )

        XCTAssertEqual(content.detail,
                       SZL10n.string("app.fileManager.statusArchiveUncompressedSize",
                                     sizeString(1024)))
        XCTAssertFalse(content.detail?.contains(sizeString(10)) == true)
    }

    func testSelectionReplacesContainerMetricAndBindsSizeToFiles() {
        let displayed = makeSummary(fileCount: 4,
                                    folderCount: 2,
                                    fileSize: 1000)
        let selected = makeSummary(fileCount: 2,
                                   folderCount: 1,
                                   fileSize: 42)

        let content = FileManagerItemPresentation.statusBarContent(
            displayed: displayed,
            selected: selected,
            location: .archive(uncompressedSize: 9999),
        )

        XCTAssertEqual(content.summary,
                       SZL10n.string("app.fileManager.statusSelection", 3, 6))
        XCTAssertEqual(content.detail,
                       summaryPair(itemCount(2,
                                             singular: "app.fileManager.statusFile",
                                             plural: "app.fileManager.statusFiles",
                                             size: 42),
                                   itemCount(1,
                                             singular: "app.fileManager.statusFolder",
                                             plural: "app.fileManager.statusFolders")))
        XCTAssertFalse(content.detail?.contains(sizeString(9999)) == true)
    }

    func testFolderOnlySelectionDoesNotReportFolderContents() {
        let content = FileManagerItemPresentation.statusBarContent(
            displayed: makeSummary(folderCount: 3),
            selected: makeSummary(folderCount: 1, folderSize: 500),
            location: .fileSystem,
        )

        XCTAssertEqual(content.detail,
                       itemCount(1,
                                 singular: "app.fileManager.statusFolder",
                                 plural: "app.fileManager.statusFolders"))
        XCTAssertFalse(content.detail?.contains(sizeString(500)) == true)
    }

    func testArchiveSummaryIgnoresAntiItemSize() {
        let summary = FileManagerItemPresentation.summary(for: [
            makeArchiveItem(path: "visible.txt", size: 4),
            makeArchiveItem(path: "removed.txt", size: 100, isAnti: true),
        ])

        XCTAssertEqual(summary.fileCount, 2)
        XCTAssertEqual(summary.fileSize, 4)
    }

    func testArchiveItemDetailsExposeConsistentItemTitleLocationSubtitleAndMonospacedTechnicalFields() {
        let item = ArchiveItem(index: 0,
                               path: "docs/manual.pdf",
                               name: "manual.pdf",
                               size: 4096,
                               packedSize: 2048,
                               modifiedDate: nil,
                               createdDate: nil,
                               accessedDate: nil,
                               crc: 0xDEAD_BEEF,
                               isDirectory: false,
                               isEncrypted: false,
                               isAnti: false,
                               method: "LZMA2",
                               attributes: 0,
                               position: 0,
                               block: 0,
                               comment: "",
                               propertyValues: [
                                   FileManagerColumnID.name.rawValue: "manual.pdf",
                                   FileManagerColumnID.size.rawValue: "4 KB",
                                   FileManagerColumnID.crc.rawValue: "DEADBEEF",
                               ],
                               reference: nil)
        let properties = [
            FileManagerArchiveEntryProperty(id: .name, titleKey: "column.name", title: "Name", valueType: 8),
            FileManagerArchiveEntryProperty(id: .size, titleKey: "column.size", title: "Size", valueType: 21),
            FileManagerArchiveEntryProperty(id: .crc, titleKey: "column.crc", title: "CRC", valueType: 19),
        ]

        let level = FileManagerArchiveLevel(filesystemDirectory: URL(filePath: "/tmp", directoryHint: .isDirectory),
                                            archivePath: "/tmp/bundle.7z",
                                            displayPathPrefix: "/tmp/bundle.7z",
                                            archive: SZArchive(),
                                            operationGate: FileManagerArchiveOperationGate(),
                                            allEntries: [item],
                                            entryProperties: properties,
                                            currentSubdir: "docs",
                                            temporaryDirectory: nil,
                                            nestedIdentity: nil,
                                            nestedWriteBackInfo: nil)
        let details = FileManagerItemPresentation.details(for: item,
                                                          entryProperties: properties,
                                                          locationPath: level.sourceTreeLocationDisplayPath)
        XCTAssertEqual(details.title, "manual.pdf")
        XCTAssertEqual(details.subtitle, "/tmp/bundle.7z/docs")
        XCTAssertEqual(details.fields.map(\.isMonospaced), [false, false, true])
        XCTAssertTrue(details.details.contains("DEADBEEF"))
    }

    func testArchiveSummaryOmitsUnknownSizeWithoutHidingKnownZero() {
        let unknown = makeArchiveItem(path: "unknown.bin", size: nil)
        let zero = makeArchiveItem(path: "empty.bin", size: 0)
        let unknownSummary = FileManagerItemPresentation.summary(for: [unknown])
        let zeroSummary = FileManagerItemPresentation.summary(for: [zero])
        let zeroText = sizeString(0)
        let dateFormatter = DateFormatter()

        XCTAssertNil(unknownSummary.fileSize)
        XCTAssertEqual(zeroSummary.fileSize, 0)
        XCTAssertEqual(FileManagerItemPresentation.listCellText(for: unknown,
                                                                columnID: .size,
                                                                dateFormatter: dateFormatter),
                       "")
        XCTAssertEqual(FileManagerItemPresentation.listCellText(for: zero,
                                                                columnID: .size,
                                                                dateFormatter: dateFormatter),
                       zeroText)
        XCTAssertNil(FileManagerItemPresentation.statusBarContent(
            displayed: unknownSummary,
            selected: nil,
            location: .archive(uncompressedSize: nil),
        ).detail)
        XCTAssertNotNil(FileManagerItemPresentation.statusBarContent(
            displayed: zeroSummary,
            selected: nil,
            location: .archive(uncompressedSize: 0),
        ).detail)
    }

    func testArchiveStatisticsIncludeHiddenFilesAndIgnoreDirectoriesAndAntiItems() {
        let statistics = FileManagerArchiveStatistics(entries: [
            makeArchiveItem(path: ".hidden", size: 4),
            makeArchiveItem(path: "folder", size: 100, isDirectory: true),
            makeArchiveItem(path: "removed.txt", size: 200, isAnti: true),
        ])

        XCTAssertEqual(statistics.uncompressedSize, 4)
    }

    func testArchiveStatisticsClampOverflow() {
        let statistics = FileManagerArchiveStatistics(entries: [
            makeArchiveItem(path: "large.bin", size: .max),
            makeArchiveItem(path: "more.bin", size: 1),
        ])

        XCTAssertEqual(statistics.uncompressedSize, .max)
    }

    func testArchiveStatisticsRemainUnknownWhenAnyFileSizeIsUnknown() {
        let statistics = FileManagerArchiveStatistics(entries: [
            makeArchiveItem(path: "known.bin", size: 1),
            makeArchiveItem(path: "unknown.bin", size: nil),
        ])

        XCTAssertNil(statistics.uncompressedSize)
    }

    func testCopyDialogSummaryRowsPreserveUpstreamConditionalTotalAndUnknownSizeSemantics() {
        let zeroFolderSummary = makeSummary(fileCount: 3, folderCount: 2, fileSize: 4096, folderSize: 0)
        let zeroFolderRows = FileManagerItemPresentation.copyDialogSummaryRows(for: zeroFolderSummary)
        XCTAssertEqual(zeroFolderRows.map(\.value), [
            "2  (\(sizeString(0)))",
            "3  (\(sizeString(4096)))",
        ])

        let nonZeroBothSummary = makeSummary(fileCount: 3, folderCount: 2, fileSize: 4096, folderSize: 1024)
        let nonZeroBothRows = FileManagerItemPresentation.copyDialogSummaryRows(for: nonZeroBothSummary)
        XCTAssertEqual(nonZeroBothRows.map(\.value), [
            "2  (\(sizeString(1024)))",
            "3  (\(sizeString(4096)))",
            sizeString(5120),
        ])

        let unknownFolderSizeSummary = makeSummary(fileCount: 2, folderCount: 1, fileSize: 2048, folderSize: nil)
        let unknownFolderRows = FileManagerItemPresentation.copyDialogSummaryRows(for: unknownFolderSizeSummary)
        XCTAssertEqual(unknownFolderRows.map(\.value), [
            "1",
            "2  (\(sizeString(2048)))",
        ])
    }

    func testArchiveAndFileSystemOperationSourceInfoPreservePreviewSeparatorsOverflowAndDirectorySizeScope() throws {
        let archiveItems = [
            makeArchiveItem(path: "docs/guides", size: 0, isDirectory: true),
            makeArchiveItem(path: "docs/a.txt", size: 10),
            makeArchiveItem(path: "docs/b.txt", size: 20),
            makeArchiveItem(path: "docs/removed.txt", size: 999, isAnti: true),
        ]
        let archiveInfo = FileManagerItemPresentation.archiveOperationSourceInfo(
            location: "/tmp/bundle.7z/docs",
            items: archiveItems,
            previewItemLimit: 2,
        )
        XCTAssertTrue(archiveInfo.isArchiveLocation)
        XCTAssertEqual(archiveInfo.location, "/tmp/bundle.7z/docs")
        XCTAssertEqual(archiveInfo.previewItems, ["guides/", "a.txt"])
        XCTAssertTrue(archiveInfo.hasHiddenPreviewItems)
        XCTAssertEqual(archiveInfo.summaryRows.map(\.value), [
            "1  (\(sizeString(0)))",
            "3  (\(sizeString(30)))",
        ])

        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "ShichiZipSourceInfo-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let photosDir = tempRoot.appending(path: "Photos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photosDir, withIntermediateDirectories: true)
        try Data("nested".utf8).write(to: photosDir.appending(path: "inside.txt", directoryHint: .notDirectory))
        let noteURL = tempRoot.appending(path: "note.txt", directoryHint: .notDirectory)
        try Data(repeating: 0x41, count: 128).write(to: noteURL)

        let fsItems = [
            FileSystemItem(url: photosDir),
            FileSystemItem(url: noteURL),
        ]
        let fsInfo = FileManagerItemPresentation.fileSystemOperationSourceInfo(
            location: tempRoot.path,
            items: fsItems,
            previewItemLimit: 5,
        )
        XCTAssertFalse(fsInfo.isArchiveLocation)
        XCTAssertEqual(fsInfo.previewItems, ["Photos/", "note.txt"])
        XCTAssertFalse(fsInfo.hasHiddenPreviewItems)
        // APFS directory metadata byte size (96) must not leak into Folders or total Size.
        XCTAssertEqual(fsInfo.summaryRows.map(\.value), [
            "1",
            "1  (\(sizeString(128)))",
        ])
    }

    @MainActor
    func testStatusViewPresentsAndClearsBothSegments() {
        let statusView = FileManagerPaneStatusView()
        let content = FileManagerStatusBarContent(summary: "3 files",
                                                  detail: "Shown files: 42 MB")

        statusView.setContent(content)

        XCTAssertEqual(statusView.summaryLabel.stringValue, content.summary)
        XCTAssertEqual(statusView.detailLabel.stringValue, content.detail)
        XCTAssertFalse(statusView.detailLabel.isHidden)

        statusView.clear()

        XCTAssertEqual(statusView.summaryLabel.stringValue, "")
        XCTAssertEqual(statusView.detailLabel.stringValue, "")
        XCTAssertTrue(statusView.detailLabel.isHidden)
    }

    private func makeSummary(fileCount: Int = 0,
                             folderCount: Int = 0,
                             fileSize: UInt64? = 0,
                             folderSize: UInt64? = 0) -> FileManagerItemStatusSummary
    {
        FileManagerItemStatusSummary(fileCount: fileCount,
                                     folderCount: folderCount,
                                     fileSize: fileSize,
                                     folderSize: folderSize)
    }

    private func itemCount(_ count: Int,
                           singular: String,
                           plural: String,
                           size: UInt64? = nil) -> String
    {
        let itemWord = SZL10n.string(count == 1 ? singular : plural)
        if let size {
            return SZL10n.string("app.fileManager.statusItemCountWithSize",
                                 count,
                                 itemWord,
                                 sizeString(size))
        }
        return SZL10n.string("app.fileManager.statusItemCount", count, itemWord)
    }

    private func summaryPair(_ first: String, _ second: String) -> String {
        SZL10n.string("app.fileManager.statusSummaryPair", first, second)
    }

    private func sizeString(_ size: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: size),
                                  countStyle: .file)
    }

    private func makeArchiveItem(path: String,
                                 size: UInt64?,
                                 isDirectory: Bool = false,
                                 isAnti: Bool = false) -> ArchiveItem
    {
        ArchiveItem(index: isDirectory ? -1 : 0,
                    path: path,
                    name: path.split(separator: "/").last.map(String.init) ?? path,
                    size: size,
                    packedSize: 0,
                    modifiedDate: nil,
                    createdDate: nil,
                    accessedDate: nil,
                    crc: 0,
                    isDirectory: isDirectory,
                    isEncrypted: false,
                    isAnti: isAnti,
                    method: "",
                    attributes: 0,
                    position: 0,
                    block: 0,
                    comment: "")
    }
}
