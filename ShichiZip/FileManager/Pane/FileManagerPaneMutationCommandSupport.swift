import AppKit

@MainActor
enum FileManagerPaneMutationCommandSupport {
    static func beginCreateFolder(in pane: FileManagerPaneController, on window: NSWindow) {
        let title = SZL10n.string("create.folder")
        let message = SZL10n.string("app.fileManager.enterFolderName")
        let placeholder = SZL10n.string("create.newFolder")
        guard pane.isVirtualLocation else {
            beginLocalMutation(in: pane, on: window, directory: pane.currentDirectory,
                               title: title, message: message, placeholder: placeholder)
            { url in
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            }
            return
        }
        guard let target = pane.currentArchiveMutationTarget() else {
            pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.creatingFolders"))
            return
        }
        let generation = pane.currentNavigationGeneration
        szBeginTextInput(on: window, title: title, message: message, placeholder: placeholder,
                         confirmTitle: title)
        { [weak pane] name in
            guard let name else { return }
            Task { @MainActor [weak pane] in
                guard let pane, pane.isCurrentNavigation(generation) else { return }
                await createArchiveFolder(named: name, target: target, in: pane)
            }
        }
    }

    static func beginCreateFile(in pane: FileManagerPaneController, on window: NSWindow) {
        beginLocalMutation(in: pane, on: window, directory: pane.currentDirectory,
                           title: SZL10n.string("create.file"),
                           message: SZL10n.string("app.fileManager.enterFileName"),
                           placeholder: SZL10n.string("create.newFile"))
        { url in
            try Data().write(to: url, options: .withoutOverwriting)
        }
    }

    private static func beginLocalMutation(in pane: FileManagerPaneController, on window: NSWindow,
                                           directory: URL, title: String, message: String? = nil,
                                           placeholder: String? = nil, initialName: String? = nil,
                                           selectStemOnly: Bool = false,
                                           perform: @escaping @MainActor (URL) throws -> Void)
    {
        let generation = pane.currentNavigationGeneration
        szBeginTextInput(on: window, title: title, message: message, initialValue: initialName ?? "",
                         placeholder: placeholder, confirmTitle: title, requiresModification: initialName != nil,
                         selectStemOnly: selectStemOnly,
                         onCommit: { [weak pane] name in
                             guard let pane, !pane.isVirtualLocation, pane.isCurrentNavigation(generation) else {
                                 throw CancellationError()
                             }
                             try perform(directory.appendingPathComponent(name))
                         }) { [weak pane] committed in
            guard committed != nil, let pane, pane.isCurrentNavigation(generation) else { return }
            pane.refresh()
        }
    }

    private static func createArchiveFolder(named name: String,
                                            target: (archive: SZArchive, subdir: String),
                                            in pane: FileManagerPaneController) async
    {
        guard let currentTarget = pane.revalidatedArchiveMutationTarget(for: target) else {
            pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.creatingFolders"))
            return
        }

        let createdPath = currentTarget.subdir.isEmpty ? name : currentTarget.subdir + "/" + name

        do {
            let outcome = try await ArchiveOperationRunner.run(
                operationTitle: SZL10n.string("create.folder"),
                parentWindow: pane.view.window,
                deferredDisplay: true,
            ) { session in
                try FileManagerArchiveMutationOutcome.perform {
                    try currentTarget.archive.createFolderNamed(
                        name,
                        inArchiveSubdir: currentTarget.subdir,
                        session: session,
                    )
                }
            }
            pane.refreshArchiveAfterMutation(
                selectingPaths: [createdPath],
                reopenBeforeListing: outcome.requiresReopenBeforeRefresh,
            )
            pane.publishArchiveMutationIfNeeded(selectingPaths: [createdPath])
            if let committedError = outcome.committedError {
                showError(committedError,
                          in: pane)
            }
        } catch {
            showError(error,
                      in: pane)
        }
    }

    static func extractHere(in pane: FileManagerPaneController) {
        if pane.isVirtualLocation {
            let destinationURL = pane.archiveHostDirectory()
            Task { @MainActor [weak pane] in
                guard let pane, let parentWindow = pane.view.window else { return }
                do {
                    let prepared = try pane.prepareExtraction(to: destinationURL,
                                                              overwriteMode: .ask,
                                                              inheritDownloadedFileQuarantine: SZSettings.bool(.inheritDownloadedFileQuarantine))
                    try await ArchiveOperationRunner.run(operationTitle: SZL10n.string("progress.extracting"),
                                                         parentWindow: parentWindow)
                    { session in
                        try prepared.perform(session: session)
                    }
                } catch {
                    showError(error,
                              in: pane)
                }
            }
            return
        }

        guard let url = pane.selectedArchiveCandidateURL() else { return }

        let destinationURL = pane.currentDirectory
        Task { @MainActor [weak pane] in
            guard let pane, let parentWindow = pane.view.window else { return }
            do {
                try await ArchiveOperationRunner.run(operationTitle: SZL10n.string("progress.extracting"),
                                                     parentWindow: parentWindow)
                { session in
                    let archive = SZArchive()
                    try archive.open(atPath: url.path, session: session)
                    defer {
                        archive.close()
                    }
                    let settings = SZExtractionSettings()
                    settings.overwriteMode = .ask
                    if SZSettings.bool(.inheritDownloadedFileQuarantine) {
                        settings.sourceArchivePathForQuarantine = url.path
                    }
                    try FileManagerArchiveExtraction.performFullArchiveExtraction(archive,
                                                                                  to: destinationURL,
                                                                                  settings: settings,
                                                                                  session: session)
                }
                pane.refresh()
            } catch {
                showError(error,
                          in: pane)
            }
        }
    }

    static func renameSelection(in pane: FileManagerPaneController) {
        if pane.isVirtualLocation {
            renameArchiveSelection(in: pane)
            return
        }

        let selectedItems = pane.selectedFileSystemItems()
        guard selectedItems.count == 1 else { return }
        let item = selectedItems[0]

        guard let window = pane.view.window else { return }
        let sourceURL = item.url
        beginLocalMutation(in: pane, on: window, directory: sourceURL.deletingLastPathComponent(),
                           title: SZL10n.string("menu.rename"), initialName: item.name,
                           selectStemOnly: !item.isDirectory)
        { destination in
            try FileSystemTransferEngine().renameWithoutReplacing(from: sourceURL, to: destination)
        }
    }

    static func deleteSelection(in pane: FileManagerPaneController) {
        if pane.isVirtualLocation {
            deleteArchiveSelection(in: pane)
            return
        }

        let selectedFSItems = pane.selectedFileSystemItems()
        guard !selectedFSItems.isEmpty, let window = pane.view.window else { return }
        var detailRows: [SZDetailRow] = []
        if selectedFSItems.count == 1, let singleItem = selectedFSItems.first {
            let key = singleItem.isDirectory ? "column.folder" : "menu.file"
            detailRows.append(SZDetailRow(label: SZL10n.colonLabel(key),
                                          value: singleItem.name,
                                          monospaced: true))
        } else if selectedFSItems.count > 1 {
            let names = FileManagerItemPresentation.displayNames(for: selectedFSItems,
                                                                 limit: 5,
                                                                 appendingDirectorySeparators: true)
            let preview = FileManagerItemPresentation.previewItemListValue(names: names,
                                                                           totalCount: selectedFSItems.count)
            detailRows.append(SZDetailRow(label: SZL10n.string("app.dialog.itemsLabel"),
                                          value: preview,
                                          monospaced: true))
        }
        szBeginConfirmation(on: window,
                            title: SZL10n.string("app.fileManager.deleteItemsTitle", selectedFSItems.count),
                            message: SZL10n.string("app.fileManager.deleteItemsMessage"),
                            confirmTitle: SZL10n.string("toolbar.delete"),
                            detailRows: detailRows)
        { [weak pane] confirmed in
            guard confirmed else { return }
            Task { @MainActor [weak pane] in
                let error = await FileManagerTrashOperation.trash(selectedFSItems)
                guard let pane else { return }
                pane.refresh()
                if let error {
                    showError(error, in: pane)
                }
            }
        }
    }

    private static func renameArchiveSelection(in pane: FileManagerPaneController) {
        guard let target = pane.currentArchiveMutationTarget() else {
            pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.renamingArchiveItems"))
            return
        }

        let selectedItems = pane.selectedArchiveItems()
        guard selectedItems.count == 1 else { return }
        let item = selectedItems[0]
        guard let itemReference = item.reference else {
            pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.renamingArchiveItems"))
            return
        }

        guard let window = pane.view.window else { return }
        let generation = pane.currentNavigationGeneration
        szBeginTextInput(on: window,
                         title: SZL10n.string("menu.rename"),
                         initialValue: item.name,
                         confirmTitle: SZL10n.string("menu.rename"),
                         requiresModification: true,
                         selectStemOnly: !item.isDirectory)
        { [weak pane] value in
            guard let newName = value else { return }

            let renamedPath = item.parentPath.isEmpty ? newName : item.parentPath + "/" + newName
            Task { @MainActor [weak pane] in
                guard let pane, pane.isCurrentNavigation(generation) else { return }
                guard let currentTarget = pane.revalidatedArchiveMutationTarget(for: target) else {
                    pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.renamingArchiveItems"))
                    return
                }

                do {
                    let outcome = try await ArchiveOperationRunner.run(
                        operationTitle: SZL10n.string("fileop.renaming"),
                        parentWindow: pane.view.window,
                        deferredDisplay: true,
                    ) { session in
                        try FileManagerArchiveMutationOutcome.perform {
                            try currentTarget.archive.renameItem(
                                at: itemReference,
                                inArchiveSubdir: currentTarget.subdir,
                                newName: newName,
                                session: session,
                            )
                        }
                    }
                    pane.refreshArchiveAfterMutation(
                        selectingPaths: [renamedPath],
                        reopenBeforeListing: outcome.requiresReopenBeforeRefresh,
                    )
                    pane.publishArchiveMutationIfNeeded(selectingPaths: [renamedPath])
                    if let committedError = outcome.committedError {
                        showError(committedError,
                                  in: pane)
                    }
                } catch {
                    showError(error,
                              in: pane)
                }
            }
        }
    }

    private static func deleteArchiveSelection(in pane: FileManagerPaneController) {
        guard let target = pane.currentArchiveMutationTarget() else {
            pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.deletingArchiveItems"))
            return
        }

        let selectedItems = pane.selectedArchiveItems()
        guard !selectedItems.isEmpty else { return }

        let itemReferences = selectedItems.compactMap(\.reference)
        guard itemReferences.count == selectedItems.count else {
            pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.deletingArchiveItems"))
            return
        }
        guard let window = pane.view.window else { return }
        var detailRows: [SZDetailRow] = []
        if let archivePath = pane.currentArchiveLevel?.archivePath {
            detailRows.append(SZDetailRow(label: SZL10n.string("compress.archive"),
                                          value: (archivePath as NSString).lastPathComponent,
                                          monospaced: true))
        }
        if selectedItems.count == 1, let singleItem = selectedItems.first {
            let key = singleItem.isDirectory ? "column.folder" : "menu.file"
            detailRows.append(SZDetailRow(label: SZL10n.colonLabel(key),
                                          value: singleItem.path,
                                          monospaced: true))
        } else if selectedItems.count > 1 {
            let names = selectedItems.prefix(5).map { item in
                item.isDirectory && !item.path.hasSuffix("/") ? "\(item.path)/" : item.path
            }
            let preview = FileManagerItemPresentation.previewItemListValue(names: names,
                                                                           totalCount: selectedItems.count)
            detailRows.append(SZDetailRow(label: SZL10n.string("app.dialog.itemsLabel"),
                                          value: preview,
                                          monospaced: true))
        }
        szBeginConfirmation(on: window,
                            title: SZL10n.string("app.fileManager.deleteFromArchiveTitle", selectedItems.count),
                            message: SZL10n.string("app.fileManager.deleteFromArchiveMessage"),
                            confirmTitle: SZL10n.string("toolbar.delete"),
                            isDestructive: true,
                            detailRows: detailRows)
        { [weak pane] confirmed in
            guard let pane, confirmed else { return }

            Task { @MainActor [weak pane] in
                guard let pane else { return }
                guard let currentTarget = pane.revalidatedArchiveMutationTarget(for: target) else {
                    pane.showReadOnlyArchiveMutationAlert(action: SZL10n.string("app.fileManager.action.deletingArchiveItems"))
                    return
                }

                do {
                    let outcome = try await ArchiveOperationRunner.run(
                        operationTitle: SZL10n.string("progress.deleting"),
                        parentWindow: pane.view.window,
                        deferredDisplay: true,
                    ) { session in
                        try FileManagerArchiveMutationOutcome.perform {
                            try currentTarget.archive.deleteItems(
                                at: itemReferences,
                                inArchiveSubdir: currentTarget.subdir,
                                session: session,
                            )
                        }
                    }
                    pane.refreshArchiveAfterMutation(
                        reopenBeforeListing: outcome.requiresReopenBeforeRefresh,
                    )
                    pane.publishArchiveMutationIfNeeded(targetSubdir: currentTarget.subdir)
                    if let committedError = outcome.committedError {
                        showError(committedError,
                                  in: pane)
                    }
                } catch {
                    showError(error,
                              in: pane)
                }
            }
        }
    }

    private static func showError(_ error: Error,
                                  in pane: FileManagerPaneController)
    {
        szPresentError(error, for: pane.view.window)
    }
}
