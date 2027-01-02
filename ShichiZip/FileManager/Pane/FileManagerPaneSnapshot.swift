import Foundation

struct FileManagerPaneCapabilities {
    let canOpenSelection: Bool
    let canOpenSelectionInside: Bool
    let canOpenSelectionOutside: Bool
    let canAddSelectedItemsToArchive: Bool
    let canExtractSelectionOrArchive: Bool
    let canTestArchiveSelection: Bool
    let canCopySelection: Bool
    let canMoveSelection: Bool
    let canRenameSelection: Bool
    let canCreateFolderHere: Bool
    let canCreateFileHere: Bool
    let canDeleteSelection: Bool
    let canShowSelectedItemProperties: Bool
    let canCalculateSelectionHashes: Bool
    let canGoUp: Bool
    let canSelectVisibleItems: Bool
    let canDeselectSelection: Bool
    let canShowFoldersHistory: Bool
}

struct FileManagerPaneCommandState {
    let isInsideArchive: Bool
    let supportsInPlaceArchiveMutation: Bool
    let canStartArchiveOperation: Bool
    let canGoUp: Bool
    let canSelectVisibleItems: Bool
    let canDeselectSelection: Bool
    let canShowFoldersHistory: Bool
}

extension FileManagerPaneCapabilities {
    init(selection: FileManagerPaneSelectionState,
         commandState: FileManagerPaneCommandState)
    {
        let hasFileSystemSelection = selection.hasFileSystemSelection
        let hasArchiveSelection = selection.hasArchiveSelection
        let isInsideArchive = commandState.isInsideArchive
        let canStartArchiveOperation = commandState.canStartArchiveOperation
        let supportsInPlaceArchiveMutation = commandState.supportsInPlaceArchiveMutation
        let singleRealItem = selection.singleRealItem
        let singleFileSystemFile = selection.singleFileSystemFile

        self.init(canOpenSelection: selection.hasSelection,
                  canOpenSelectionInside: selection.realItemCount == 1,
                  canOpenSelectionOutside: Self.canOpenOutside(singleRealItem),
                  canAddSelectedItemsToArchive: isInsideArchive ? supportsInPlaceArchiveMutation : hasFileSystemSelection,
                  canExtractSelectionOrArchive: isInsideArchive ? canStartArchiveOperation && selection.hasArchiveItemsForSelectionOrDisplayed : singleFileSystemFile != nil,
                  canTestArchiveSelection: isInsideArchive ? canStartArchiveOperation : singleFileSystemFile != nil,
                  canCopySelection: isInsideArchive ? canStartArchiveOperation && hasArchiveSelection : hasFileSystemSelection,
                  canMoveSelection: !isInsideArchive && hasFileSystemSelection,
                  canRenameSelection: isInsideArchive ? supportsInPlaceArchiveMutation && selection.archiveItemCount == 1 : selection.fileSystemItemCount == 1,
                  canCreateFolderHere: isInsideArchive ? supportsInPlaceArchiveMutation : true,
                  canCreateFileHere: !isInsideArchive,
                  canDeleteSelection: isInsideArchive ? supportsInPlaceArchiveMutation && hasArchiveSelection : hasFileSystemSelection,
                  canShowSelectedItemProperties: selection.realItemCount > 0,
                  canCalculateSelectionHashes: singleFileSystemFile != nil,
                  canGoUp: commandState.canGoUp,
                  canSelectVisibleItems: commandState.canSelectVisibleItems,
                  canDeselectSelection: commandState.canDeselectSelection,
                  canShowFoldersHistory: commandState.canShowFoldersHistory)
    }

    private static func canOpenOutside(_ item: FileManagerPaneItem?) -> Bool {
        guard let item else { return false }

        switch item {
        case .parent:
            return false
        case .filesystem:
            return true
        case let .archive(archiveItem):
            return !archiveItem.isDirectory
        }
    }
}

struct FileManagerPaneSnapshot {
    let currentDirectoryURL: URL
    let isVirtualLocation: Bool
    let isSuspended: Bool
    let primarySortKey: String?
    let currentArchiveDestinationDisplayPath: String?
    let recentDirectoryHistory: [URL]
    let acceptsFilePaste: Bool
    let selectedSingleFileSystemFile: FileSystemItem?
    let capabilities: FileManagerPaneCapabilities

    var selectedArchiveCandidateURL: URL? {
        selectedSingleFileSystemFile?.url
    }
}

@MainActor
extension FileManagerPaneController {
    var snapshot: FileManagerPaneSnapshot {
        let selection = paneSelectionState
        let commandState = paneCommandState

        return FileManagerPaneSnapshot(
            currentDirectoryURL: currentDirectoryURL,
            isVirtualLocation: isVirtualLocation,
            isSuspended: isSuspended,
            primarySortKey: primarySortKey,
            currentArchiveDestinationDisplayPath: commandState.supportsInPlaceArchiveMutation ? currentSourceTreeLocationDisplayPath : nil,
            recentDirectoryHistory: recentDirectoryHistory(),
            acceptsFilePaste: !isVirtualLocation || commandState.supportsInPlaceArchiveMutation,
            selectedSingleFileSystemFile: selection.singleFileSystemFile,
            capabilities: FileManagerPaneCapabilities(selection: selection, commandState: commandState),
        )
    }
}
