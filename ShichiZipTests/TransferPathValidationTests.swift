#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif
import XCTest

final class TransferPathValidationTests: XCTestCase {
    func testRelativeDestinationsStayUnderSlashlessDirectoryAndSymlinkBases() async throws {
        let root = try makeTemporaryDirectory(named: "relative-destination")
        let directory = root.appending(component: "Actual #100%", directoryHint: .notDirectory)
        let symlink = root.appending(component: "Presented", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: directory)

        for base in [directory, symlink] {
            XCTAssertFalse(base.hasDirectoryPath)
            let resolution = try await FileOperationDestinationResolver.resolveTarget(from: "./sub/../dest", relativeTo: base)
            let destination = URL(filePath: base.path + "/dest", directoryHint: .isDirectory)
            XCTAssertEqual(resolution.target, .directory(destination))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

            let archive = szStandardizedFileURL(fromUserPath: "result.7z", relativeTo: base, directoryHint: .notDirectory)
            XCTAssertEqual(archive.path, base.path + "/result.7z")
            XCTAssertFalse(archive.hasDirectoryPath)
        }
    }

    func testUserPathPreservesSystemSymlinkAndIgnoresBaseForAbsolutePaths() {
        let base = URL(filePath: "/tmp", directoryHint: .notDirectory)
        XCTAssertEqual(szStandardizedFileURL(fromUserPath: "dest", relativeTo: base).path, "/tmp/dest")
        XCTAssertEqual(szStandardizedFileURL(fromUserPath: "/other/./dest", relativeTo: base).path, "/other/dest")
        XCTAssertEqual(szStandardizedFileURL(fromUserPath: "~/dest", relativeTo: base).path, NSHomeDirectory() + "/dest")
    }

    func testArchiveDestinationConflictRejectsArchiveItselfInSelection() throws {
        let tempRoot = try makeTemporaryDirectory(named: "archive-self-conflict")
        let archiveURL = tempRoot.appendingPathComponent("payload.7z")
        try Data("archive".utf8).write(to: archiveURL)

        let conflict = FileManagerTransferDestinationValidation.archiveConflict(sourceURLs: [archiveURL],
                                                                                archiveURL: archiveURL)

        XCTAssertEqual(conflict, .archiveSelf(archiveURL.standardizedFileURL))
    }

    func testDestinationConflictUsesArchiveURLForArchiveTargets() throws {
        let tempRoot = try makeTemporaryDirectory(named: "archive-descendant-conflict")
        let sourceFolder = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let archiveURL = sourceFolder.appendingPathComponent("Nested/payload.7z")
        try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: archiveURL)

        let conflict = FileManagerTransferDestinationValidation.conflict(
            sourceURLs: [sourceFolder],
            destinationTarget: .archive(archiveURL: archiveURL,
                                        subdir: "inside"),
        )

        guard case let .ancestry(ancestryConflict) = conflict else {
            return XCTFail("Expected ancestry conflict")
        }
        XCTAssertEqual(ancestryConflict.sourceURL, sourceFolder.standardizedFileURL)
        XCTAssertEqual(ancestryConflict.destinationURL, archiveURL.standardizedFileURL)
        XCTAssertEqual(ancestryConflict.kind, .descendant)
    }

    func testAncestryConflictRejectsDestinationInsideSelectedFolder() throws {
        let tempRoot = try makeTemporaryDirectory(named: "descendant-destination")

        let sourceFolder = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let nestedDestination = sourceFolder.appendingPathComponent("Nested/Destination", isDirectory: true)

        try FileManager.default.createDirectory(at: nestedDestination,
                                                withIntermediateDirectories: true)

        let conflict = FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceFolder],
                                                                          destinationURL: nestedDestination)

        XCTAssertEqual(conflict?.sourceURL, sourceFolder.standardizedFileURL)
        XCTAssertEqual(conflict?.destinationURL, nestedDestination.standardizedFileURL)
        XCTAssertEqual(conflict?.sourceIsDirectory, true)
        XCTAssertEqual(conflict?.isSameLocation, false)
    }

    func testAncestryConflictRejectsDestinationMatchingSelectedFolder() throws {
        let tempRoot = try makeTemporaryDirectory(named: "same-folder-destination")

        let sourceFolder = tempRoot.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder,
                                                withIntermediateDirectories: true)

        let conflict = FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceFolder],
                                                                          destinationURL: sourceFolder)

        XCTAssertEqual(conflict?.sourceURL, sourceFolder.standardizedFileURL)
        XCTAssertEqual(conflict?.destinationURL, sourceFolder.standardizedFileURL)
        XCTAssertEqual(conflict?.sourceIsDirectory, true)
        XCTAssertEqual(conflict?.isSameLocation, true)
    }

    func testAncestryConflictIgnoresFilesInMixedSelection() throws {
        let tempRoot = try makeTemporaryDirectory(named: "mixed-selection")

        let fileURL = tempRoot.appendingPathComponent("payload.txt")
        let sourceFolder = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let nestedDestination = sourceFolder.appendingPathComponent("Nested", isDirectory: true)

        try Data("payload".utf8).write(to: fileURL)
        try FileManager.default.createDirectory(at: nestedDestination,
                                                withIntermediateDirectories: true)

        let conflict = FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [fileURL, sourceFolder],
                                                                          destinationURL: nestedDestination)

        XCTAssertEqual(conflict?.sourceURL, sourceFolder.standardizedFileURL)
        XCTAssertEqual(conflict?.destinationURL, nestedDestination.standardizedFileURL)
        XCTAssertEqual(conflict?.sourceIsDirectory, true)
    }

    func testAncestryConflictAllowsSiblingDestination() throws {
        let tempRoot = try makeTemporaryDirectory(named: "sibling-destination")

        let sourceFolder = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let siblingDestination = tempRoot.appendingPathComponent("Destination", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceFolder,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: siblingDestination,
                                                withIntermediateDirectories: true)

        XCTAssertNil(FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceFolder],
                                                                        destinationURL: siblingDestination))
    }

    func testAncestryConflictAllowsFileSelectionIntoDifferentDirectory() throws {
        let tempRoot = try makeTemporaryDirectory(named: "file-different-destination")

        let sourceFile = tempRoot.appendingPathComponent("payload.txt")
        let destinationDirectory = tempRoot.appendingPathComponent("Destination", isDirectory: true)

        try Data("payload".utf8).write(to: sourceFile)
        try FileManager.default.createDirectory(at: destinationDirectory,
                                                withIntermediateDirectories: true)

        XCTAssertNil(FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceFile],
                                                                        destinationURL: destinationDirectory))
    }

    func testAncestryConflictAllowsMixedSelectionIntoSiblingDirectory() throws {
        let tempRoot = try makeTemporaryDirectory(named: "mixed-sibling-destination")

        let sourceFile = tempRoot.appendingPathComponent("payload.txt")
        let sourceFolder = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationDirectory = tempRoot.appendingPathComponent("Destination", isDirectory: true)

        try Data("payload".utf8).write(to: sourceFile)
        try FileManager.default.createDirectory(at: sourceFolder,
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destinationDirectory,
                                                withIntermediateDirectories: true)

        XCTAssertNil(FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceFile, sourceFolder],
                                                                        destinationURL: destinationDirectory))
    }

    func testAncestryConflictRejectsSameDirectoryForFileSelection() throws {
        let tempRoot = try makeTemporaryDirectory(named: "same-dir-file-selection")

        let sourceFile = tempRoot.appendingPathComponent("payload.txt")
        try Data("payload".utf8).write(to: sourceFile)

        let conflict = FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceFile],
                                                                          destinationURL: tempRoot)

        XCTAssertEqual(conflict?.sourceURL, sourceFile.standardizedFileURL)
        XCTAssertEqual(conflict?.destinationURL, tempRoot.standardizedFileURL)
        XCTAssertEqual(conflict?.sourceIsDirectory, false)
        XCTAssertEqual(conflict?.kind, .sameDestination)
    }

    func testAncestryConflictDoesNotTraverseSelectedDirectorySymlink() throws {
        let tempRoot = try makeTemporaryDirectory(named: "symlink-source-ancestry")
        let actualDirectory = tempRoot.appendingPathComponent("Actual", isDirectory: true)
        let nestedDestination = actualDirectory.appendingPathComponent("Nested", isDirectory: true)
        let sourceLink = tempRoot.appendingPathComponent("SourceLink")

        try FileManager.default.createDirectory(at: nestedDestination,
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: sourceLink.path,
                                                   withDestinationPath: actualDirectory.path)

        XCTAssertNil(FileManagerTransferPathValidation.ancestryConflict(sourceURLs: [sourceLink],
                                                                        destinationURL: nestedDestination))
    }
}
