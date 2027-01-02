import AppKit
import os

@MainActor
func szPresentTransferAncestryConflict(_ conflict: FileManagerTransferPathValidation.Conflict,
                                       move: Bool,
                                       for window: NSWindow?)
{
    let action = SZL10n.string(move ? "toolbar.move" : "toolbar.copy").lowercased()

    if !conflict.sourceIsDirectory {
        szPresentMessage(title: SZL10n.string("app.fileManager.cannotActionOntoItself", action),
                         message: SZL10n.string("app.fileManager.chooseDifferentDestination"),
                         style: .warning,
                         for: window)
        return
    }

    let sourceFolderName = conflict.sourceURL.lastPathComponent.isEmpty
        ? conflict.sourceURL.path
        : conflict.sourceURL.lastPathComponent
    let title = conflict.kind == .sameDestination
        ? SZL10n.string("app.fileManager.cannotActionIntoSelf", action)
        : SZL10n.string("app.fileManager.cannotActionIntoDescendant", action)

    szPresentMessage(title: title,
                     message: SZL10n.string("app.fileManager.chooseOutside", sourceFolderName),
                     style: .warning,
                     for: window)
}

@MainActor
func szPresentTransferArchiveSelfConflict(move: Bool,
                                          for window: NSWindow?)
{
    let action = SZL10n.string(move ? "toolbar.move" : "toolbar.copy").lowercased()
    szPresentMessage(title: SZL10n.string("app.fileManager.cannotActionArchiveIntoSelf", action),
                     message: SZL10n.string("app.fileManager.chooseDifferentArchive"),
                     style: .warning,
                     for: window)
}

func szNormalizedDestinationDisplayPath(_ path: String) -> String {
    guard !path.isEmpty, path != "/" else {
        return path.isEmpty ? "/" : path
    }
    return path.hasSuffix("/") ? path : path + "/"
}

@MainActor
enum FileOperationDestinationHistory {
    private static let store = PathHistoryStore(entriesKey: "FileManager.CopyMoveDestinationHistory")

    static func entries() -> [String] {
        store.entries()
    }

    static func record(_ path: String) {
        let normalizedPath = URL(filePath: path, directoryHint: .inferFromPath).standardizedFileURL.path
        let displayPath = szNormalizedDestinationDisplayPath(normalizedPath)
        store.record(displayPath, replacing: {
            URL(filePath: $0, directoryHint: .inferFromPath).standardizedFileURL.path == normalizedPath
        })
    }
}

enum FileOperationDestinationTarget: Equatable, Sendable {
    case directory(URL)
    case archive(archiveURL: URL, subdir: String)

    var displayPath: String {
        switch self {
        case let .directory(url):
            return szNormalizedDestinationDisplayPath(url.standardizedFileURL.path)
        case let .archive(archiveURL, subdir):
            let archivePath = archiveURL.standardizedFileURL.path
            let combinedPath = subdir.isEmpty ? archivePath : archivePath + "/" + subdir
            return szNormalizedDestinationDisplayPath(combinedPath)
        }
    }
}

enum FileManagerTransferDestinationValidation {
    enum Conflict: Equatable {
        case archiveSelf(URL)
        case ancestry(FileManagerTransferPathValidation.Conflict)
    }

    static func conflict(sourceURLs: [URL],
                         destinationTarget: FileOperationDestinationTarget) -> Conflict?
    {
        switch destinationTarget {
        case let .directory(destinationURL):
            fileSystemConflict(sourceURLs: sourceURLs,
                               destinationURL: destinationURL)
        case let .archive(archiveURL, _):
            archiveConflict(sourceURLs: sourceURLs,
                            archiveURL: archiveURL)
        }
    }

    static func fileSystemConflict(sourceURLs: [URL],
                                   destinationURL: URL) -> Conflict?
    {
        FileManagerTransferPathValidation.ancestryConflict(sourceURLs: sourceURLs,
                                                           destinationURL: destinationURL.standardizedFileURL)
            .map(Conflict.ancestry)
    }

    static func archiveConflict(sourceURLs: [URL],
                                archiveURL: URL?) -> Conflict?
    {
        guard let archiveURL else { return nil }

        let standardizedArchiveURL = archiveURL.standardizedFileURL
        if sourceURLs.contains(where: { $0.standardizedFileURL == standardizedArchiveURL }) {
            return .archiveSelf(standardizedArchiveURL)
        }

        return FileManagerTransferPathValidation.ancestryConflict(sourceURLs: sourceURLs,
                                                                  destinationURL: standardizedArchiveURL)
            .map(Conflict.ancestry)
    }

    @MainActor
    static func canMoveOrCopyFileSystemItems(_ urls: [URL],
                                             to destinationURL: URL,
                                             operation: NSDragOperation,
                                             presentingIn window: NSWindow?) -> Bool
    {
        guard let conflict = fileSystemConflict(sourceURLs: urls,
                                                destinationURL: destinationURL)
        else {
            return true
        }

        present(conflict,
                operation: operation,
                in: window)
        return false
    }

    @MainActor
    static func canMoveOrCopyFileSystemItemsToArchive(_ urls: [URL],
                                                      archiveURL: URL?,
                                                      operation: NSDragOperation,
                                                      presentingIn window: NSWindow?) -> Bool
    {
        guard let conflict = archiveConflict(sourceURLs: urls,
                                             archiveURL: archiveURL)
        else {
            return true
        }

        present(conflict,
                operation: operation,
                in: window)
        return false
    }

    @MainActor
    static func present(_ conflict: Conflict,
                        operation: NSDragOperation,
                        in window: NSWindow?)
    {
        switch conflict {
        case .archiveSelf:
            szPresentTransferArchiveSelfConflict(move: operation == .move,
                                                 for: window)
        case let .ancestry(conflict):
            szPresentTransferAncestryConflict(conflict,
                                              move: operation == .move,
                                              for: window)
        }
    }
}

enum FileOperationDestinationResolver {
    struct Resolution: Sendable {
        let base: FileOperationDestinationTarget
        let target: FileOperationDestinationTarget
        let conflict: FileManagerTransferDestinationValidation.Conflict?
    }

    private static let archiveExtensions = Set(SZArchive.supportedFormats().lazy.flatMap(\.extensions).map { $0.lowercased() })

    /// Validation is side-effect free. Only the confirmed transfer creates a directory or asks for a password.
    @concurrent
    static func resolveTarget(from enteredPath: String,
                              relativeTo baseDirectory: URL,
                              separateFolder: ExtractDestinationFolder? = nil,
                              sourceURLs: [URL] = []) async throws -> Resolution
    {
        try Task.checkCancellation()
        guard !enteredPath.isEmpty else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: SZL10n.string("fileop.selectDestination"),
            ])
        }
        let url = szStandardizedFileURL(fromUserPath: enteredPath, relativeTo: baseDirectory)
        let base = try await resolveBase(at: url)
        let target: FileOperationDestinationTarget = if let separateFolder, case let .directory(directory) = base {
            try .directory(separateFolder.destinationURL(in: directory))
        } else {
            base
        }
        let conflict = sourceURLs.isEmpty ? nil : FileManagerTransferDestinationValidation.conflict(sourceURLs: sourceURLs,
                                                                                                    destinationTarget: target)
        try Task.checkCancellation()
        return Resolution(base: base, target: target, conflict: conflict)
    }

    private static func resolveBase(at url: URL) async throws -> FileOperationDestinationTarget {
        var candidate = url
        var missingArchiveURL: URL?
        while true {
            try Task.checkCancellation()
            switch FileManager.default.szExistingItemKind(at: candidate) {
            case .directory:
                if let missingArchiveURL {
                    throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: missingArchiveURL.path])
                }
                return .directory(URL(filePath: url.path, directoryHint: .isDirectory))
            case .nonDirectory:
                let archiveURL = URL(filePath: candidate.path, directoryHint: .notDirectory)
                guard try await isArchiveFile(at: archiveURL) else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR), userInfo: [NSFilePathErrorKey: archiveURL.path])
                }
                let subdir = url.pathComponents.dropFirst(archiveURL.pathComponents.count).joined(separator: "/")
                return .archive(archiveURL: archiveURL, subdir: subdir)
            case nil:
                if !candidate.pathExtension.isEmpty, archiveExtensions.contains(candidate.pathExtension.lowercased()) {
                    missingArchiveURL = candidate
                }
                let parent = candidate.deletingLastPathComponent()
                guard parent.path != candidate.path else { throw CocoaError(.fileNoSuchFile) }
                candidate = parent
            }
        }
    }

    private static func isArchiveFile(at url: URL) async throws -> Bool {
        let session = SZOperationSession()
        // Declining a header password produces the same bridge error as cancellation.
        // Only our explicit refusal identifies an encrypted target.
        let requestedPassword = OSAllocatedUnfairLock(initialState: false)
        session.passwordRequestHandler = { _, _ in
            requestedPassword.withLock { $0 = true }
            return false
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let archive = SZArchive()
            defer { archive.close() }
            do {
                try archive.open(atPath: url.path, session: session)
                return true
            } catch let error as SZArchiveError {
                try Task.checkCancellation()
                if requestedPassword.withLock({ $0 }) || error.code == .wrongPassword { return true }
                if error.code == .userCancelled { throw error }
                return false
            }
        } onCancel: {
            session.requestCancel()
        }
    }
}

enum FileOperationArchiveTransferSelection {
    static func selectionPaths(for sourceURLs: [URL], targetSubdir: String) -> [String] {
        let normalizedTargetSubdir = szNormalizedArchiveTransferPath(targetSubdir)
        var seenPaths = Set<String>()
        var selectionPaths: [String] = []

        for url in sourceURLs {
            let leafName = url.lastPathComponent
            guard !leafName.isEmpty else { continue }

            let path = normalizedTargetSubdir.isEmpty ? leafName : normalizedTargetSubdir + "/" + leafName
            let normalizedPath = szNormalizedArchiveTransferPath(path)
            guard seenPaths.insert(normalizedPath).inserted else { continue }
            selectionPaths.append(normalizedPath)
        }

        return selectionPaths
    }
}

struct FileOperationArchiveTransferConfirmation {
    let title: String
    let warningMessage: String
    let detailRows: [SZDetailRow]
    private let confirmTitle: String

    init(sourceURLs: [URL],
         archiveName: String,
         targetSubdir: String,
         operation: NSDragOperation)
    {
        title = Self.title(for: sourceURLs,
                           operation: operation)
        confirmTitle = SZL10n.string(operation == .move ? "toolbar.move" : "toolbar.add")
        warningMessage = Self.warningMessage(for: operation)
        detailRows = Self.detailRows(sourceURLs: sourceURLs,
                                     archiveName: archiveName,
                                     targetSubdir: targetSubdir)
    }

    @MainActor
    @discardableResult
    func present(on window: NSWindow?, completion: @escaping @MainActor @Sendable (Bool) -> Void) -> Bool {
        guard let window else {
            completion(false)
            return false
        }
        szBeginConfirmation(on: window,
                            title: title,
                            message: warningMessage,
                            confirmTitle: confirmTitle,
                            detailRows: detailRows,
                            completion: completion)
        return true
    }

    private static func title(for sourceURLs: [URL],
                              operation: NSDragOperation) -> String
    {
        if sourceURLs.count == 1 {
            return operation == .move
                ? SZL10n.string("app.fileManager.archiveTransfer.moveSingle", sourceURLs[0].lastPathComponent)
                : SZL10n.string("app.fileManager.archiveTransfer.addSingle", sourceURLs[0].lastPathComponent)
        }
        return operation == .move
            ? SZL10n.string("app.fileManager.archiveTransfer.moveMultiple", sourceURLs.count)
            : SZL10n.string("app.fileManager.archiveTransfer.addMultiple", sourceURLs.count)
    }

    private static func warningMessage(for operation: NSDragOperation) -> String {
        var warnings = [SZL10n.string("app.fileManager.archiveTransfer.replaceWarning")]
        if operation == .move {
            warnings.append(SZL10n.string("app.fileManager.archiveTransfer.sourceRemovalWarning"))
        }
        return warnings.joined(separator: "\n\n")
    }

    private static func detailRows(sourceURLs: [URL],
                                   archiveName: String,
                                   targetSubdir: String) -> [SZDetailRow]
    {
        let normalizedSubdir = szNormalizedArchiveTransferPath(targetSubdir)
        var rows = [
            SZDetailRow(label: SZL10n.string("compress.archive"),
                        value: archiveName,
                        monospaced: true),
        ]
        if !normalizedSubdir.isEmpty {
            rows.append(SZDetailRow(label: SZL10n.colonLabel("column.folder"),
                                    value: normalizedSubdir,
                                    monospaced: true))
        }
        if sourceURLs.count > 1 {
            let names = sourceURLs.prefix(5).map(\.lastPathComponent)
            let preview = FileManagerItemPresentation.previewItemListValue(names: names,
                                                                           totalCount: sourceURLs.count)
            rows.append(SZDetailRow(label: SZL10n.string("app.dialog.itemsLabel"),
                                    value: preview,
                                    monospaced: true))
        }
        return rows
    }
}

private func szNormalizedArchiveTransferPath(_ path: String) -> String {
    var normalized = path
    while normalized.hasSuffix("/") {
        normalized.removeLast()
    }
    return normalized
}

enum FileOperationDropTargetResolver {
    static func fileSystemDestination(currentDirectory: URL,
                                      dropOperation: NSTableView.DropOperation,
                                      item: FileSystemItem?) -> URL?
    {
        if dropOperation != .on {
            return currentDirectory.standardizedFileURL
        }

        guard let item else {
            return currentDirectory.standardizedFileURL
        }

        guard item.isDirectory else {
            return nil
        }

        return item.url.standardizedFileURL
    }

    static func archiveDestinationSubdir(currentSubdir: String,
                                         dropOperation: NSTableView.DropOperation,
                                         item: ArchiveItem?) -> String?
    {
        if dropOperation != .on {
            return szNormalizedArchiveTransferPath(currentSubdir)
        }

        guard let item else {
            return szNormalizedArchiveTransferPath(currentSubdir)
        }

        guard item.isDirectory else {
            return nil
        }

        return szNormalizedArchiveTransferPath(item.path)
    }
}

enum FileOperationDropResolver {
    static var promisedFilePasteboardTypes: [NSPasteboard.PasteboardType] {
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    static func containsFilePromises(in pasteboard: NSPasteboard) -> Bool {
        let promisedTypes = Set(promisedFilePasteboardTypes)
        return pasteboard.types?.contains(where: promisedTypes.contains) ?? false
    }

    static func fileURLs(in pasteboard: NSPasteboard) -> [URL] {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] else {
            return []
        }
        return urls.map(\.standardizedFileURL)
    }

    static func promiseReceivers(in pasteboard: NSPasteboard) -> [NSFilePromiseReceiver] {
        pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
    }

    static func fileSystemDropOperation(sourceMask: NSDragOperation,
                                        containsFilePromises: Bool,
                                        droppedFileURLs: [URL],
                                        destinationDirectory: URL,
                                        volumeURLProvider: (URL) -> URL? = defaultVolumeURL) -> NSDragOperation
    {
        if containsFilePromises {
            return .copy
        }

        let canCopy = sourceMask.contains(.copy)
        let canMove = sourceMask.contains(.move)

        switch (canCopy, canMove) {
        case (false, false):
            return []
        case (true, false):
            return .copy
        case (false, true):
            return .move
        case (true, true):
            guard !droppedFileURLs.isEmpty else {
                return .move
            }
            return shouldPreferMoveForDroppedURLs(droppedFileURLs,
                                                  destinationDirectory: destinationDirectory,
                                                  volumeURLProvider: volumeURLProvider) ? .move : .copy
        }
    }

    static func archiveDropOperation(sourceMask: NSDragOperation,
                                     containsFilePromises: Bool) -> NSDragOperation
    {
        if containsFilePromises {
            return .copy
        }

        let canCopy = sourceMask.contains(.copy)
        let canMove = sourceMask.contains(.move)

        switch (canCopy, canMove) {
        case (false, false):
            return []
        case (true, false):
            return .copy
        case (false, true):
            return .move
        case (true, true):
            return .copy
        }
    }

    private static func shouldPreferMoveForDroppedURLs(_ urls: [URL],
                                                       destinationDirectory: URL,
                                                       volumeURLProvider: (URL) -> URL?) -> Bool
    {
        guard let destinationVolumeURL = volumeURLProvider(destinationDirectory) else {
            return false
        }

        return urls.allSatisfy { volumeURLProvider($0) == destinationVolumeURL }
    }

    private static func defaultVolumeURL(for url: URL) -> URL? {
        try? url.resourceValues(forKeys: [.volumeURLKey]).volume?.standardizedFileURL
    }
}

struct FileManagerPaneTransferLocation {
    let isVirtualLocation: Bool
    let currentDirectoryURL: URL
    let presentationWindow: NSWindow?
}

struct FileManagerPaneArchiveDragContext {
    let itemWorkflowContext: FileManagerArchiveItemWorkflowContext
    let operationGate: FileManagerArchiveOperationGate
    let workflowService: FileManagerArchiveItemWorkflowService
}

struct FileManagerPaneArchiveTransferTarget {
    let archive: SZArchive
    let subdir: String
    let archiveURL: URL
}

@MainActor
protocol FileManagerPaneTransferSourceHost: AnyObject {
    var transferLocation: FileManagerPaneTransferLocation { get }

    func transferRefresh()
}

extension FileManagerPaneTransferSourceHost {
    var transferIdentity: ObjectIdentifier {
        ObjectIdentifier(self)
    }
}

@MainActor
protocol FileManagerPaneTransferHost: FileManagerPaneTransferSourceHost {
    func transferItem(at row: Int) -> FileManagerPaneItem?
    func transferArchiveDragContext(acquireLease: Bool) -> FileManagerPaneArchiveDragContext?
    func transferCurrentArchiveMutationTarget() -> FileManagerPaneArchiveTransferTarget?
    func transferArchiveMutationTarget(for archive: SZArchive, subdir: String) -> FileManagerPaneArchiveTransferTarget?
    func transferLeasedArchiveMutationTarget(for archive: SZArchive, subdir: String) -> FileManagerLeasedArchiveMutationTarget?
    func transferDidMutateArchive(targetSubdir: String?,
                                  selectingPaths paths: [String],
                                  reopenBeforeListing: Bool)
    func transferShowReadOnlyArchiveMutationAlert(action: String)
    func transferShowError(_ error: Error)
}

struct FileOperationPromisedFileReception {
    let fileURLs: [URL]
    let firstError: Error?
}

enum FileOperationPromisedFileReceiver {
    static func receive(_ promiseReceivers: [NSFilePromiseReceiver],
                        at destinationDirectory: URL,
                        completion: @escaping @MainActor (FileOperationPromisedFileReception) -> Void)
    {
        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated

        let completionGroup = DispatchGroup()
        let state = OSAllocatedUnfairLock(initialState: (fileURLs: [URL](), firstError: nil as Error?))

        for promiseReceiver in promiseReceivers {
            completionGroup.enter()
            promiseReceiver.receivePromisedFiles(atDestination: destinationDirectory,
                                                 options: [:],
                                                 operationQueue: operationQueue)
            { @Sendable fileURL, error in
                state.withLock { reception in
                    reception.fileURLs.append(fileURL.standardizedFileURL)
                    if let error, reception.firstError == nil {
                        reception.firstError = error
                    }
                }
                completionGroup.leave()
            }
        }

        completionGroup.notify(queue: .main) {
            let reception = state.withLock {
                FileOperationPromisedFileReception(fileURLs: $0.fileURLs,
                                                   firstError: $0.firstError)
            }
            MainActor.assumeIsolated {
                completion(reception)
            }
        }
    }
}

@MainActor
final class FileManagerPaneTransferCoordinator {
    private var pendingDropOperation: (sequenceNumber: Int, operation: NSDragOperation)?

    func pasteboardWriter(forRow row: Int,
                          host: any FileManagerPaneTransferHost) -> (any NSPasteboardWriting)?
    {
        guard let paneItem = host.transferItem(at: row) else { return nil }

        switch paneItem {
        case .parent:
            return nil

        case let .archive(item):
            guard let context = host.transferArchiveDragContext(acquireLease: false) else { return nil }

            let promise = ArchiveDragPromise(item: item,
                                             context: context.itemWorkflowContext,
                                             operationGate: context.operationGate,
                                             workflowService: context.workflowService,
                                             parentWindow: host.transferLocation.presentationWindow)
            let provider = NSFilePromiseProvider(fileType: ArchiveDragPromise.fileType(for: item),
                                                 delegate: promise)
            provider.userInfo = promise
            return provider

        case let .filesystem(item):
            return item.url as NSURL
        }
    }

    func validateDrop(_ info: any NSDraggingInfo,
                      proposedRow row: Int,
                      dropOperation: NSTableView.DropOperation,
                      in tableView: NSTableView,
                      host: any FileManagerPaneTransferHost) -> NSDragOperation
    {
        if host.transferLocation.isVirtualLocation {
            guard sourceHost(for: info)?.transferLocation.isVirtualLocation != true,
                  archiveDropMutationTarget(for: row,
                                            dropOperation: dropOperation,
                                            host: host) != nil
            else {
                pendingDropOperation = nil
                return []
            }

            setDropRow(row,
                       dropOperation: dropOperation,
                       in: tableView)
            let operation = resolvedArchiveDropOperation(for: info)
            pendingDropOperation = operation.isEmpty ? nil : (info.draggingSequenceNumber, operation)
            return operation
        }

        guard let destinationDirectory = dropDestinationDirectory(for: row,
                                                                  dropOperation: dropOperation,
                                                                  host: host)
        else {
            pendingDropOperation = nil
            return []
        }

        setDropRow(row,
                   dropOperation: dropOperation,
                   in: tableView)
        let operation = resolvedDropOperation(for: info,
                                              destinationDirectory: destinationDirectory)
        pendingDropOperation = operation.isEmpty ? nil : (info.draggingSequenceNumber, operation)
        return operation
    }

    func acceptDrop(_ info: any NSDraggingInfo,
                    row: Int,
                    dropOperation: NSTableView.DropOperation,
                    host: any FileManagerPaneTransferHost) -> Bool
    {
        let sourceHost = sourceHost(for: info)

        if host.transferLocation.isVirtualLocation {
            guard sourceHost?.transferLocation.isVirtualLocation != true,
                  let target = archiveDropMutationTarget(for: row,
                                                         dropOperation: dropOperation,
                                                         host: host)
            else {
                pendingDropOperation = nil
                return false
            }

            let operation = takeResolvedArchiveDropOperation(for: info)
            let promiseReceivers = FileOperationDropResolver.promiseReceivers(in: info.draggingPasteboard)
            if !promiseReceivers.isEmpty {
                receivePromisedFiles(promiseReceivers,
                                     intoArchive: target,
                                     sourceHost: sourceHost,
                                     host: host)
                return true
            }

            guard !operation.isEmpty else { return false }
            let urls = FileOperationDropResolver.fileURLs(in: info.draggingPasteboard)
            guard !urls.isEmpty else { return false }

            return beginArchiveTransfer(urls,
                                        to: target,
                                        operation: operation,
                                        sourceHost: sourceHost,
                                        host: host,
                                        requiresConfirmation: true)
        }

        guard let destinationDirectory = dropDestinationDirectory(for: row,
                                                                  dropOperation: dropOperation,
                                                                  host: host)
        else {
            pendingDropOperation = nil
            return false
        }
        let operation = takeResolvedDropOperation(for: info,
                                                  destinationDirectory: destinationDirectory)

        let promiseReceivers = FileOperationDropResolver.promiseReceivers(in: info.draggingPasteboard)
        if !promiseReceivers.isEmpty {
            receivePromisedFiles(promiseReceivers,
                                 at: destinationDirectory,
                                 host: host)
            return true
        }

        guard !operation.isEmpty else { return false }
        let urls = FileOperationDropResolver.fileURLs(in: info.draggingPasteboard)
        guard !urls.isEmpty, FileManagerTransferDestinationValidation.canMoveOrCopyFileSystemItems(urls,
                                                                                                   to: destinationDirectory,
                                                                                                   operation: operation,
                                                                                                   presentingIn: host.transferLocation.presentationWindow)
        else {
            return false
        }

        beginDroppedFileTransfer(urls,
                                 to: destinationDirectory,
                                 operation: operation,
                                 sourceHost: sourceHost,
                                 host: host)
        return true
    }

    @discardableResult
    func beginArchiveTransfer(_ urls: [URL],
                              to target: (archive: SZArchive, subdir: String),
                              operation: NSDragOperation,
                              sourceHost: (any FileManagerPaneTransferSourceHost)?,
                              host: any FileManagerPaneTransferHost,
                              cleanupDirectory: URL? = nil,
                              parentWindow: NSWindow? = nil,
                              requiresConfirmation: Bool = false,
                              operationTitle: String? = nil,
                              onSuccess: (@MainActor () -> Void)? = nil) -> Bool
    {
        guard !urls.isEmpty else {
            Self.removeCleanupDirectory(cleanupDirectory)
            return false
        }

        guard let transferTarget = host.transferArchiveMutationTarget(for: target.archive,
                                                                      subdir: target.subdir)
        else {
            Self.removeCleanupDirectory(cleanupDirectory)
            Self.showUnavailableArchiveTransferAlert(operation: operation,
                                                     host: host)
            return false
        }

        return beginArchiveTransfer(urls,
                                    to: transferTarget,
                                    operation: operation,
                                    sourceHost: sourceHost,
                                    host: host,
                                    cleanupDirectory: cleanupDirectory,
                                    parentWindow: parentWindow,
                                    requiresConfirmation: requiresConfirmation,
                                    operationTitle: operationTitle,
                                    onSuccess: onSuccess)
    }

    @discardableResult
    func beginArchiveTransfer(_ urls: [URL],
                              to target: FileManagerPaneArchiveTransferTarget,
                              operation: NSDragOperation,
                              sourceHost: (any FileManagerPaneTransferSourceHost)?,
                              host: any FileManagerPaneTransferHost,
                              cleanupDirectory: URL? = nil,
                              parentWindow: NSWindow? = nil,
                              requiresConfirmation: Bool = false,
                              operationTitle: String? = nil,
                              onSuccess: (@MainActor () -> Void)? = nil) -> Bool
    {
        guard !urls.isEmpty, FileManagerTransferDestinationValidation.canMoveOrCopyFileSystemItemsToArchive(urls,
                                                                                                            archiveURL: target.archiveURL,
                                                                                                            operation: operation,
                                                                                                            presentingIn: parentWindow ?? host.transferLocation.presentationWindow)
        else {
            Self.removeCleanupDirectory(cleanupDirectory)
            return false
        }

        let start: @MainActor @Sendable (Bool) -> Void = { [weak self, weak host, weak sourceHost] confirmed in
            guard let self,
                  let host,
                  confirmed
            else {
                Self.removeCleanupDirectory(cleanupDirectory)
                return
            }

            beginDroppedArchiveTransfer(urls,
                                        to: target,
                                        operation: operation,
                                        sourceHost: sourceHost,
                                        host: host,
                                        cleanupDirectory: cleanupDirectory,
                                        operationTitle: operationTitle,
                                        onSuccess: onSuccess)
        }

        guard requiresConfirmation else {
            start(true)
            return true
        }
        let confirmation = FileOperationArchiveTransferConfirmation(sourceURLs: urls,
                                                                    archiveName: target.archiveURL.lastPathComponent,
                                                                    targetSubdir: target.subdir,
                                                                    operation: operation)
        return confirmation.present(on: parentWindow ?? host.transferLocation.presentationWindow, completion: start)
    }

    private func setDropRow(_ row: Int,
                            dropOperation: NSTableView.DropOperation,
                            in tableView: NSTableView)
    {
        if dropOperation == .on {
            tableView.setDropRow(row, dropOperation: .on)
        } else {
            tableView.setDropRow(-1, dropOperation: .on)
        }
    }

    private func dropDestinationDirectory(for row: Int,
                                          dropOperation: NSTableView.DropOperation,
                                          host: any FileManagerPaneTransferHost) -> URL?
    {
        guard !host.transferLocation.isVirtualLocation else { return nil }
        return FileOperationDropTargetResolver.fileSystemDestination(currentDirectory: host.transferLocation.currentDirectoryURL,
                                                                     dropOperation: dropOperation,
                                                                     item: host.transferItem(at: row)?.fileSystemItem)
    }

    private func archiveDropMutationTarget(for row: Int,
                                           dropOperation: NSTableView.DropOperation,
                                           host: any FileManagerPaneTransferHost) -> FileManagerPaneArchiveTransferTarget?
    {
        guard let target = host.transferCurrentArchiveMutationTarget(), let targetSubdir = FileOperationDropTargetResolver.archiveDestinationSubdir(currentSubdir: target.subdir,
                                                                                                                                                    dropOperation: dropOperation,
                                                                                                                                                    item: host.transferItem(at: row)?.archiveItem)
        else {
            return nil
        }
        return host.transferArchiveMutationTarget(for: target.archive,
                                                  subdir: targetSubdir)
    }

    private func resolvedDropOperation(for info: any NSDraggingInfo,
                                       destinationDirectory: URL) -> NSDragOperation
    {
        FileOperationDropResolver.fileSystemDropOperation(sourceMask: info.draggingSourceOperationMask,
                                                          containsFilePromises: FileOperationDropResolver.containsFilePromises(in: info.draggingPasteboard),
                                                          droppedFileURLs: FileOperationDropResolver.fileURLs(in: info.draggingPasteboard),
                                                          destinationDirectory: destinationDirectory)
    }

    private func takeResolvedDropOperation(for info: any NSDraggingInfo,
                                           destinationDirectory: URL) -> NSDragOperation
    {
        defer { pendingDropOperation = nil }

        if let pendingDropOperation,
           pendingDropOperation.sequenceNumber == info.draggingSequenceNumber
        {
            return pendingDropOperation.operation
        }

        return resolvedDropOperation(for: info,
                                     destinationDirectory: destinationDirectory)
    }

    private func resolvedArchiveDropOperation(for info: any NSDraggingInfo) -> NSDragOperation {
        FileOperationDropResolver.archiveDropOperation(sourceMask: info.draggingSourceOperationMask,
                                                       containsFilePromises: FileOperationDropResolver.containsFilePromises(in: info.draggingPasteboard))
    }

    private func takeResolvedArchiveDropOperation(for info: any NSDraggingInfo) -> NSDragOperation {
        defer { pendingDropOperation = nil }

        if let pendingDropOperation,
           pendingDropOperation.sequenceNumber == info.draggingSequenceNumber
        {
            return pendingDropOperation.operation
        }

        return resolvedArchiveDropOperation(for: info)
    }

    private static func revalidatedArchiveMutationTarget(for target: FileManagerPaneArchiveTransferTarget,
                                                         host: any FileManagerPaneTransferHost) -> FileManagerLeasedArchiveMutationTarget?
    {
        host.transferLeasedArchiveMutationTarget(for: target.archive,
                                                 subdir: target.subdir)
    }

    private func sourceHost(for info: any NSDraggingInfo) -> (any FileManagerPaneTransferSourceHost)? {
        guard let sourceTableView = info.draggingSource as? NSTableView else {
            return nil
        }

        return sourceTableView.delegate as? any FileManagerPaneTransferSourceHost
    }

    func beginDroppedFileTransfer(_ urls: [URL],
                                  to destinationDirectory: URL,
                                  operation: NSDragOperation,
                                  sourceHost: (any FileManagerPaneTransferSourceHost)?,
                                  host: any FileManagerPaneTransferHost)
    {
        let operationTitle = operation == .move ? SZL10n.string("fileop.moving") : SZL10n.string("fileop.copying")

        Task { @MainActor [weak host, weak sourceHost] in
            guard let host else { return }
            do {
                defer {
                    host.transferRefresh()
                    if operation == .move, sourceHost?.transferIdentity != host.transferIdentity {
                        sourceHost?.transferRefresh()
                    }
                }
                _ = try await ArchiveOperationRunner.run(operationTitle: operationTitle,
                                                         parentWindow: host.transferLocation.presentationWindow,
                                                         deferredDisplay: true)
                { session in
                    try FileOperationFileSystemTransfer.perform(urls,
                                                                to: destinationDirectory,
                                                                operation: operation,
                                                                session: session)
                }
            } catch {
                if !szIsUserCancellation(error) { host.transferShowError(error) }
            }
        }
    }

    private func beginDroppedArchiveTransfer(_ urls: [URL],
                                             to target: FileManagerPaneArchiveTransferTarget,
                                             operation: NSDragOperation,
                                             sourceHost: (any FileManagerPaneTransferSourceHost)?,
                                             host: any FileManagerPaneTransferHost,
                                             cleanupDirectory: URL? = nil,
                                             operationTitle: String? = nil,
                                             onSuccess: (@MainActor () -> Void)? = nil)
    {
        let defaultOperationTitle = operation == .move ? SZL10n.string("fileop.moving") : SZL10n.string("fileop.copying")
        let resolvedOperationTitle = operationTitle ?? defaultOperationTitle

        Task { @MainActor [weak host, weak sourceHost] in
            defer {
                Self.removeCleanupDirectory(cleanupDirectory)
            }

            guard let host else { return }
            guard let currentTarget = Self.revalidatedArchiveMutationTarget(for: target,
                                                                            host: host)
            else {
                host.transferShowReadOnlyArchiveMutationAlert(action: operation == .move ? SZL10n.string("app.fileManager.action.movingFilesIntoArchive") : SZL10n.string("app.fileManager.action.addingFilesToArchive"))
                return
            }

            let selectionPaths = FileOperationArchiveTransferSelection.selectionPaths(for: urls,
                                                                                      targetSubdir: currentTarget.subdir)

            do {
                defer {
                    if operation == .move, sourceHost?.transferIdentity != host.transferIdentity {
                        sourceHost?.transferRefresh()
                    }
                }
                let outcome = try await ArchiveOperationRunner.run(
                    operationTitle: resolvedOperationTitle,
                    parentWindow: host.transferLocation.presentationWindow,
                    deferredDisplay: true,
                ) { session in
                    try FileManagerArchiveMutationOutcome.perform {
                        try currentTarget.archive.addPaths(
                            urls.map(\.path),
                            toArchiveSubdir: currentTarget.subdir,
                            moveMode: operation == .move,
                            session: session,
                        )
                    }
                }

                host.transferDidMutateArchive(targetSubdir: currentTarget.subdir,
                                              selectingPaths: selectionPaths,
                                              reopenBeforeListing: outcome.requiresReopenBeforeRefresh)
                if let committedError = outcome.committedError {
                    host.transferShowError(committedError)
                }
                if case .completed = outcome {
                    onSuccess?()
                }
            } catch {
                host.transferShowError(error)
            }
        }
    }

    private func receivePromisedFiles(_ promiseReceivers: [NSFilePromiseReceiver],
                                      at destinationDirectory: URL,
                                      host: any FileManagerPaneTransferHost)
    {
        FileOperationPromisedFileReceiver.receive(promiseReceivers,
                                                  at: destinationDirectory)
        { [weak host] reception in
            host?.transferRefresh()
            if let error = reception.firstError {
                host?.transferShowError(error)
            }
        }
    }

    private func receivePromisedFiles(_ promiseReceivers: [NSFilePromiseReceiver],
                                      intoArchive target: FileManagerPaneArchiveTransferTarget,
                                      sourceHost: (any FileManagerPaneTransferSourceHost)?,
                                      host: any FileManagerPaneTransferHost)
    {
        let stagingDirectory: URL
        do {
            stagingDirectory = try FileManagerTemporaryDirectorySupport.makeTemporaryDirectory(prefix: FileManagerTemporaryDirectorySupport.stagingPrefix)
        } catch {
            host.transferShowError(error)
            return
        }

        FileOperationPromisedFileReceiver.receive(promiseReceivers,
                                                  at: stagingDirectory)
        { [weak self, weak host, weak sourceHost] reception in
            guard let self,
                  let host
            else {
                Self.removeCleanupDirectory(stagingDirectory)
                return
            }

            if let firstError = reception.firstError {
                Self.removeCleanupDirectory(stagingDirectory)
                host.transferShowError(firstError)
                return
            }

            guard !reception.fileURLs.isEmpty else {
                Self.removeCleanupDirectory(stagingDirectory)
                return
            }

            beginArchiveTransfer(reception.fileURLs,
                                 to: target,
                                 operation: .copy,
                                 sourceHost: sourceHost,
                                 host: host,
                                 cleanupDirectory: stagingDirectory,
                                 requiresConfirmation: true)
        }
    }

    private static func removeCleanupDirectory(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func showUnavailableArchiveTransferAlert(operation: NSDragOperation,
                                                            host: any FileManagerPaneTransferHost)
    {
        host.transferShowReadOnlyArchiveMutationAlert(action: operation == .move
            ? SZL10n.string("app.fileManager.action.movingFilesIntoArchive")
            : SZL10n.string("app.fileManager.action.addingFilesToArchive"))
    }
}

enum FileOperationFileSystemTransfer {
    @discardableResult
    static func perform(_ urls: [URL],
                        to destinationDirectory: URL,
                        operation: NSDragOperation,
                        session: SZOperationSession) throws -> [URL]
    {
        let standardizedDestinationDirectory = destinationDirectory.standardizedFileURL
        let fileManager = FileManager.default
        let transferEngine = FileSystemTransferEngine(fileManager: fileManager)
        var writtenURLs: [URL] = []
        var skipAll = false
        var overwriteAll = false

        for (index, url) in urls.enumerated() {
            guard !session.shouldCancel() else { throw CocoaError(.userCancelled) }
            let sourceURL = url.standardizedFileURL
            let destinationFileURL = standardizedDestinationDirectory
                .appending(component: sourceURL.lastPathComponent, directoryHint: sourceURL.hasDirectoryPath ? .isDirectory : .notDirectory)
                .standardizedFileURL

            if sourceURL == destinationFileURL {
                continue
            }

            let fraction = Double(index) / Double(urls.count)
            session.reportProgressFraction(fraction)
            session.reportCurrentFileName(sourceURL.lastPathComponent)

            let outcome = try transferEngine.transfer(
                from: sourceURL,
                to: destinationFileURL,
                operation: operation == .move ? .move : .copy,
                session: session,
            ) { conflictingSourceURL, conflictingDestinationURL in
                if skipAll {
                    return .skip
                }
                if !overwriteAll {
                    let comparisonItems = overwriteComparisonItems(sourceURL: conflictingSourceURL,
                                                                   destinationURL: conflictingDestinationURL,
                                                                   fileManager: fileManager)
                    let request = SZOperationChoiceRequest(
                        style: .warning,
                        title: SZL10n.string("replace.confirmTitle"),
                        message: nil,
                        buttonTitles: [
                            SZL10n.string("common.yes"),
                            SZL10n.string("common.yesToAll"),
                            SZL10n.string("common.no"),
                            SZL10n.string("common.noToAll"),
                            SZL10n.string("common.cancel"),
                        ],
                        defaultButtonIndex: 0,
                        cancelButtonIndex: 4,
                        existingItem: comparisonItems.existing,
                        replacementItem: comparisonItems.replacement,
                    )
                    let choice = session.requestChoice(request)
                    switch choice {
                    case 0:
                        return .overwrite
                    case 1:
                        overwriteAll = true
                        return .overwrite
                    case 2:
                        return .skip
                    case 3:
                        skipAll = true
                        return .skip
                    default:
                        return .cancel
                    }
                }
                return .overwrite
            }
            switch outcome {
            case .completed, .partiallyCompleted:
                writtenURLs.append(destinationFileURL)
            case .unchanged, .incomplete:
                continue
            case .cancelled:
                throw CocoaError(.userCancelled)
            }
        }

        guard !session.shouldCancel() else { throw CocoaError(.userCancelled) }
        session.reportProgressFraction(1.0)
        return writtenURLs
    }

    private static let fileSizeStyle = ByteCountFormatStyle(style: .file)
    private static let exactFileSizeStyle = ByteCountFormatStyle(style: .file, includesActualByteCount: true)

    static func overwriteComparisonItems(sourceURL: URL,
                                         destinationURL: URL,
                                         fileManager: FileManager = .default) -> (existing: SZFileComparisonItem, replacement: SZFileComparisonItem)
    {
        let sourceAttributes = try? fileManager.attributesOfItem(atPath: sourceURL.path)
        let destinationAttributes = try? fileManager.attributesOfItem(atPath: destinationURL.path)
        let sourceSize = sourceAttributes?[.size] as? Int64
        let destinationSize = destinationAttributes?[.size] as? Int64
        var sourceSizeText = sourceSize.map(fileSizeStyle.format)
        var destinationSizeText = destinationSize.map(fileSizeStyle.format)
        if let sourceSize, let destinationSize, sourceSize != destinationSize, sourceSizeText == destinationSizeText {
            sourceSizeText = sourceSize.formatted(exactFileSizeStyle)
            destinationSizeText = destinationSize.formatted(exactFileSizeStyle)
        }
        let sourceDate = sourceAttributes?[.modificationDate] as? Date
        let destinationDate = destinationAttributes?[.modificationDate] as? Date
        let dateFormatter = FileManagerViewPreferences.makeDateFormatter(dateStyle: .medium,
                                                                         timeStyle: .medium)
        let existing = SZFileComparisonItem(
            path: destinationURL.path,
            sizeText: destinationSizeText,
            modifiedText: destinationDate.map { dateFormatter.string(from: $0) },
        )
        let replacement = SZFileComparisonItem(
            path: sourceURL.path,
            sizeText: sourceSizeText,
            modifiedText: sourceDate.map { dateFormatter.string(from: $0) },
        )
        return (existing, replacement)
    }
}

@MainActor
enum FileOperationTransferReveal {
    static func reveal(outputURLs: [URL], in destinationDirectory: URL) {
        let urls = itemURLs(for: outputURLs, in: destinationDirectory)
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    nonisolated static func itemURLs(for outputURLs: [URL], in destinationDirectory: URL) -> [URL] {
        let directory = destinationDirectory.standardizedFileURL
        let rootComponents = directory.pathComponents
        var seenPaths: Set<String> = []
        return outputURLs.compactMap { outputURL in
            let url = outputURL.standardizedFileURL
            let components = url.pathComponents
            let itemURL: URL = if components.starts(with: rootComponents),
                                  components.count > rootComponents.count
            {
                directory.appendingPathComponent(components[rootComponents.count])
            } else {
                url
            }
            return seenPaths.insert(itemURL.path).inserted ? itemURL : nil
        }
    }
}

@MainActor
enum FileOperationArchiveDestinationTransfer {
    static func performConfirmed(_ sourceURLs: [URL],
                                 from sourcePane: FileManagerPaneController,
                                 toArchiveURL archiveURL: URL,
                                 subdir: String,
                                 move: Bool,
                                 candidatePanes: [FileManagerPaneController],
                                 hasConflictingOpenNestedArchive: Bool,
                                 parentWindow: NSWindow,
                                 onSuccess: (@MainActor () -> Void)? = nil,
                                 showError: @escaping @MainActor (Error) -> Void)
    {
        let operation: NSDragOperation = move ? .move : .copy
        let action = SZL10n.string(
            move
                ? "app.fileManager.action.movingFilesIntoArchive"
                : "app.fileManager.action.addingFilesToArchive",
        )

        if hasConflictingOpenNestedArchive {
            szPresentMessage(
                title: SZL10n.string("app.fileManager.alert.actionNotAvailableTitle", action),
                message: SZL10n.string("app.fileManager.alert.nestedArchiveConflict"),
                for: parentWindow,
            )
            return
        }

        if let (pane, target) = archiveDestinationTarget(in: candidatePanes,
                                                         archiveURL: archiveURL,
                                                         subdir: subdir)
        {
            pane.beginArchiveTransfer(sourceURLs,
                                      to: target,
                                      operation: operation,
                                      sourcePane: sourcePane,
                                      parentWindow: parentWindow,
                                      requiresConfirmation: false,
                                      onSuccess: onSuccess)
            return
        }

        if candidatePanes.contains(where: { $0.containsOpenArchive(at: archiveURL) }) {
            szPresentMessage(
                title: SZL10n.string("app.fileManager.alert.actionNotAvailableTitle", action),
                message: SZL10n.string("fileop.notSupportedForFolder"),
                for: parentWindow,
            )
            return
        }

        let operationTitle = SZL10n.string(move ? "fileop.moving" : "fileop.copying")
        let selectionPaths = FileOperationArchiveTransferSelection.selectionPaths(for: sourceURLs,
                                                                                  targetSubdir: subdir)

        Task { @MainActor [weak sourcePane, weak parentWindow] in
            guard let parentWindow else { return }
            do {
                defer { if move { sourcePane?.refresh() } }
                let outcome = try await ArchiveOperationRunner.run(
                    operationTitle: operationTitle,
                    parentWindow: parentWindow,
                ) { session in
                    let archive = SZArchive()
                    try archive.open(atPath: archiveURL.path, session: session)
                    defer { archive.close() }
                    return try FileManagerArchiveMutationOutcome.perform {
                        try archive.addPaths(
                            sourceURLs.map(\.path),
                            toArchiveSubdir: subdir,
                            moveMode: move,
                            session: session,
                        )
                    }
                }

                FileManagerArchiveChangeBus.publish(
                    FileManagerArchiveChange(archiveURL: archiveURL,
                                             targetSubdir: subdir,
                                             selectingPaths: selectionPaths),
                )
                if let committedError = outcome.committedError {
                    showError(committedError)
                }
                if case .completed = outcome {
                    onSuccess?()
                }
            } catch {
                showError(error)
            }
        }
    }

    private static func archiveDestinationTarget(in panes: [FileManagerPaneController],
                                                 archiveURL: URL,
                                                 subdir: String) -> (pane: FileManagerPaneController, target: (archive: SZArchive, subdir: String))?
    {
        for pane in panes {
            if let target = pane.currentArchiveMutationTarget(for: archiveURL, subdir: subdir) {
                return (pane, target)
            }
        }

        return nil
    }
}

@MainActor
final class FileOperationDestinationPrompt {
    private var destinationPicker: DirectoryDestinationPicker?
    private let move: Bool
    private let baseDirectoryURL: URL
    private let defaultPath: String
    private let sourceInfo: FileManagerOperationSourceInfo
    private let suggestedExtractFolderName: String?
    private let sourceURLs: [URL]
    private(set) var shouldRevealAfterTransfer = false

    init(move: Bool,
         baseDirectoryURL: URL,
         defaultPath: String,
         sourceInfo: FileManagerOperationSourceInfo,
         suggestedExtractFolderName: String? = nil,
         sourceURLs: [URL] = [])
    {
        self.move = move
        self.baseDirectoryURL = baseDirectoryURL
        self.defaultPath = defaultPath
        self.sourceInfo = sourceInfo
        self.suggestedExtractFolderName = suggestedExtractFolderName
        self.sourceURLs = sourceURLs
    }

    func run(for parentWindow: NSWindow?) async -> FileOperationDestinationTarget? {
        guard let parentWindow = szAvailableDialogHost(parentWindow) else { return nil }
        let title = SZL10n.string(move ? "toolbar.move" : "toolbar.copy")
        let labelTitle = SZL10n.string(move ? "fileop.moveTo" : "fileop.copyTo")
        let historyEntries = FileOperationDestinationHistory.entries()
        var resolvedDestination: FileOperationDestinationResolver.Resolution?

        let pathField = SZAlignedComboBox(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        let browseButton = NSButton(title: SZL10n.string("compress.browse"), target: nil, action: nil)
        let inputRow = DialogLayout.configurePathComboRow(
            pathField: pathField,
            browseButton: browseButton,
            initialPath: defaultPath,
            historyEntries: historyEntries,
            fieldIdentifier: "fileOperation.destinationPath",
            browseIdentifier: "fileOperation.browseButton",
        )

        let separateFolderTitle = SZL10n.string("app.extract.separateFolder")
        let candidateLabels = suggestedExtractFolderName != nil
            ? [labelTitle, separateFolderTitle]
            : [labelTitle]
        let labelWidth = min(144, candidateLabels.map { DialogLayout.measureLabelWidth($0) }.max() ?? 84)
        let minControlWidth: CGFloat = 320
        let contentWidth = labelWidth + 10 + minControlWidth

        inputRow.widthAnchor.constraint(greaterThanOrEqualToConstant: minControlWidth).isActive = true

        let revealAfterTransferCheckbox = NSButton(checkboxWithTitle: SZL10n.string("app.fileManager.revealAfterTransfer"),
                                                   target: nil,
                                                   action: nil)
        revealAfterTransferCheckbox.translatesAutoresizingMaskIntoConstraints = false
        revealAfterTransferCheckbox.setContentCompressionResistancePriority(.required, for: .vertical)
        revealAfterTransferCheckbox.state = SZSettings.revealAfterTransfer ? .on : .off
        revealAfterTransferCheckbox.setAccessibilityIdentifier("fileOperation.revealInFinder")

        let folderControl = suggestedExtractFolderName.map { name in
            ExtractDestinationFolderControl(value: ExtractDestinationFolder(isEnabled: ExtractDestinationFolder.preferredIsEnabled,
                                                                            name: name),
                                            accessibilityPrefix: "fileOperation")
        }

        let grid = DialogLayout.makeFormGrid(labelWidth: labelWidth)
        DialogLayout.addLabeledRow(
            to: grid,
            label: DialogLayout.makeFormLabel(labelTitle, maxWidth: labelWidth),
            control: inputRow,
            accessibilityTarget: pathField,
        )
        if let folderControl {
            folderControl.view.widthAnchor.constraint(greaterThanOrEqualToConstant: minControlWidth).isActive = true
            DialogLayout.addLabeledRow(
                to: grid,
                label: DialogLayout.makeFormLabel(separateFolderTitle, maxWidth: labelWidth),
                control: folderControl.view,
            )
        }
        let revealRow = grid.addRow(with: [NSGridCell.emptyContentView, revealAfterTransferCheckbox])
        revealRow.topPadding = 2

        let formContainer = NSView()
        formContainer.translatesAutoresizingMaskIntoConstraints = false
        formContainer.addSubview(grid)
        NSLayoutConstraint.activate([
            formContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: contentWidth),
            grid.topAnchor.constraint(equalTo: formContainer.topAnchor),
            grid.leadingAnchor.constraint(equalTo: formContainer.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: formContainer.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: formContainer.bottomAnchor),
            inputRow.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
        ])
        if let folderControl {
            folderControl.view.trailingAnchor.constraint(equalTo: grid.trailingAnchor).isActive = true
        }

        let detailsWell = DialogLayout.makeOperationSourceWell(sourceInfo, minWidth: max(contentWidth, 440))

        let controller = SZModalDialogController(style: .form,
                                                 title: title,
                                                 detailsView: detailsWell,
                                                 actions: [
                                                     SZDialogAction(title: SZL10n.string("common.cancel"),
                                                                    roles: .cancel),
                                                     SZDialogAction(title: title,
                                                                    roles: .default),
                                                 ],
                                                 accessoryView: formContainer,
                                                 preferredFirstResponder: pathField)

        let windowBoundPicker = DirectoryDestinationPicker(ownerWindow: controller.window,
                                                           pathField: pathField,
                                                           baseDirectory: baseDirectoryURL)
        { [weak pathField] in
            guard let pathField else { return }
            pathField.stringValue = szNormalizedDestinationDisplayPath(pathField.stringValue)
        }
        destinationPicker = windowBoundPicker
        browseButton.target = windowBoundPicker
        browseButton.action = #selector(DirectoryDestinationPicker.browse(_:))

        var validationTask: Task<Void, Never>?
        controller.didCloseHandler = {
            validationTask?.cancel()
            validationTask = nil
        }
        controller.shouldFinishHandler = { [weak controller, baseDirectoryURL, sourceURLs, move] buttonIndex in
            guard buttonIndex == 1 else {
                validationTask?.cancel()
                return true
            }
            guard let controller, validationTask == nil, !controller.isClosingOrCompleted else { return false }
            let path = pathField.stringValue
            let separateFolder = folderControl?.value
            controller.setButtonEnabled(false, at: 1)
            browseButton.isEnabled = false
            let finishValidation = { @MainActor [weak controller] (result: Result<FileOperationDestinationResolver.Resolution, Error>) in
                validationTask = nil
                guard let controller, !controller.isClosingOrCompleted else { return }
                controller.setButtonEnabled(true, at: 1)
                browseButton.isEnabled = true
                // Never accept an earlier probe if the user edited the path or split folder in the meantime.
                guard pathField.stringValue == path, folderControl?.value == separateFolder else { return }
                do {
                    let resolution = try result.get()
                    if let conflict = resolution.conflict {
                        FileManagerTransferDestinationValidation.present(conflict,
                                                                         operation: move ? .move : .copy,
                                                                         in: controller.window)
                        return
                    }
                    resolvedDestination = resolution
                    controller.shouldFinishHandler = nil
                    controller.finish(withButtonIndex: 1)
                } catch {
                    szPresentError(error, for: controller.window)
                }
            }
            // An application-modal run loop doesn't drain main-actor tasks. Deliver via its run-loop modes.
            validationTask = Task.detached(priority: .userInitiated) {
                let result = await Result {
                    try await FileOperationDestinationResolver.resolveTarget(
                        from: path.trimmingCharacters(in: .whitespacesAndNewlines),
                        relativeTo: baseDirectoryURL,
                        separateFolder: separateFolder,
                        sourceURLs: sourceURLs,
                    )
                }
                guard !Task.isCancelled else { return }
                szAfterModalEvent { finishValidation(result) }
            }
            return false
        }

        defer {
            validationTask?.cancel()
            controller.shouldFinishHandler = nil
            controller.didCloseHandler = nil
            destinationPicker = nil
        }

        guard await controller.modalResult(for: parentWindow) == 1,
              let resolvedDestination
        else {
            return nil
        }

        shouldRevealAfterTransfer = revealAfterTransferCheckbox.state == .on
        SZSettings.revealAfterTransfer = shouldRevealAfterTransfer
        if let folderControl {
            ExtractDestinationFolder.preferredIsEnabled = folderControl.value.isEnabled
        }
        FileOperationDestinationHistory.record(resolvedDestination.base.displayPath)
        return resolvedDestination.target
    }
}
