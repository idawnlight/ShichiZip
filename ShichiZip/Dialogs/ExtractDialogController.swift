import Cocoa

struct ExtractDialogResult {
    let destinationURL: URL
    let overwriteMode: SZOverwriteMode
    let pathMode: SZPathMode
    let password: String?
    let preserveNtSecurityInfo: Bool
    let eliminateDuplicates: Bool
    let moveArchiveToTrashAfterExtraction: Bool
    let inheritDownloadedFileQuarantine: Bool
    let revealAfterExtractInFileManager: Bool
}

struct ExtractQuickActionDefaults {
    let overwriteMode: SZOverwriteMode
    let preserveNtSecurityInfo: Bool
    let eliminateDuplicates: Bool
    let moveArchiveToTrashAfterExtraction: Bool
    let inheritDownloadedFileQuarantine: Bool
}

@MainActor
private final class ExtractDialogValidationContext {
    var resolvedResult: ExtractDialogResolvedResult?
}

@MainActor
final class ExtractDialogController: NSObject {
    @MainActor
    private enum DestinationHistory {
        private static let store = PathHistoryStore(entriesKey: "FileManager.ExtractDestinationHistory")

        static func entries() -> [String] {
            store.entries()
        }

        static func record(_ path: String) {
            store.record(path)
        }
    }

    private enum DialogPreferences {
        private static var defaults: PreferencesStore {
            SZSharedUserDefaults.defaults
        }

        private static let pathModeKey = "FileManager.ExtractPathMode"
        private static let overwriteModeKey = "FileManager.ExtractOverwriteMode"
        private static let preserveNtSecurityKey = "FileManager.ExtractPreserveNtSecurity"
        private static let eliminateDuplicatesKey = "FileManager.ExtractEliminateDuplicates"
        private static let showPasswordKey = "FileManager.ExtractShowPassword"

        static func pathMode(defaultValue: SZPathMode,
                             allowedValues: [SZPathMode]) -> SZPathMode
        {
            let value = defaults.enumValue(forKey: pathModeKey, default: defaultValue)
            return allowedValues.contains(value) ? value : defaultValue
        }

        static func overwriteMode(defaultValue: SZOverwriteMode) -> SZOverwriteMode {
            defaults.enumValue(forKey: overwriteModeKey, default: defaultValue)
        }

        static func preserveNtSecurityInfo() -> Bool {
            defaults.bool(forKey: preserveNtSecurityKey)
        }

        static func eliminateDuplicates() -> Bool {
            defaults.bool(forKey: eliminateDuplicatesKey, default: true)
        }

        static func showPassword() -> Bool {
            defaults.bool(forKey: showPasswordKey)
        }

        static func record(pathMode: SZPathMode,
                           overwriteMode: SZOverwriteMode,
                           preserveNtSecurityInfo: Bool,
                           eliminateDuplicates: Bool,
                           showPassword: Bool)
        {
            defaults.set(pathMode.rawValue, forKey: pathModeKey)
            defaults.set(overwriteMode.rawValue, forKey: overwriteModeKey)
            defaults.set(preserveNtSecurityInfo, forKey: preserveNtSecurityKey)
            defaults.set(eliminateDuplicates, forKey: eliminateDuplicatesKey)
            defaults.set(showPassword, forKey: showPasswordKey)
        }
    }

    private let suggestedDestinationURL: URL
    private let baseDirectory: URL
    private let sourceArchiveURL: URL?
    private let suggestedSplitDestinationName: String?
    private let sourceArchiveAvailableForMoveToTrash: Bool
    private let sourceArchiveAvailableForQuarantineInheritance: Bool
    private var sourceDetailsTask: Task<Void, Never>?

    init(suggestedDestinationURL: URL,
         baseDirectory: URL,
         sourceArchiveURL: URL? = nil,
         suggestedSplitDestinationName: String? = nil,
         sourceArchiveAvailableForMoveToTrash: Bool = true,
         sourceArchiveAvailableForQuarantineInheritance: Bool = true)
    {
        self.suggestedDestinationURL = suggestedDestinationURL.standardized
        self.baseDirectory = baseDirectory.standardized
        self.sourceArchiveURL = sourceArchiveURL?.standardized
        self.suggestedSplitDestinationName = suggestedSplitDestinationName
        self.sourceArchiveAvailableForMoveToTrash = sourceArchiveAvailableForMoveToTrash
        self.sourceArchiveAvailableForQuarantineInheritance = sourceArchiveAvailableForQuarantineInheritance
    }

    func runModal(for parentWindow: NSWindow?) async -> ExtractDialogResult? {
        let (controller, contentController) = makeDialogController()

        let validationContext = ExtractDialogValidationContext()
        controller.shouldFinishHandler = { buttonIndex in
            guard buttonIndex == 1 else {
                return true
            }

            contentController.updateStateFromControls()
            do {
                validationContext.resolvedResult = try contentController.resultBuilder.buildResult(from: contentController.state)
                return true
            } catch {
                szPresentError(error, for: controller.window)
                return false
            }
        }

        let buttonIndex = await controller.modalResult(for: parentWindow)
        sourceDetailsTask?.cancel()
        sourceDetailsTask = nil
        controller.shouldFinishHandler = nil

        guard buttonIndex == 1,
              let resolvedResult = validationContext.resolvedResult
        else {
            return nil
        }

        let state = contentController.state
        DestinationHistory.record(resolvedResult.baseDestinationURL.path)
        DialogPreferences.record(pathMode: state.pathMode,
                                 overwriteMode: state.overwriteMode,
                                 preserveNtSecurityInfo: state.preserveNtSecurityInfo,
                                 eliminateDuplicates: state.eliminateDuplicates,
                                 showPassword: state.showPassword)
        ExtractDestinationFolder.preferredIsEnabled = state.destinationFolder.isEnabled
        SZSettings.set(state.moveArchiveToTrashAfterExtraction, for: .moveArchiveToTrashAfterExtraction)
        SZSettings.set(state.inheritDownloadedFileQuarantine, for: .inheritDownloadedFileQuarantine)
        SZSettings.revealAfterExtractInFileManager = state.revealAfterExtractInFileManager
        return resolvedResult.result
    }

    private func makeDialogController() -> (SZModalDialogController, ExtractDialogContentController) {
        let pathModeOptions = makePathModeOptions()
        let overwriteModeOptions = makeOverwriteModeOptions()
        let initialState = ExtractDialogState(destinationPath: suggestedDestinationURL.path,
                                              pathMode: DialogPreferences.pathMode(defaultValue: .fullPaths,
                                                                                   allowedValues: pathModeOptions.map(\.value)),
                                              overwriteMode: DialogPreferences.overwriteMode(defaultValue: .ask),
                                              password: "",
                                              preserveNtSecurityInfo: DialogPreferences.preserveNtSecurityInfo(),
                                              eliminateDuplicates: DialogPreferences.eliminateDuplicates(),
                                              destinationFolder: ExtractDestinationFolder(isEnabled: ExtractDestinationFolder.preferredIsEnabled,
                                                                                          name: suggestedSplitDestinationName ?? ""),
                                              showPassword: DialogPreferences.showPassword(),
                                              moveArchiveToTrashAfterExtraction: SZSettings.bool(.moveArchiveToTrashAfterExtraction),
                                              inheritDownloadedFileQuarantine: SZSettings.bool(.inheritDownloadedFileQuarantine),
                                              revealAfterExtractInFileManager: SZSettings.revealAfterExtractInFileManager)
        let contentController = ExtractDialogContentController(state: initialState,
                                                               pathModeOptions: pathModeOptions,
                                                               overwriteModeOptions: overwriteModeOptions,
                                                               destinationHistoryEntries: DestinationHistory.entries(),
                                                               baseDirectory: baseDirectory,
                                                               sourceArchiveAvailableForMoveToTrash: sourceArchiveAvailableForMoveToTrash,
                                                               sourceArchiveAvailableForQuarantineInheritance: sourceArchiveAvailableForQuarantineInheritance)
        let detailsWell = makeSourceDetailsView(matchingWidth: contentController.preferredContentWidth)
        let controller = SZModalDialogController(style: .form,
                                                 title: SZL10n.string("extract.title"),
                                                 detailsView: detailsWell,
                                                 actions: [
                                                     SZDialogAction(title: SZL10n.string("common.cancel"),
                                                                    roles: .cancel),
                                                     SZDialogAction(title: SZL10n.string("extract.title"),
                                                                    roles: .default),
                                                 ],
                                                 accessoryView: contentController.view,
                                                 preferredFirstResponder: contentController.preferredFirstResponder)
        contentController.attach(to: controller.window)
        return (controller, contentController)
    }

    private func makeSourceDetailsView(matchingWidth maxWidth: CGFloat) -> NSView? {
        guard let sourceArchiveURL else { return nil }
        let rows = [
            SZDetailRow(label: SZL10n.string("compress.archive"),
                        value: sourceArchiveURL.path,
                        monospaced: true),
            SZDetailRow(label: SZL10n.string("app.dialog.archiveSizeLabel"), value: "—", monospaced: false),
        ]
        let well = SZDetailsWellView(rows: rows, maxWidth: maxWidth)
        sourceDetailsTask = DialogLayout.loadSelectionDetails(for: [sourceArchiveURL]) { [weak well] details in
            if let size = details?.totalFileBytes {
                well?.setValue(DialogLayout.formatFileBytes(size), forRowAt: 1)
            } else {
                well?.setRowHidden(true, at: 1)
            }
        }
        return well
    }

    private func makePathModeOptions() -> [ExtractDialogOption<SZPathMode>] {
        [
            ExtractDialogOption(title: SZL10n.string("extract.fullPathnames"), value: .fullPaths),
            ExtractDialogOption(title: SZL10n.string("extract.noPathnames"), value: .noPaths),
            ExtractDialogOption(title: SZL10n.string("extract.absolutePathnames"), value: .absolutePaths),
        ]
    }

    private func makeOverwriteModeOptions() -> [ExtractDialogOption<SZOverwriteMode>] {
        [
            ExtractDialogOption(title: SZL10n.string("extract.askBeforeOverwrite"), value: .ask),
            ExtractDialogOption(title: SZL10n.string("extract.overwriteWithoutPrompt"), value: .overwrite),
            ExtractDialogOption(title: SZL10n.string("extract.skipExisting"), value: .skip),
            ExtractDialogOption(title: SZL10n.string("extract.autoRename"), value: .rename),
            ExtractDialogOption(title: SZL10n.string("extract.autoRenameExisting"), value: .renameExisting),
        ]
    }
}

extension ExtractDialogController {
    static func quickActionDefaults() -> ExtractQuickActionDefaults {
        ExtractQuickActionDefaults(overwriteMode: DialogPreferences.overwriteMode(defaultValue: .ask),
                                   preserveNtSecurityInfo: DialogPreferences.preserveNtSecurityInfo(),
                                   eliminateDuplicates: DialogPreferences.eliminateDuplicates(),
                                   moveArchiveToTrashAfterExtraction: SZSettings.bool(.moveArchiveToTrashAfterExtraction),
                                   inheritDownloadedFileQuarantine: SZSettings.bool(.inheritDownloadedFileQuarantine))
    }
}
