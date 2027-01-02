import Cocoa

struct CompressDialogResult {
    let settings: SZCompressionSettings
    let archiveURL: URL
}

@MainActor
private final class CompressDialogValidationContext {
    var result: CompressDialogResult?
}

@MainActor
final class CompressDialogController: NSObject, NSTextFieldDelegate, NSComboBoxDelegate {
    @MainActor
    private final class ArchivePathPicker: NSObject {
        private weak var ownerWindow: NSWindow?
        private weak var pathField: NSComboBox?
        private let baseDirectory: URL
        private let defaultFileNameProvider: () -> String

        init(ownerWindow: NSWindow?,
             pathField: NSComboBox,
             baseDirectory: URL,
             defaultFileNameProvider: @escaping () -> String)
        {
            self.ownerWindow = ownerWindow
            self.pathField = pathField
            self.baseDirectory = baseDirectory
            self.defaultFileNameProvider = defaultFileNameProvider
        }

        @objc func browse(_: Any?) {
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.directoryURL = suggestedDirectoryURL()
            panel.nameFieldStringValue = suggestedFileName()

            panel.szBeginSheetOrRunModal(for: ownerWindow) { [weak self] response in
                guard response == .OK, let url = panel.url else {
                    return
                }
                self?.pathField?.stringValue = url.standardizedFileURL.path
            }
        }

        private func suggestedDirectoryURL() -> URL {
            DialogLayout.existingAncestorDirectoryURL(
                for: pathField?.stringValue ?? "",
                relativeTo: baseDirectory,
            )
        }

        private func suggestedFileName() -> String {
            guard let pathField else {
                return defaultFileNameProvider()
            }

            let currentValue = pathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !currentValue.isEmpty else {
                return defaultFileNameProvider()
            }

            return URL(filePath: currentValue, directoryHint: .notDirectory).lastPathComponent
        }
    }

    private static let knownArchiveExtensions: Set<String> = ["7z", "zip", "tar", "gz", "gzip", "bz2", "bzip2", "xz", "wim", "zst", "zstd", "br", "brotli", "liz", "lz4", "lz5", "exe"]
    private static let bundledWindowsSfxAvailable: Bool = Bundle.main.url(forResource: "7z", withExtension: "sfx") != nil
    private static let cachedThreadChoices: [String] = {
        let processorCount = max(1, ProcessInfo.processInfo.processorCount)
        let upperBound = min(max(processorCount * 2, 16), 1 << 14)
        return (1 ... upperBound).map(String.init)
    }()

    private struct ResolvedFormatConfiguration {
        let method: MethodOption?
        let level: Int
        let dictionarySize: UInt64
        let wordSize: UInt32
        let solidMode: Bool
        let threadText: String
        let parameters: String
        let encryption: SZEncryptionMethod
    }

    private let sourceURLs: [URL]
    private let baseDirectory: URL
    private let precomputedSelectionSummary: String?
    private var suggestedBaseName: String
    private let preferenceDefaults: PreferencesStore
    let archivePathHistory: PathHistoryStore
    let supportedFormatInfoByName: [String: SZFormatInfo]
    private var availableFormats: [FormatOption]
    private let hasStoredAdvancedPreferences: Bool

    private var archivePathPicker: ArchivePathPicker?
    private weak var currentDialogWindow: NSWindow?
    private(set) var contentController: CompressDialogContentController?

    private var advancedOptionsState = AdvancedOptionsState(storeSymbolicLinks: false,
                                                            storeHardLinks: false,
                                                            storeAlternateDataStreams: false,
                                                            storeFileSecurity: false,
                                                            preserveSourceAccessTime: false,
                                                            storeModificationTime: AdvancedBoolPairState(isSet: false,
                                                                                                         value: true),
                                                            storeCreationTime: AdvancedBoolPairState(isSet: false,
                                                                                                     value: false),
                                                            storeAccessTime: AdvancedBoolPairState(isSet: false,
                                                                                                   value: false),
                                                            setArchiveTimeToLatestFile: AdvancedBoolPairState(isSet: false,
                                                                                                              value: false),
                                                            timePrecision: AdvancedTimePrecisionState(isSet: false,
                                                                                                      value: .automatic))
    private var advancedOptionsWereCustomized = false

    init(sourceURLs: [URL],
         baseDirectory: URL? = nil,
         selectionSummary: String? = nil,
         singleSourceIsDirectory: Bool? = nil,
         preferenceDefaults: PreferencesStore = SZSharedUserDefaults.defaults)
    {
        let resolvedBaseDirectory = baseDirectory ?? Self.suggestedBaseDirectory(for: sourceURLs)
        let isSingleFile = sourceURLs.count == 1 && singleSourceIsDirectory == false
        let supportedFormatInfoByName = Self.makeSupportedFormatInfoByName()

        self.sourceURLs = sourceURLs
        self.baseDirectory = resolvedBaseDirectory
        precomputedSelectionSummary = selectionSummary
        self.preferenceDefaults = preferenceDefaults
        archivePathHistory = PathHistoryStore(defaults: preferenceDefaults, entriesKey: "FileManager.CompressArchivePathHistory")
        suggestedBaseName = Self.suggestedArchiveBaseName(for: sourceURLs, baseDirectory: resolvedBaseDirectory,
                                                          isSingleFile: isSingleFile)
        self.supportedFormatInfoByName = supportedFormatInfoByName
        availableFormats = Self.makeAvailableFormats(supportedFormatInfoByName: supportedFormatInfoByName,
                                                     isSingleFile: isSingleFile)
        hasStoredAdvancedPreferences = DialogPreferences.hasStoredAdvancedOptions(defaults: preferenceDefaults)

        super.init()
    }

    @discardableResult
    func prepareContentController() -> CompressDialogContentController {
        let initialState = makeInitialDialogState()
        let contentController = CompressDialogContentController(owner: self,
                                                                initialState: initialState,
                                                                availableFormats: availableFormats)
        self.contentController = contentController
        advancedOptionsState = initialState.advancedOptions
        advancedOptionsWereCustomized = hasStoredAdvancedPreferences

        contentController.setThreadText(initialState.threadText)
        contentController.selectSolidMode(initialState.solidMode)
        reloadFormatDependentControls(preferredLevel: initialState.level,
                                      preferredMethodName: initialState.method?.methodName,
                                      preferredDictionarySize: initialState.dictionarySize,
                                      preferredWordSize: initialState.wordSize,
                                      preferredEncryption: initialState.encryption)
        contentController.updatePasswordVisibilityUI()
        return contentController
    }

    func commitCurrentSelectionForTesting() throws -> CompressDialogResult {
        guard let contentController else {
            preconditionFailure("prepareContentController() must be called before committing selection.")
        }
        let state = contentController.currentState(advancedOptions: advancedOptionsState)
        let result = try makeResultBuilder().build(from: state)
        recordPreferences(from: state)
        return result
    }

    private func recordPreferences(from state: CompressDialogState) {
        DialogPreferences.record(format: state.formatName,
                                 updateMode: state.updateMode,
                                 pathMode: state.pathMode,
                                 openSharedFiles: state.openSharedFiles,
                                 deleteAfterCompression: state.deleteAfterCompression,
                                 encryptNames: state.desiredEncryptFileNames,
                                 showPassword: state.showPassword,
                                 memoryUsage: state.memoryUsageSpec,
                                 defaults: preferenceDefaults)
        DialogPreferences.recordFormatPreferences(
            DialogPreferences.FormatPreferences(level: state.level,
                                                methodName: state.method?.methodName,
                                                dictionarySize: state.dictionarySize,
                                                wordSize: state.wordSize,
                                                solidMode: state.solidMode,
                                                threadText: Self.normalizedThreadText(state.threadText),
                                                parameters: state.parameters.trimmingCharacters(in: .whitespacesAndNewlines),
                                                encryption: state.encryption),
            forFormatName: state.formatName,
            defaults: preferenceDefaults,
        )
        DialogPreferences.recordAdvancedOptions(state.advancedOptions,
                                                defaults: preferenceDefaults)
    }

    func runModal(for parentWindow: NSWindow?) async -> CompressDialogResult? {
        guard !availableFormats.isEmpty else {
            szPresentMessage(title: SZL10n.string("app.archive.error.failedToInitCodecs"),
                             style: .warning,
                             for: parentWindow)
            return nil
        }

        let resultBuilder = makeResultBuilder()
        let validationContext = CompressDialogValidationContext()

        do {
            let contentController = prepareContentController()
            let selectionSummary = precomputedSelectionSummary
                ?? DialogLayout.synchronousSelectionSummary(for: sourceURLs)
            let subtitle = CompressDialogLayout.makeSubtitleRow(sourcePath: baseDirectory.path,
                                                                selectionSummary: selectionSummary,
                                                                width: contentController.preferredContentWidth)

            let controller = SZModalDialogController(style: .form,
                                                     title: SZL10n.string("compress.title"),
                                                     subtitleView: subtitle.view,
                                                     actions: [
                                                         SZDialogAction(title: SZL10n.string("common.cancel"),
                                                                        roles: .cancel),
                                                         SZDialogAction(title: SZL10n.string("toolbar.add"),
                                                                        roles: .default),
                                                     ],
                                                     accessoryView: contentController.accessoryView,
                                                     footerAccessoryView: contentController.footerAccessoryView,
                                                     preferredFirstResponder: contentController.preferredFirstResponder)
            currentDialogWindow = controller.window
            let detailsTask: Task<Void, Never>? = if precomputedSelectionSummary == nil, let summary = subtitle.summary {
                DialogLayout.loadSelectionDetails(for: sourceURLs) { [weak self, weak summary] details in
                    guard let details, let summary else { return }
                    summary.stringValue = DialogLayout.selectionSummary(details)
                    if details.fileCount == 1, details.folderCount == 0 {
                        self?.enableSingleFileFormats()
                    }
                }
            } else {
                nil
            }

            let picker = ArchivePathPicker(ownerWindow: controller.window,
                                           pathField: contentController.archivePathField,
                                           baseDirectory: baseDirectory)
            { [weak self] in
                self?.suggestedArchiveFileName() ?? "Archive.7z"
            }
            archivePathPicker = picker
            contentController.setBrowseButtonTarget(picker,
                                                    action: #selector(ArchivePathPicker.browse(_:)))

            controller.shouldFinishHandler = { [weak self] buttonIndex in
                guard buttonIndex == 1 else {
                    return true
                }

                guard let self else {
                    return false
                }

                let state = contentController.currentState(advancedOptions: advancedOptionsState)

                do {
                    let result = try resultBuilder.build(from: state)
                    archivePathHistory.record(result.archiveURL.path)
                    recordPreferences(from: state)
                    validationContext.result = result
                    return true
                } catch {
                    szPresentError(error, for: controller.window)
                    return false
                }
            }

            defer {
                detailsTask?.cancel()
                controller.shouldFinishHandler = nil
                archivePathPicker = nil
                currentDialogWindow = nil
                self.contentController = nil
            }

            guard await controller.modalResult(for: parentWindow) == 1 else {
                return nil
            }

            return validationContext.result
        }
    }

    /// A nested application-modal dialog blocks the form without appearing in attachedSheet.
    private var isBlockedByModalWindow: Bool {
        guard let currentDialogWindow, let modal = NSApp.modalWindow else { return false }
        return modal !== currentDialogWindow
    }

    /// Unknown sources start with the multi-item formats and an unstripped name.
    /// Only adopt the single-file defaults if the user hasn't started editing them.
    func enableSingleFileFormats() {
        guard let contentController, let format = selectedFormatOption() else { return }
        let initial = contentController.initialState
        let usesDefaults = currentDialogWindow?.attachedSheet == nil && !isBlockedByModalWindow
            && contentController.currentState(advancedOptions: advancedOptionsState) == initial
        suggestedBaseName = Self.suggestedArchiveBaseName(for: sourceURLs, baseDirectory: baseDirectory,
                                                          isSingleFile: true)
        availableFormats = Self.makeAvailableFormats(supportedFormatInfoByName: supportedFormatInfoByName,
                                                     isSingleFile: true)
        let selectedName = if usesDefaults {
            DialogPreferences.format(defaultValue: initial.formatName,
                                     allowedValues: availableFormats.map(\.codecName), defaults: preferenceDefaults)
        } else {
            format.codecName
        }
        contentController.setAvailableFormats(availableFormats, selecting: selectedName)
        if usesDefaults {
            contentController.setArchivePath(defaultArchiveURL(for: selectedName).path)
            if selectedName != format.codecName { formatChanged(nil) }
        }
    }

    private func makeResultBuilder() -> CompressDialogResultBuilder {
        CompressDialogResultBuilder(
            supportsSFX: { [self] format, method in
                supportsSFX(for: format, method: method)
            },
            hasBundledSFX: Self.hasBundledWindowsSfxModule,
            resolveArchiveURL: { [self] archivePath, format, createSFX in
                try resolveArchiveURL(from: archivePath,
                                      format: format,
                                      createSFX: createSFX)
            },
            parseThreadCount: { [self] text in
                try parseThreadCount(text)
            },
            validatePassword: { [self] password, confirmation, format, encryption in
                try validatePassword(password,
                                     confirmation: confirmation,
                                     for: format,
                                     encryption: encryption)
            },
            effectiveAdvancedOptions: { [self] format, method, baseState in
                effectiveAdvancedOptions(for: format,
                                         method: method,
                                         baseState: baseState)
            },
            applyAdvancedOptions: { [self] state, capabilities, settings in
                applyAdvancedOptions(state,
                                     capabilities: capabilities,
                                     to: settings)
            },
        )
    }

    func controlTextDidChange(_ obj: Notification) {
        if contentController?.isThreadField(obj.object) == true {
            refreshCompressionEstimateSummary()
        }
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let comboBox = notification.object as? NSComboBox else {
            return
        }

        if contentController?.isThreadField(comboBox) == true {
            // AppKit posts the selection notification before replacing the editor's text.
            szAfterModalEvent { [weak self] in self?.refreshCompressionEstimateSummary() }
            return
        }

        refreshOptionAvailability()
    }

    @objc func formatChanged(_: Any?) {
        let format = selectedFormatOption()
        let configuration = format.map(resolvedFormatConfiguration(for:))
        contentController?.setThreadText(configuration?.threadText ?? "Auto")
        contentController?.selectSolidMode(configuration?.solidMode ?? false)
        contentController?.setParameters(configuration?.parameters ?? defaultParameters(for: format))
        updateArchivePathExtension()
        reloadFormatDependentControls(preferredLevel: configuration?.level,
                                      preferredMethodName: configuration?.method?.methodName,
                                      preferredDictionarySize: configuration?.dictionarySize,
                                      preferredWordSize: configuration?.wordSize,
                                      preferredEncryption: configuration?.encryption)

        if !advancedOptionsWereCustomized,
           !hasStoredAdvancedPreferences,
           let format
        {
            advancedOptionsState = defaultAdvancedOptionsState(for: format,
                                                               methodName: selectedMethodOption()?.methodName)
            refreshAdvancedOptionsSummary()
        }
    }

    @objc func methodChanged(_: Any?) {
        reloadFormatDependentControls(preferredLevel: nil,
                                      preferredMethodName: selectedMethodOption()?.methodName,
                                      preferredDictionarySize: selectedDictionaryOption()?.value,
                                      preferredWordSize: selectedWordOption()?.value,
                                      preferredEncryption: selectedEncryptionOption()?.value)

        if !advancedOptionsWereCustomized,
           !hasStoredAdvancedPreferences,
           let format = selectedFormatOption()
        {
            advancedOptionsState = defaultAdvancedOptionsState(for: format,
                                                               methodName: selectedMethodOption()?.methodName)
            refreshAdvancedOptionsSummary()
        }
    }

    @objc func showPasswordToggled(_: Any?) {
        contentController?.updatePasswordVisibilityUI()
    }

    @objc func encryptNamesToggled(_ sender: NSButton) {
        contentController?.desiredEncryptFileNames = sender.state == .on
    }

    @objc func compressionSettingsChanged(_: Any?) {
        contentController?.refreshCompressionSettings(dependencies: makeContentRefreshDependencies())
    }

    @objc func levelSliderChanged(_: Any?) {
        if contentController?.applyLevelSliderSelection() == true {
            contentController?.refreshCompressionSettings(dependencies: makeContentRefreshDependencies())
        }
    }

    @objc func createSFXToggled(_: Any?) {
        updateArchivePathExtension()
        refreshOptionAvailability()
    }

    @objc func showAdvancedOptions(_: Any?) {
        guard !isBlockedByModalWindow, let parent = szAvailableDialogHost(currentDialogWindow),
              let format = selectedFormatOption() else { return }
        makeAdvancedOptionsPresenter().present(on: parent, for: format,
                                               method: selectedMethodOption(), initialState: advancedOptionsState)
        { [weak self] updatedState in
            guard let self else { return }
            advancedOptionsState = updatedState
            advancedOptionsWereCustomized = true
            refreshAdvancedOptionsSummary()
        }
    }

    private func makeAdvancedOptionsPresenter() -> CompressDialogAdvancedOptionsPresenter {
        CompressDialogAdvancedOptionsPresenter(
            baseAdvancedOptionsCapabilities: { [self] format, methodName in
                baseAdvancedOptionsCapabilities(for: format,
                                                methodName: methodName)
            },
            adjustedAdvancedOptionsCapabilities: { [self] capabilities, timePrecision, format, methodName in
                adjustedAdvancedOptionsCapabilities(capabilities,
                                                    timePrecision: timePrecision,
                                                    format: format,
                                                    methodName: methodName)
            },
            effectiveAdvancedOptions: { [self] format, method, baseState in
                effectiveAdvancedOptions(for: format,
                                         method: method,
                                         baseState: baseState)
            },
            makeTimePrecisionOptions: { [self] capabilities in
                makeTimePrecisionOptions(for: capabilities)
            },
        )
    }

    private func makeContentRefreshDependencies() -> CompressDialogContentRefreshDependencies {
        CompressDialogContentRefreshDependencies(
            levelOptions: { [self] format, method in
                levelOptions(for: format, method: method)
            },
            defaultLevel: { [self] formatName, methodName in
                defaultLevel(for: formatName, methodName: methodName)
            },
            defaultLevelIndex: { [self] format, method in
                defaultLevelIndex(for: format, method: method)
            },
            supportsSFX: { [self] format, method in
                supportsSFX(for: format, method: method)
            },
            compressionResourceEstimate: { [self] format, method, level, dictionarySize, threadText, memoryUsageSpec in
                compressionResourceEstimate(for: format,
                                            method: method,
                                            level: level,
                                            dictionarySize: dictionarySize,
                                            threadText: threadText,
                                            memoryUsageSpec: memoryUsageSpec)
            },
            refreshAdvancedOptionsSummary: { [self] in
                refreshAdvancedOptionsSummary()
            },
        )
    }

    private func reloadFormatDependentControls(preferredLevel: Int?,
                                               preferredMethodName: String?,
                                               preferredDictionarySize: UInt64?,
                                               preferredWordSize: UInt32?,
                                               preferredEncryption: SZEncryptionMethod?)
    {
        guard let contentController else { return }
        if contentController.reloadFormatDependentControls(preferredLevel: preferredLevel,
                                                           preferredMethodName: preferredMethodName,
                                                           preferredDictionarySize: preferredDictionarySize,
                                                           preferredWordSize: preferredWordSize,
                                                           preferredEncryption: preferredEncryption,
                                                           dependencies: makeContentRefreshDependencies())
        {
            updateArchivePathExtension()
        }
    }

    private func refreshOptionAvailability() {
        guard let contentController else { return }
        if contentController.refreshOptionAvailability(dependencies: makeContentRefreshDependencies()) {
            updateArchivePathExtension()
        }
    }

    private func refreshCompressionEstimateSummary() {
        contentController?.refreshCompressionEstimateSummary(dependencies: makeContentRefreshDependencies())
    }

    private func resolvedFormatConfiguration(for format: FormatOption) -> ResolvedFormatConfiguration {
        let saved = DialogPreferences.formatPreferences(forFormatName: format.codecName,
                                                        defaults: preferenceDefaults)
        let method: MethodOption? = if format.methods.isEmpty {
            nil
        } else if let savedMethodName = saved?.methodName,
                  let matchedMethod = format.methods.first(where: { $0.methodName == savedMethodName })
        {
            matchedMethod
        } else {
            format.methods.first
        }

        let availableLevels = levelOptions(for: format, method: method)
        let level: Int = if let savedLevel = saved?.level,
                            availableLevels.contains(where: { $0.levelValue == savedLevel })
        {
            savedLevel
        } else {
            defaultLevel(for: format.codecName, methodName: method?.methodName)
        }

        let availableDictionaries = method?.dictionaryOptions ?? []
        let dictionarySize: UInt64 = if let savedDictionary = saved?.dictionarySize,
                                        availableDictionaries.contains(where: { $0.value == savedDictionary })
        {
            savedDictionary
        } else {
            0
        }

        let availableWords = method?.wordOptions ?? []
        let wordSize: UInt32 = if let savedWord = saved?.wordSize,
                                  availableWords.contains(where: { $0.value == savedWord })
        {
            savedWord
        } else {
            0
        }

        let solidMode = format.supportsSolid ? (saved?.solidMode ?? true) : false

        let threadText: String = if format.supportsThreads, let savedThread = saved?.threadText {
            {
                let normalized = Self.normalizedThreadText(savedThread)
                return ((try? parseThreadCount(normalized)) != nil) ? normalized : "Auto"
            }()
        } else {
            "Auto"
        }

        let parameters = saved?.parameters.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? defaultParameters(for: format)

        let encryption: SZEncryptionMethod = if format.encryptionOptions.isEmpty {
            .none
        } else if let savedEncryption = saved?.encryption,
                  format.encryptionOptions.contains(where: { $0.value == savedEncryption })
        {
            savedEncryption
        } else {
            format.encryptionOptions[0].value
        }

        return ResolvedFormatConfiguration(method: method,
                                           level: level,
                                           dictionarySize: dictionarySize,
                                           wordSize: wordSize,
                                           solidMode: solidMode,
                                           threadText: threadText,
                                           parameters: parameters,
                                           encryption: encryption)
    }

    private func makeInitialDialogState() -> CompressDialogState {
        let allowedFormats = availableFormats.map(\.codecName)
        let selectedFormatName = DialogPreferences.format(defaultValue: availableFormats[0].codecName,
                                                          allowedValues: allowedFormats,
                                                          defaults: preferenceDefaults)
        let format = formatOption(named: selectedFormatName) ?? availableFormats[0]
        let configuration = resolvedFormatConfiguration(for: format)
        let advancedOptions = DialogPreferences.advancedOptions(
            defaults: defaultAdvancedOptionsState(for: format,
                                                  methodName: configuration.method?.methodName),
            store: preferenceDefaults,
        )

        return CompressDialogState(archivePath: defaultArchiveURL(for: selectedFormatName).path,
                                   format: format,
                                   level: configuration.level,
                                   method: configuration.method,
                                   dictionarySize: configuration.dictionarySize,
                                   wordSize: configuration.wordSize,
                                   solidMode: configuration.solidMode,
                                   threadText: configuration.threadText,
                                   splitVolumes: "",
                                   parameters: configuration.parameters,
                                   updateMode: DialogPreferences.updateMode(defaultValue: .add,
                                                                            defaults: preferenceDefaults),
                                   pathMode: DialogPreferences.pathMode(defaultValue: .relativePaths,
                                                                        defaults: preferenceDefaults),
                                   encryption: configuration.encryption,
                                   password: "",
                                   confirmation: "",
                                   desiredEncryptFileNames: DialogPreferences.encryptNames(defaults: preferenceDefaults),
                                   createSFX: false,
                                   excludeMacResourceFiles: SZSettings.bool(.excludeMacResourceFilesByDefault),
                                   excludeOfficeLockFiles: SZSettings.bool(.excludeOfficeLockFilesByDefault),
                                   memoryUsageSpec: DialogPreferences.memoryUsage(defaults: preferenceDefaults),
                                   openSharedFiles: DialogPreferences.openSharedFiles(defaults: preferenceDefaults),
                                   deleteAfterCompression: DialogPreferences.deleteAfterCompression(defaults: preferenceDefaults),
                                   advancedOptions: advancedOptions,
                                   showPassword: DialogPreferences.showPassword(defaults: preferenceDefaults))
    }

    private func validatePassword(_ password: String,
                                  confirmation: String,
                                  for format: FormatOption,
                                  encryption: SZEncryptionMethod) throws -> String?
    {
        guard !password.isEmpty || !confirmation.isEmpty else {
            return nil
        }

        if format.codecName == "zip" {
            guard password.canBeConverted(to: .ascii) else {
                throw CompressDialogValidationError(message: SZL10n.string("password.useAscii"))
            }

            if encryption == .AES256, password.utf8.count > 99 {
                throw CompressDialogValidationError(message: SZL10n.string("password.tooLong"))
            }
        }

        guard password == confirmation else {
            throw CompressDialogValidationError(message: SZL10n.string("password.passwordsMismatch"))
        }

        return password
    }

    private func parseThreadCount(_ text: String) throws -> UInt32 {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.isAutomaticThreadText(trimmed) else {
            return 0
        }

        guard let value = UInt32(trimmed), value > 0 else {
            throw CompressDialogValidationError(message: SZL10n.string("app.compress.error.invalidThreadCount"))
        }

        return value
    }

    private func resolveArchiveURL(from archivePath: String,
                                   format: FormatOption,
                                   createSFX: Bool) throws -> URL
    {
        let trimmedPath = archivePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPath = normalizedArchivePath(from: trimmedPath,
                                                   format: format,
                                                   createSFX: createSFX)
        let standardizedURL = szStandardizedFileURL(fromUserPath: normalizedPath,
                                                    relativeTo: baseDirectory,
                                                    directoryHint: .notDirectory)
        guard !standardizedURL.lastPathComponent.isEmpty else {
            throw CompressDialogValidationError(message: SZL10n.string("app.compress.error.enterArchivePath"))
        }

        let parentDirectory = standardizedURL.deletingLastPathComponent()
        switch FileManager.default.szExistingItemKind(at: parentDirectory) {
        case nil:
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: parentDirectory.path])
        case .nonDirectory:
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR), userInfo: [NSFilePathErrorKey: parentDirectory.path])
        case .directory:
            break
        }

        if FileManager.default.szDirectoryExists(at: standardizedURL) {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EISDIR), userInfo: [NSFilePathErrorKey: standardizedURL.path])
        }

        return standardizedURL
    }

    private func normalizedArchivePath(from archivePath: String,
                                       format: FormatOption,
                                       createSFX: Bool) -> String
    {
        let trimmedPath = archivePath.isEmpty
            ? defaultArchiveURL(for: format.codecName, createSFX: createSFX).path
            : archivePath
        let targetExtension = archiveExtension(for: format, createSFX: createSFX)
        let nameStart = trimmedPath.lastIndex(of: "/").map { trimmedPath.index(after: $0) } ?? trimmedPath.startIndex
        guard let dotIndex = trimmedPath[nameStart...].lastIndex(of: "."),
              dotIndex > nameStart,
              trimmedPath.index(after: dotIndex) < trimmedPath.endIndex
        else {
            return "\(trimmedPath).\(targetExtension)"
        }

        let existingExtension = trimmedPath[trimmedPath.index(after: dotIndex)...].lowercased()
        if existingExtension == targetExtension.lowercased() {
            return trimmedPath
        }

        if Self.knownArchiveExtensions.contains(existingExtension) {
            return "\(trimmedPath[..<dotIndex]).\(targetExtension)"
        }

        return "\(trimmedPath).\(targetExtension)"
    }

    private func updateArchivePathExtension() {
        guard let contentController,
              let format = selectedFormatOption()
        else {
            return
        }

        contentController.setArchivePath(normalizedArchivePath(from: contentController.archivePath,
                                                               format: format,
                                                               createSFX: effectiveCreateSFXState(for: format,
                                                                                                  method: selectedMethodOption())))
    }

    private func selectedFormatOption() -> FormatOption? {
        contentController?.selectedFormatOption()
    }

    private func selectedMethodOption() -> MethodOption? {
        contentController?.selectedMethodOption()
    }

    private func selectedDictionaryOption() -> Option<UInt64>? {
        contentController?.selectedDictionaryOption()
    }

    private func selectedWordOption() -> Option<UInt32>? {
        contentController?.selectedWordOption()
    }

    private func selectedEncryptionOption() -> Option<SZEncryptionMethod>? {
        contentController?.selectedEncryptionOption()
    }

    private func supportsSFX(for format: FormatOption?,
                             method: MethodOption?) -> Bool
    {
        guard let format,
              format.codecName.caseInsensitiveCompare("7z") == .orderedSame,
              Self.hasBundledWindowsSfxModule()
        else {
            return false
        }

        guard let method else {
            return true
        }

        switch method.methodName.lowercased() {
        case "copy", "lzma", "lzma2", "ppmd":
            return true
        #if SHICHIZIP_ZS_VARIANT
            case "flzma2", "zstd":
                return true
        #endif
        default:
            return false
        }
    }

    private func effectiveCreateSFXState(for format: FormatOption? = nil,
                                         method: MethodOption? = nil) -> Bool
    {
        contentController?.effectiveCreateSFXState(for: format,
                                                   method: method,
                                                   supportsSFX: { [self] format, method in
                                                       supportsSFX(for: format, method: method)
                                                   }) ?? false
    }

    private func archiveExtension(for format: FormatOption,
                                  createSFX: Bool) -> String
    {
        createSFX ? "exe" : format.defaultExtension
    }

    private func defaultArchiveURL(for formatName: String,
                                   createSFX: Bool = false) -> URL
    {
        let format = formatOption(named: formatName) ?? availableFormats[0]
        let extensionName = archiveExtension(for: format, createSFX: createSFX)
        return baseDirectory.appending(component: "\(suggestedBaseName).\(extensionName)", directoryHint: .notDirectory)
    }

    private func suggestedArchiveFileName() -> String {
        let format = selectedFormatOption() ?? availableFormats[0]
        let extensionName = archiveExtension(for: format,
                                             createSFX: effectiveCreateSFXState(for: format,
                                                                                method: selectedMethodOption()))
        return "\(suggestedBaseName).\(extensionName)"
    }

    private func formatOption(named formatName: String) -> FormatOption? {
        availableFormats.first { $0.codecName == formatName }
    }

    private func levelOptions(for format: FormatOption,
                              method: MethodOption?) -> [LevelOption]
    {
        method?.levelOptions ?? format.levelOptions
    }

    private func defaultLevel(for formatName: String,
                              methodName: String? = nil) -> Int
    {
        let format = formatOption(named: formatName) ?? availableFormats[0]
        let method = methodName.flatMap { name in
            format.methods.first(where: { $0.methodName == name })
        } ?? format.methods.first
        let levelOptions = levelOptions(for: format,
                                        method: method)
        return levelOptions[defaultLevelIndex(for: format,
                                              method: method)].levelValue
    }

    private func defaultLevelIndex(for format: FormatOption,
                                   method: MethodOption? = nil) -> Int
    {
        let levelOptions = levelOptions(for: format,
                                        method: method)
        if let defaultIndex = levelOptions.firstIndex(where: { $0.isDefault }) {
            return defaultIndex
        }
        guard !levelOptions.isEmpty else { return 0 }
        return min(levelOptions.count / 2, levelOptions.count - 1)
    }

    private func defaultParameters(for format: FormatOption?) -> String {
        _ = format
        return ""
    }

    private static func hasBundledWindowsSfxModule() -> Bool {
        bundledWindowsSfxAvailable
    }

    private func refreshAdvancedOptionsSummary() {
        guard let contentController,
              let format = selectedFormatOption()
        else {
            contentController?.setAdvancedOptionsSummary("")
            return
        }

        let effectiveOptions = effectiveAdvancedOptions(for: format,
                                                        method: selectedMethodOption(),
                                                        baseState: advancedOptionsState)
        contentController.setAdvancedOptionsSummary(advancedOptionsSummary(for: effectiveOptions.state,
                                                                           capabilities: effectiveOptions.capabilities))
    }

    private func compressionResourceEstimate(for format: FormatOption,
                                             method: MethodOption?,
                                             level: Int,
                                             dictionarySize: UInt64,
                                             threadText: String?,
                                             memoryUsageSpec: String) -> CompressionResourceEstimate
    {
        let settings = SZCompressionSettings()
        settings.format = format.format
        settings.levelValue = level
        settings.method = method?.enumValue ?? .LZMA2
        settings.methodName = method?.methodName
        settings.dictionarySize = dictionarySize
        settings.memoryUsage = memoryUsageSpec.isEmpty ? nil : Self.normalizedMemoryUsageSpec(memoryUsageSpec)

        if let threadText,
           let explicitThreadCount = try? parseThreadCount(threadText),
           explicitThreadCount > 0
        {
            settings.numThreads = explicitThreadCount
        } else {
            settings.numThreads = 0
        }

        let estimate = SZArchive.compressionResourceEstimate(for: settings)
        return CompressionResourceEstimate(
            compressionMemory: estimate.compressionMemoryIsDefined ? estimate.compressionMemory : nil,
            decompressionMemory: estimate.decompressionMemoryIsDefined ? estimate.decompressionMemory : nil,
            memoryUsageLimit: estimate.memoryUsageLimitIsDefined ? estimate.memoryUsageLimit : nil,
            resolvedDictionarySize: estimate.resolvedDictionarySizeIsDefined ? estimate.resolvedDictionarySize : nil,
            resolvedWordSize: estimate.resolvedWordSizeIsDefined ? estimate.resolvedWordSize : nil,
            resolvedNumThreads: estimate.resolvedNumThreadsIsDefined ? estimate.resolvedNumThreads : nil,
        )
    }

    private static func isAutomaticThreadText(_ text: String) -> Bool {
        text.lowercased() == "auto"
    }

    static func normalizedThreadText(_ text: String) -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return isAutomaticThreadText(normalized) ? "Auto" : normalized
    }

    private static func suggestedBaseDirectory(for sourceURLs: [URL]) -> URL {
        guard let firstURL = sourceURLs.first else {
            return FileManager.default.homeDirectoryForCurrentUser
        }

        let firstParent = firstURL.deletingLastPathComponent()
        guard sourceURLs.count > 1 else { return firstParent }
        var commonComponents = firstParent.pathComponents[...]
        for sourceURL in sourceURLs.dropFirst() {
            let components = sourceURL.deletingLastPathComponent().pathComponents
            let prefixLength = zip(commonComponents, components).lazy.prefix(while: ==).count
            commonComponents = commonComponents.prefix(prefixLength)
            if commonComponents.count == 1 { break }
        }

        guard !commonComponents.isEmpty else {
            return FileManager.default.homeDirectoryForCurrentUser
        }

        return URL(filePath: "/" + commonComponents.dropFirst().joined(separator: "/"), directoryHint: .isDirectory)
    }

    private static func suggestedArchiveBaseName(for sourceURLs: [URL],
                                                 baseDirectory: URL,
                                                 isSingleFile: Bool) -> String
    {
        guard let firstURL = sourceURLs.first else {
            return "Archive"
        }

        let baseName: String
        if sourceURLs.count == 1 {
            let fileName = firstURL.lastPathComponent
            if isSingleFile, let dotIndex = fileName.firstIndex(of: "."),
               !fileName[fileName.index(after: dotIndex)...].contains(".")
            {
                baseName = String(fileName[..<dotIndex])
            } else {
                baseName = fileName
            }
        } else {
            let folderName = baseDirectory.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            baseName = folderName.isEmpty ? "Archive" : folderName
        }

        let sanitizedBaseName = sanitizeFileName(baseName)
        return uniquedSuggestedBaseName(sanitizedBaseName, sourceURLs: sourceURLs)
    }

    private static func sanitizeFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidCharacters = CharacterSet(charactersIn: "/:")
        let sanitized = trimmed.unicodeScalars.map { invalidCharacters.contains($0) ? "_" : String($0) }.joined()
        return sanitized.isEmpty ? "Archive" : sanitized
    }

    private static func uniquedSuggestedBaseName(_ baseName: String,
                                                 sourceURLs: [URL]) -> String
    {
        let selectedArchiveBaseNames = Set(sourceURLs.lazy.compactMap { url -> String? in
            guard knownArchiveExtensions.contains(url.pathExtension.lowercased()) else {
                return nil
            }
            return url.deletingPathExtension().lastPathComponent.lowercased()
        })

        guard selectedArchiveBaseNames.contains(baseName.lowercased()) else {
            return baseName
        }

        var suffix = 2
        while selectedArchiveBaseNames.contains("\(baseName)_\(suffix)".lowercased()) {
            suffix += 1
        }
        return "\(baseName)_\(suffix)"
    }

    static func threadChoices() -> [String] {
        cachedThreadChoices
    }
}
