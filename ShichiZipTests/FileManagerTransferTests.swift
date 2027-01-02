import AppKit
import Darwin
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class FileManagerTransferTests: XCTestCase {
    nonisolated func testDestinationProbeRecognizesEncryptedArchiveWithoutPrompting() async throws {
        let archiveURL = try makeArchive(named: "encrypted-target", password: "test-password", encryptFileNames: true)
        let directory = archiveURL.deletingLastPathComponent()
        let resolution = try await FileOperationDestinationResolver.resolveTarget(
            from: archiveURL.lastPathComponent + "/inside/docs/",
            relativeTo: directory,
        )
        XCTAssertEqual(resolution.target, .archive(archiveURL: archiveURL, subdir: "inside/docs"))
        XCTAssertNil(resolution.conflict)
        XCTAssertEqual(resolution.base, resolution.target)
    }

    nonisolated func testDestinationProbeRejectsInvalidFilesAndDoesNotCreateFolders() async throws {
        let directory = try makeTemporaryDirectory(named: "test-destination-probe")
        try Data("not an archive".utf8).write(to: directory.appending(component: "fake.7z"))
        let cases: [(String, String, Int, String?)] = [
            ("fake.7z", NSPOSIXErrorDomain, Int(ENOTDIR), "fake.7z"),
            ("fake.7z/docs", NSPOSIXErrorDomain, Int(ENOTDIR), "fake.7z"),
            ("missing.7z/docs", NSCocoaErrorDomain, NSFileNoSuchFileError, "missing.7z"),
            ("missing.7z/inner.zip/docs", NSCocoaErrorDomain, NSFileNoSuchFileError, "missing.7z"),
            ("", NSCocoaErrorDomain, NSFileNoSuchFileError, nil),
        ]
        for (path, domain, code, component) in cases {
            do {
                _ = try await FileOperationDestinationResolver.resolveTarget(from: path, relativeTo: directory)
                XCTFail("Accepted an invalid destination: \(path)")
            } catch {
                let failure = error as NSError
                XCTAssertEqual(failure.domain, domain)
                XCTAssertEqual(failure.code, code)
                XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, component.map { directory.appending(component: $0).path })
                if component != nil { XCTAssertNil(failure.userInfo[NSLocalizedDescriptionKey]) }
            }
        }
        let resolution = try await FileOperationDestinationResolver.resolveTarget(
            from: "folder/",
            relativeTo: directory,
            separateFolder: ExtractDestinationFolder(isEnabled: true, name: "payload"),
        )
        let folder = directory.appending(component: "folder", directoryHint: .isDirectory)
        XCTAssertEqual(resolution.base, .directory(folder))
        XCTAssertEqual(resolution.target, .directory(folder.appending(component: "payload", directoryHint: .isDirectory)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testCancelledProbeIsNotAnEncryptedArchiveAndCannotCreateOutput() async throws {
        let directory = try makeTemporaryDirectory(named: "cancelled-destination-probe")
        let probe = Task {
            try await FileOperationDestinationResolver.resolveTarget(from: "new-folder", relativeTo: directory)
        }
        probe.cancel()
        do {
            _ = try await probe.value
            XCTFail("Cancelled probe returned a destination")
        } catch {
            XCTAssertTrue(szIsUserCancellation(error))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(component: "new-folder").path))
    }

    func testArchiveTransferWithoutConfirmationWindowCannotProceed() {
        let urls = [URL(filePath: "/tmp/source.txt", directoryHint: .notDirectory)]
        let copy = FileOperationArchiveTransferConfirmation(sourceURLs: urls, archiveName: "test.7z", targetSubdir: "docs", operation: .copy)
        let move = FileOperationArchiveTransferConfirmation(sourceURLs: urls, archiveName: "test.7z", targetSubdir: "docs", operation: .move)
        XCTAssertTrue(move.warningMessage.hasPrefix(copy.warningMessage))
        XCTAssertNotEqual(move.warningMessage, copy.warningMessage)
        XCTAssertEqual(move.detailRows.map(\.value), ["test.7z", "docs"])
        for confirmation in [copy, move] {
            var accepted: Bool?
            XCTAssertFalse(confirmation.present(on: nil) { accepted = $0 })
            XCTAssertEqual(accepted, false)
        }
    }

    func testTransferErrorsBridgeThePathWithoutRepeatingItAsTheReason() throws {
        let root = try makeTemporaryDirectory(named: "transfer-native-errors")
        let file = root.appending(component: "file")
        let directory = root.appending(component: "folder", directoryHint: .isDirectory)
        let fifo = root.appending(component: "fifo")
        try Data().write(to: file)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertEqual(mkfifo(fifo.path, mode_t(0o600)), 0)
        let cases = [
            (fifo, file, ENOTSUP, fifo),
            (directory, file, ENOTDIR, file),
            (file, directory, EISDIR, directory),
        ]
        let engine = FileSystemTransferEngine()
        for (source, destination, code, failedURL) in cases {
            XCTAssertThrowsError(try engine.transfer(from: source, to: destination, operation: .copy,
                                                     session: SZOperationSession(), resolveConflict: { _, _ in .cancel }))
            {
                let failure = $0 as NSError
                XCTAssertEqual(failure.domain, NSPOSIXErrorDomain)
                XCTAssertEqual(failure.code, Int(code))
                XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, failedURL.path)
                XCTAssertNil(failure.userInfo[NSLocalizedDescriptionKey])
                XCTAssertNil(failure.userInfo[NSLocalizedFailureReasonErrorKey])
            }
        }
    }

    func testCopyReportsIOErrorAtDestinationWhenSourceKindChangesDuringOverwrite() throws {
        let root = try makeTemporaryDirectory(named: "transfer-source-kind-change")
        let file = root.appending(component: "file")
        let link = root.appending(component: "link")
        try Data().write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let engine = FileSystemTransferEngine()
        XCTAssertThrowsError(try engine.transfer(from: link, to: file, operation: .copy, session: SZOperationSession()) { _, _ in
            // Replace the inspected symlink with a regular file before copyfile reads it.
            do {
                try FileManager.default.removeItem(at: link)
                try Data().write(to: link)
                return .overwrite
            } catch {
                XCTFail("\(error)")
                return .cancel
            }
        }) {
            let failure = $0 as NSError
            XCTAssertEqual(failure.domain, NSPOSIXErrorDomain)
            XCTAssertEqual(failure.code, Int(EIO))
            XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, file.path)
        }
    }

    func testDirectoryFinalizationErrorKeepsThePrimarySystemReasonAndAddsOnlyAMissingPath() throws {
        let destination = URL(filePath: "/tmp/destination", directoryHint: .isDirectory)
        let operation = POSIXError(.ENOSPC)
        let metadata = POSIXError(.EACCES)
        let error = FileSystemTransferEngine.directoryFinalizationError(
            destination: destination, operationError: operation, metadataError: metadata,
        )

        XCTAssertEqual(error.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(error.code, Int(ENOSPC))
        XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, destination.path)
        XCTAssertEqual(error.localizedDescription, operation.localizedDescription)
        XCTAssertEqual(error.localizedFailureReason, (operation as NSError).localizedFailureReason)
        XCTAssertEqual(error.localizedRecoverySuggestion, metadata.localizedDescription)
        let underlying = try XCTUnwrap(error.userInfo[NSUnderlyingErrorKey] as? NSError)
        XCTAssertEqual(underlying.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(underlying.code, Int(EACCES))

        let child = destination.appending(component: "child.txt")
        let wrapped = CocoaError(.fileWriteOutOfSpace, userInfo: [NSUnderlyingErrorKey: operation as NSError, NSURLErrorKey: child]) as NSError
        let preserved = FileSystemTransferEngine.directoryFinalizationError(
            destination: destination, operationError: wrapped, metadataError: metadata,
        )
        XCTAssertEqual(preserved.domain, NSCocoaErrorDomain)
        XCTAssertEqual(preserved.code, CocoaError.fileWriteOutOfSpace.rawValue)
        XCTAssertNil(preserved.userInfo[NSFilePathErrorKey])
        XCTAssertEqual(preserved.userInfo[NSURLErrorKey] as? URL, child)
        XCTAssertEqual(preserved.localizedDescription, wrapped.localizedDescription)
        XCTAssertEqual(preserved.localizedFailureReason, wrapped.localizedFailureReason)
        let suggestion = try XCTUnwrap(preserved.localizedRecoverySuggestion)
        if let original = wrapped.localizedRecoverySuggestion { XCTAssertTrue(suggestion.hasPrefix(original)) }
        XCTAssertTrue(suggestion.hasSuffix(metadata.localizedDescription))
        XCTAssertEqual((preserved.userInfo[NSUnderlyingErrorKey] as? NSError)?.code, Int(ENOSPC))
        XCTAssertEqual(preserved.underlyingErrors.map { ($0 as NSError).code }, [Int(ENOSPC), Int(EACCES)])
    }

    func testDirectoryFinalizationPreservesChildPathCustomReasonAndAllPreviousCauses() {
        let directory = URL(filePath: "/tmp/folder", directoryHint: .isDirectory)
        let child = directory.appending(component: "failed.txt")
        let operation = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
            NSFilePathErrorKey: child.path,
            NSLocalizedDescriptionKey: "Failed to copy failed.txt",
            NSLocalizedFailureReasonErrorKey: "Child error",
            NSLocalizedRecoverySuggestionErrorKey: "Retry this child.",
            NSUnderlyingErrorKey: POSIXError(.ENOSPC) as NSError,
            NSMultipleUnderlyingErrorsKey: [POSIXError(.EIO) as NSError],
        ])
        let metadata = POSIXError(.EPERM)
        let error = FileSystemTransferEngine.directoryFinalizationError(
            destination: directory, operationError: operation, metadataError: metadata,
        )
        XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, child.path)
        XCTAssertEqual(error.localizedDescription, operation.localizedDescription)
        XCTAssertEqual(error.localizedFailureReason, operation.localizedFailureReason)
        XCTAssertEqual(error.localizedRecoverySuggestion, "Retry this child.\n\n" + metadata.localizedDescription)
        XCTAssertEqual(error.underlyingErrors.map { ($0 as NSError).code }, [Int(ENOSPC), Int(EIO), Int(EPERM)])
    }

    func testCancellingOverwriteAbortsTheTransferWithoutReportingSuccess() throws {
        let root = try makeTemporaryDirectory(named: "filesystem-transfer-cancel-overwrite")
        let destination = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let conflict = root.appendingPathComponent("conflict.txt")
        let existing = destination.appendingPathComponent("conflict.txt")
        let later = root.appendingPathComponent("later.txt")
        try Data("new".utf8).write(to: conflict)
        try Data("original".utf8).write(to: existing)
        try Data().write(to: later)
        let session = SZOperationSession()
        session.choiceRequestHandler = { $0.cancelButtonIndex }

        XCTAssertThrowsError(
            try FileOperationFileSystemTransfer.perform([conflict, later], to: destination, operation: .move, session: session),
        ) {
            XCTAssertTrue(szIsUserCancellation($0))
        }
        XCTAssertEqual(try Data(contentsOf: existing), Data("original".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: later.path))
    }

    func testMoveKeepsTheFirstCommitWhenTheSecondOverwriteIsCancelled() throws {
        let root = try makeTemporaryDirectory(named: "move-second-cancel")
        let destination = root.appending(component: "Destination", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let first = root.appending(component: "first.txt")
        let second = root.appending(component: "second.txt")
        let existing = destination.appending(component: second.lastPathComponent)
        try Data("moved".utf8).write(to: first)
        try Data("not moved".utf8).write(to: second)
        try Data("existing".utf8).write(to: existing)
        let session = SZOperationSession()
        session.choiceRequestHandler = { request in
            XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
            return request.cancelButtonIndex
        }
        XCTAssertThrowsError(try FileOperationFileSystemTransfer.perform([first, second], to: destination,
                                                                         operation: .move, session: session))
        {
            XCTAssertTrue(szIsUserCancellation($0))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: destination.appending(component: first.lastPathComponent)), Data("moved".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("not moved".utf8))
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
    }

    func testSkippedFilesAreExcludedFromWrittenURLs() throws {
        let root = try makeTemporaryDirectory(named: "filesystem-transfer-skip")
        let destination = root.appendingPathComponent("Destination", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let skipped = root.appendingPathComponent("skipped.txt")
        let existing = destination.appendingPathComponent("skipped.txt")
        let copied = root.appendingPathComponent("copied.txt")
        try Data("replacement".utf8).write(to: skipped)
        try Data("original".utf8).write(to: existing)
        try Data("new".utf8).write(to: copied)
        let session = SZOperationSession()
        session.choiceRequestHandler = { _ in 2 }

        let writtenURLs = try FileOperationFileSystemTransfer.perform(
            [skipped, copied], to: destination, operation: .copy, session: session,
        )
        XCTAssertEqual(writtenURLs, [destination.appendingPathComponent("copied.txt")])
        XCTAssertEqual(try Data(contentsOf: existing), Data("original".utf8))
    }

    func testPrecancelledTransferThrowsWithoutWritingAnyItem() throws {
        let root = try makeTemporaryDirectory(named: "filesystem-transfer-precancelled")
        let session = SZOperationSession()
        session.requestCancel()
        let source = root.appending(component: "not-read")
        XCTAssertThrowsError(try FileOperationFileSystemTransfer.perform([source], to: root, operation: .copy, session: session)) {
            XCTAssertTrue(szIsUserCancellation($0))
        }
    }

    func testOverwriteComparisonOmitsOnlyUnknownSizesAndDistinguishesRoundedValues() throws {
        let root = try makeTemporaryDirectory(named: "overwrite-comparison")
        let source = root.appending(component: "new")
        let destination = root.appending(component: "existing")
        try Data().write(to: destination)
        let missing = FileOperationFileSystemTransfer.overwriteComparisonItems(sourceURL: source, destinationURL: destination)
        XCTAssertNotNil(missing.existing.sizeText)
        XCTAssertNil(missing.replacement.sizeText)
        XCTAssertNil(missing.replacement.modifiedText)

        try Data(count: 4100).write(to: source)
        try Data(count: 4120).write(to: destination)
        let rounded = FileOperationFileSystemTransfer.overwriteComparisonItems(sourceURL: source, destinationURL: destination)
        let newText = try XCTUnwrap(rounded.replacement.sizeText)
        let oldText = try XCTUnwrap(rounded.existing.sizeText)
        XCTAssertNotEqual(newText, oldText)
        XCTAssertTrue(newText.contains(4100.formatted()))
        XCTAssertTrue(oldText.contains(4120.formatted()))
    }

    func testCopyRecursivelyPreservesHierarchySymlinksAndDirectoryMode() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-recursive-copy")
        let sourceURL = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let nestedDirectoryURL = sourceURL.appendingPathComponent("Nested", isDirectory: true)
        let sourceFileURL = nestedDirectoryURL.appendingPathComponent("payload.txt")
        let sourceLinkURL = sourceURL.appendingPathComponent("payload-link")
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)

        try FileManager.default.createDirectory(at: nestedDirectoryURL,
                                                withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: sourceFileURL)
        try FileManager.default.createSymbolicLink(atPath: sourceLinkURL.path,
                                                   withDestinationPath: "Nested/payload.txt")
        XCTAssertEqual(chmod(sourceURL.path, mode_t(0o750)), 0)
        try FileManager.default.createDirectory(at: destinationDirectoryURL,
                                                withIntermediateDirectories: true)

        try FileOperationFileSystemTransfer.perform([sourceURL],
                                                    to: destinationDirectoryURL,
                                                    operation: .copy,
                                                    session: SZOperationSession())

        let copiedRootURL = destinationDirectoryURL.appendingPathComponent("Source", isDirectory: true)
        XCTAssertEqual(try Data(contentsOf: copiedRootURL.appendingPathComponent("Nested/payload.txt")),
                       Data("payload".utf8))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(
            atPath: copiedRootURL.appendingPathComponent("payload-link").path,
        ), "Nested/payload.txt")
        XCTAssertEqual(try permissions(at: copiedRootURL), mode_t(0o750))
    }

    func testCopyMergesDirectoriesAndPromptsOnlyForConflictingLeaves() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-directory-merge")
        let sourceURL = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)
        let destinationURL = destinationDirectoryURL.appendingPathComponent("Source", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceURL,
                                                withIntermediateDirectories: true)
        try Data("replacement".utf8).write(to: sourceURL.appendingPathComponent("conflict.txt"))
        try Data("new".utf8).write(to: sourceURL.appendingPathComponent("new.txt"))
        try FileManager.default.createDirectory(at: destinationURL,
                                                withIntermediateDirectories: true)
        try Data("original".utf8).write(to: destinationURL.appendingPathComponent("conflict.txt"))
        try Data("keep".utf8).write(to: destinationURL.appendingPathComponent("keep.txt"))

        let session = SZOperationSession()
        var promptCount = 0
        session.choiceRequestHandler = { request in
            XCTAssertEqual(request.defaultButtonIndex, 0)
            XCTAssertEqual(request.cancelButtonIndex, 4)
            promptCount += 1
            return 0
        }

        try FileOperationFileSystemTransfer.perform([sourceURL],
                                                    to: destinationDirectoryURL,
                                                    operation: .copy,
                                                    session: session)

        XCTAssertEqual(promptCount, 1)
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("conflict.txt")),
                       Data("replacement".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("new.txt")),
                       Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("keep.txt")),
                       Data("keep".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
    }

    func testMoveMergesDirectoriesAndLeavesSkippedChildrenAtSource() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-directory-move-merge")
        let sourceURL = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)
        let destinationURL = destinationDirectoryURL.appendingPathComponent("Source", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceURL,
                                                withIntermediateDirectories: true)
        try Data("replacement".utf8).write(to: sourceURL.appendingPathComponent("conflict.txt"))
        try Data("moved".utf8).write(to: sourceURL.appendingPathComponent("moved.txt"))
        try FileManager.default.createDirectory(at: destinationURL,
                                                withIntermediateDirectories: true)
        try Data("original".utf8).write(to: destinationURL.appendingPathComponent("conflict.txt"))
        try Data("keep".utf8).write(to: destinationURL.appendingPathComponent("keep.txt"))

        let session = SZOperationSession()
        session.choiceRequestHandler = { _ in 2 }

        let writtenURLs = try FileOperationFileSystemTransfer.perform(
            [sourceURL], to: destinationDirectoryURL, operation: .move, session: session,
        )

        XCTAssertEqual(writtenURLs, [destinationURL])
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("conflict.txt")),
                       Data("original".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("moved.txt")),
                       Data("moved".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("keep.txt")),
                       Data("keep".utf8))
        XCTAssertEqual(try Data(contentsOf: sourceURL.appendingPathComponent("conflict.txt")),
                       Data("replacement".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.appendingPathComponent("moved.txt").path))
    }

    func testNestedMergeOnlyRevealsDirectoriesWithChanges() throws {
        let root = try makeTemporaryDirectory(named: "filesystem-transfer-partial-merge")
        let destination = root.appending(component: "out", directoryHint: .isDirectory)
        let source = root.appending(component: "source", directoryHint: .isDirectory)
        let output = destination.appending(component: "source", directoryHint: .isDirectory)
        for url in [source, output] {
            try FileManager.default.createDirectory(at: url.appending(component: "nested"), withIntermediateDirectories: true)
        }
        func moveSkippingConflicts() throws -> [URL] {
            let session = SZOperationSession()
            session.choiceRequestHandler = { _ in 3 }
            return try FileOperationFileSystemTransfer.perform([source], to: destination, operation: .move, session: session)
        }

        let empty = try FileOperationFileSystemTransfer.perform([source], to: destination, operation: .copy, session: SZOperationSession())
        XCTAssertTrue(empty.isEmpty)
        for name in ["one", "two"] {
            try Data("skipped".utf8).write(to: source.appending(path: "nested/\(name)"))
            try Data("existing".utf8).write(to: output.appending(path: "nested/\(name)"))
        }
        XCTAssertEqual(try moveSkippingConflicts(), [])
        try Data("moved".utf8).write(to: source.appending(path: "nested/new"))
        XCTAssertEqual(try moveSkippingConflicts(), [output])
        XCTAssertEqual(try Data(contentsOf: output.appending(path: "nested/new")), Data("moved".utf8))
        XCTAssertEqual(try Data(contentsOf: output.appending(path: "nested/one")), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: source.appending(path: "nested/two")), Data("skipped".utf8))
    }

    func testOverwriteMoveUsesDirectRename() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-overwrite-move")
        let sourceURL = tempRoot.appendingPathComponent("payload.txt")
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)
        let destinationURL = destinationDirectoryURL.appendingPathComponent("payload.txt")

        try Data("replacement".utf8).write(to: sourceURL)
        try FileManager.default.createDirectory(at: destinationDirectoryURL,
                                                withIntermediateDirectories: true)
        try Data("original".utf8).write(to: destinationURL)
        let sourceInode = try inode(at: sourceURL)
        let originalDestinationInode = try inode(at: destinationURL)

        let session = SZOperationSession()
        session.choiceRequestHandler = { _ in 0 }
        try FileOperationFileSystemTransfer.perform([sourceURL],
                                                    to: destinationDirectoryURL,
                                                    operation: .move,
                                                    session: session)

        XCTAssertEqual(try inode(at: destinationURL), sourceInode)
        XCTAssertNotEqual(try inode(at: destinationURL), originalDestinationInode)
        XCTAssertEqual(try Data(contentsOf: destinationURL), Data("replacement".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
    }

    func testMoveStillUsesRenameWhenExclusiveRenameIsUnsupported() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-plain-rename")
        let sourceURL = tempRoot.appendingPathComponent("payload.txt")
        let destinationURL = tempRoot.appendingPathComponent("moved.txt")
        try Data("payload".utf8).write(to: sourceURL)
        let sourceInode = try inode(at: sourceURL)

        let engine = FileSystemTransferEngine(renameItem: { _, _ in ENOTSUP })
        let outcome = try engine.transfer(from: sourceURL,
                                          to: destinationURL,
                                          operation: .move,
                                          session: SZOperationSession())
        { _, _ in
            XCTFail("An absent destination must not request a conflict decision")
            return .cancel
        }

        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(try inode(at: destinationURL), sourceInode)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
    }

    func testOverwriteCopyDoesNotRestoreDeletedDestinationWhenSourceDisappears() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-destructive-overwrite")
        let sourceURL = tempRoot.appendingPathComponent("payload.txt")
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)
        let destinationURL = destinationDirectoryURL.appendingPathComponent("payload.txt")

        try Data("replacement".utf8).write(to: sourceURL)
        try FileManager.default.createDirectory(at: destinationDirectoryURL,
                                                withIntermediateDirectories: true)
        try Data("original".utf8).write(to: destinationURL)

        let session = SZOperationSession()
        session.choiceRequestHandler = { _ in
            try? FileManager.default.removeItem(at: sourceURL)
            return 0
        }

        XCTAssertThrowsError(
            try FileOperationFileSystemTransfer.perform([sourceURL],
                                                        to: destinationDirectoryURL,
                                                        operation: .copy,
                                                        session: session),
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationURL.path))
    }

    func testCopyFailureKeepsCompletedChildrenAndPartialDirectory() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-partial-copy")
        let sourceURL = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)
        let destinationURL = destinationDirectoryURL.appendingPathComponent("Source", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceURL,
                                                withIntermediateDirectories: true)
        try Data("stable".utf8).write(to: sourceURL.appendingPathComponent("a-stable.txt"))
        XCTAssertEqual(mkfifo(sourceURL.appendingPathComponent("z-unsupported-fifo").path,
                              mode_t(0o600)), 0)
        try FileManager.default.createDirectory(at: destinationDirectoryURL,
                                                withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try FileOperationFileSystemTransfer.perform([sourceURL],
                                                        to: destinationDirectoryURL,
                                                        operation: .copy,
                                                        session: SZOperationSession()),
        )
        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("a-stable.txt")),
                       Data("stable".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.appendingPathComponent("a-stable.txt").path))
    }

    func testFallbackMoveDeletesOnlySuccessfullyCopiedChildren() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-partial-move")
        let sourceURL = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)

        try FileManager.default.createDirectory(at: sourceURL,
                                                withIntermediateDirectories: true)
        try Data("stable".utf8).write(to: sourceURL.appendingPathComponent("a-stable.txt"))
        let unsupportedURL = sourceURL.appendingPathComponent("z-unsupported-fifo")
        XCTAssertEqual(mkfifo(unsupportedURL.path, mode_t(0o600)), 0)

        let engine = FileSystemTransferEngine(renameItem: { _, _ in EXDEV })
        XCTAssertThrowsError(
            try engine.transfer(from: sourceURL,
                                to: destinationURL,
                                operation: .move,
                                session: SZOperationSession())
            { _, _ in
                XCTFail("An absent destination must not request a conflict decision")
                return .cancel
            },
        )

        XCTAssertEqual(try Data(contentsOf: destinationURL.appendingPathComponent("a-stable.txt")),
                       Data("stable".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.appendingPathComponent("a-stable.txt").path))
        XCTAssertNotNil(try itemStatus(at: unsupportedURL))
        XCTAssertNotNil(try itemStatus(at: sourceURL))
    }

    func testCancellationAfterFallbackCopyKeepsSourceAndDestination() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-cancelled-move")
        let sourceURL = tempRoot.appendingPathComponent("payload.txt")
        let destinationURL = tempRoot.appendingPathComponent("moved.txt")
        try Data("payload".utf8).write(to: sourceURL)

        let session = CancelWhenItemExistsSession(itemURL: destinationURL)
        let engine = FileSystemTransferEngine(renameItem: { _, _ in EXDEV })
        let outcome = try engine.transfer(from: sourceURL,
                                          to: destinationURL,
                                          operation: .move,
                                          session: session)
        { _, _ in
            XCTFail("An absent destination must not request a conflict decision")
            return .cancel
        }

        XCTAssertEqual(outcome, .cancelled)
        XCTAssertEqual(try Data(contentsOf: sourceURL), Data("payload".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationURL), Data("payload".utf8))
    }

    func testDirectoryAndNonDirectoryConflictDoesNotDeleteEitherItem() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-kind-conflict")
        let sourceURL = tempRoot.appendingPathComponent("Source", isDirectory: true)
        let destinationDirectoryURL = tempRoot.appendingPathComponent("Destination", isDirectory: true)
        let destinationURL = destinationDirectoryURL.appendingPathComponent("Source")

        try FileManager.default.createDirectory(at: sourceURL,
                                                withIntermediateDirectories: true)
        try Data("source".utf8).write(to: sourceURL.appendingPathComponent("payload.txt"))
        try FileManager.default.createDirectory(at: destinationDirectoryURL,
                                                withIntermediateDirectories: true)
        try Data("destination".utf8).write(to: destinationURL)

        let session = SZOperationSession()
        session.choiceRequestHandler = { _ in
            XCTFail("Incompatible item kinds must not request overwrite")
            return 0
        }

        XCTAssertThrowsError(
            try FileOperationFileSystemTransfer.perform([sourceURL],
                                                        to: destinationDirectoryURL,
                                                        operation: .copy,
                                                        session: session),
        )
        XCTAssertEqual(try Data(contentsOf: sourceURL.appendingPathComponent("payload.txt")),
                       Data("source".utf8))
        XCTAssertEqual(try Data(contentsOf: destinationURL), Data("destination".utf8))
    }

    func testMoveTreatsAliasedPathToDestinationAsSameItem() throws {
        let tempRoot = try makeTemporaryDirectory(named: "filesystem-transfer-same-item-alias")
        let actualDirectoryURL = tempRoot.appendingPathComponent("Actual", isDirectory: true)
        let aliasDirectoryURL = tempRoot.appendingPathComponent("Alias", isDirectory: true)
        let destinationURL = actualDirectoryURL.appendingPathComponent("payload.txt")
        let aliasedSourceURL = aliasDirectoryURL.appendingPathComponent("payload.txt")

        try FileManager.default.createDirectory(at: actualDirectoryURL,
                                                withIntermediateDirectories: true)
        try Data("payload".utf8).write(to: destinationURL)
        try FileManager.default.createSymbolicLink(atPath: aliasDirectoryURL.path,
                                                   withDestinationPath: actualDirectoryURL.path)

        let writtenURLs = try FileOperationFileSystemTransfer.perform(
            [aliasedSourceURL], to: actualDirectoryURL, operation: .move, session: SZOperationSession(),
        )

        XCTAssertTrue(writtenURLs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: destinationURL), Data("payload".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: aliasedSourceURL.path))
    }

    private func permissions(at url: URL) throws -> mode_t {
        try XCTUnwrap(itemStatus(at: url)).st_mode & mode_t(0o777)
    }

    private func inode(at url: URL) throws -> ino_t {
        try XCTUnwrap(itemStatus(at: url)).st_ino
    }

    private func itemStatus(at url: URL) throws -> stat? {
        var status = stat()
        errno = 0
        let result = url.withUnsafeFileSystemRepresentation { path in
            guard let path else {
                errno = EINVAL
                return Int32(-1)
            }
            return lstat(path, &status)
        }
        if result == 0 {
            return status
        }
        if errno == ENOENT {
            return nil
        }
        throw NSError(domain: NSPOSIXErrorDomain,
                      code: Int(errno),
                      userInfo: [NSFilePathErrorKey: url.path])
    }
}

private final class CancelWhenItemExistsSession: SZOperationSession, @unchecked Sendable {
    private let itemURL: URL

    init(itemURL: URL) {
        self.itemURL = itemURL
        super.init()
    }

    override func shouldCancel() -> Bool {
        FileManager.default.fileExists(atPath: itemURL.path)
    }
}
