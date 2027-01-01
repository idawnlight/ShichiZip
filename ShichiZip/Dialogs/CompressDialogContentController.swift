import Cocoa

@MainActor
extension CompressDialogController {
    @MainActor
    final class CompressDialogContentController {
        let accessoryView: NSView
        let footerAccessoryView: NSView
        let preferredContentWidth: CGFloat
        private let controls: CompressDialogControls
        let initialState: CompressDialogState
        var desiredEncryptFileNames: Bool
        private var availableFormats: [FormatOption]

        var preferredFirstResponder: NSView {
            controls.archivePathField
        }

        var archivePathField: NSComboBox {
            controls.archivePathField
        }

        var levelSlider: NSSlider {
            controls.levelSlider
        }

        init(owner: CompressDialogController,
             initialState: CompressDialogState,
             availableFormats: [FormatOption])
        {
            self.initialState = initialState
            desiredEncryptFileNames = initialState.desiredEncryptFileNames
            self.availableFormats = availableFormats

            let (left, right) = CompressDialogLayout.columns()
            let width = left.width + 2 * CompressDialogController.columnSeparatorInset + 1 + right.width
            preferredContentWidth = width
            let controls = CompressDialogControls(owner: owner, state: initialState, left: left, right: right)
            self.controls = controls
            let output = controls.makeOutputSection(owner: owner, path: initialState.archivePath, width: width)
            let compression = left.stack(
                controls.makeCompressionSection(left),
                controls.makeVolumesSection(left, state: initialState),
                controls.makePerformanceSection(left, owner: owner, state: initialState),
            )
            let options = right.stack(
                controls.makeUpdateSection(right, state: initialState),
                controls.makeFileOptionsSection(right),
                controls.makeEncryptionSection(right),
            )
            accessoryView = CompressDialogLayout.makeContentView(output: output, left: compression, right: options, width: width)
            footerAccessoryView = controls.makeAdvancedOptionsFooter(owner: owner)
            setAvailableFormats(availableFormats, selecting: initialState.formatName)

            var passwordWasEmpty = initialState.password.isEmpty
            controls.passwordField.textDidChangeHandler = { [weak self] value in
                guard value.isEmpty != passwordWasEmpty else { return }
                passwordWasEmpty = value.isEmpty
                self?.refreshEncryptNamesAvailability()
            }
        }

        func currentState(advancedOptions: AdvancedOptionsState) -> CompressDialogState {
            CompressDialogState(archivePath: controls.archivePathField.stringValue,
                                format: selectedFormatOption() ?? initialState.format,
                                level: selectedLevelOption()?.levelValue ?? initialState.level,
                                method: selectedMethodOption(),
                                dictionarySize: selectedDictionaryOption()?.value ?? 0,
                                wordSize: selectedWordOption()?.value ?? 0,
                                solidMode: selectedSolidOption()?.value ?? initialState.solidMode,
                                threadText: CompressDialogController.normalizedThreadText(currentThreadText()),
                                splitVolumes: controls.splitVolumesField.stringValue,
                                parameters: controls.parametersField.stringValue,
                                updateMode: selectedUpdateModeOption()?.value ?? initialState.updateMode,
                                pathMode: selectedPathModeOption()?.value ?? initialState.pathMode,
                                encryption: selectedEncryptionOption()?.value ?? .none,
                                password: currentPasswordValue(),
                                confirmation: currentConfirmationValue(),
                                desiredEncryptFileNames: desiredEncryptFileNames,
                                createSFX: controls.createSFXCheckbox.state == .on,
                                excludeMacResourceFiles: controls.excludeMacResourceFilesCheckbox.state == .on,
                                excludeOfficeLockFiles: controls.excludeOfficeLockFilesCheckbox.state == .on,
                                memoryUsageSpec: selectedMemoryUsageSpecValue(),
                                openSharedFiles: controls.openSharedCheckbox.state == .on,
                                deleteAfterCompression: controls.deleteAfterCheckbox.state == .on,
                                advancedOptions: advancedOptions,
                                showPassword: controls.showPasswordCheckbox.state == .on)
        }

        private var encryptionAvailable: Bool {
            (selectedEncryptionOption()?.value ?? .none) != .none
        }

        func currentPasswordValue() -> String {
            encryptionAvailable ? controls.passwordField.stringValue : ""
        }

        func currentConfirmationValue() -> String {
            encryptionAvailable ? controls.confirmationField.stringValue : ""
        }

        func currentThreadText() -> String {
            let field = controls.threadField
            // The combo box can keep its old selected index after the user has typed over it.
            let text = field.currentEditor()?.string ?? field.stringValue
            if field.indexOfSelectedItem == 0, text == field.itemObjectValue(at: 0) as? String {
                return "Auto"
            }
            return text
        }

        func selectedFormatOption() -> FormatOption? {
            let index = controls.formatPopup.indexOfSelectedItem
            guard availableFormats.indices.contains(index) else { return availableFormats.first }
            return availableFormats[index]
        }

        func selectedLevelOption() -> LevelOption? {
            guard let format = selectedFormatOption() else {
                return nil
            }
            let levelOptions = selectedMethodOption()?.levelOptions ?? format.levelOptions
            let index = controls.levelPopup.indexOfSelectedItem
            guard levelOptions.indices.contains(index) else {
                return levelOptions.first
            }
            return levelOptions[index]
        }

        func selectedMethodOption() -> MethodOption? {
            guard let format = selectedFormatOption(),
                  !format.methods.isEmpty
            else {
                return nil
            }
            let index = controls.methodPopup.indexOfSelectedItem
            guard format.methods.indices.contains(index) else {
                return format.methods.first
            }
            return format.methods[index]
        }

        func selectedDictionaryOption() -> Option<UInt64>? {
            guard let method = selectedMethodOption(),
                  !method.dictionaryOptions.isEmpty
            else {
                return nil
            }
            let index = controls.dictionaryPopup.indexOfSelectedItem
            guard method.dictionaryOptions.indices.contains(index) else {
                return method.dictionaryOptions.first
            }
            return method.dictionaryOptions[index]
        }

        func selectedWordOption() -> Option<UInt32>? {
            guard let method = selectedMethodOption(),
                  !method.wordOptions.isEmpty
            else {
                return nil
            }
            let index = controls.wordPopup.indexOfSelectedItem
            guard method.wordOptions.indices.contains(index) else {
                return method.wordOptions.first
            }
            return method.wordOptions[index]
        }

        func selectedSolidOption() -> Option<Bool>? {
            let index = controls.solidPopup.indexOfSelectedItem
            guard CompressDialogController.solidOptions.indices.contains(index) else {
                return CompressDialogController.solidOptions.first
            }
            return CompressDialogController.solidOptions[index]
        }

        func selectedUpdateModeOption() -> Option<SZCompressionUpdateMode>? {
            let index = controls.updateModePopup.indexOfSelectedItem
            guard CompressDialogController.updateModeOptions.indices.contains(index) else {
                return CompressDialogController.updateModeOptions.first
            }
            return CompressDialogController.updateModeOptions[index]
        }

        func selectedPathModeOption() -> Option<SZCompressionPathMode>? {
            let index = controls.pathModePopup.indexOfSelectedItem
            guard CompressDialogController.pathModeOptions.indices.contains(index) else {
                return CompressDialogController.pathModeOptions.first
            }
            return CompressDialogController.pathModeOptions[index]
        }

        func selectedEncryptionOption() -> Option<SZEncryptionMethod>? {
            guard let format = selectedFormatOption(),
                  !format.encryptionOptions.isEmpty
            else {
                return nil
            }
            let index = controls.encryptionPopup.indexOfSelectedItem
            guard format.encryptionOptions.indices.contains(index) else {
                return format.encryptionOptions.first
            }
            return format.encryptionOptions[index]
        }

        func selectedMemoryUsageSpecValue() -> String {
            guard let selectedItem = controls.memoryUsagePopup.selectedItem,
                  let spec = selectedItem.representedObject as? String
            else {
                return ""
            }
            return CompressDialogController.normalizedMemoryUsageSpec(spec)
        }

        var archivePath: String {
            controls.archivePathField.stringValue
        }

        func setArchivePath(_ archivePath: String) {
            controls.archivePathField.stringValue = archivePath
        }

        func setBrowseButtonTarget(_ target: AnyObject?,
                                   action: Selector?)
        {
            controls.browseButton.target = target
            controls.browseButton.action = action
        }

        func setParameters(_ parameters: String) {
            controls.parametersField.stringValue = parameters
        }

        var parametersValue: String {
            controls.parametersField.stringValue
        }

        func setThreadText(_ threadText: String) {
            let normalized = CompressDialogController.normalizedThreadText(threadText)
            let field = controls.threadField
            if normalized == "Auto" {
                field.selectItem(at: 0)
                field.stringValue = field.itemObjectValue(at: 0) as? String ?? normalized
            } else if let index = CompressDialogController.threadChoices().firstIndex(of: normalized) {
                field.selectItem(at: index + 1)
                field.stringValue = normalized
            } else {
                let selectedIndex = field.indexOfSelectedItem
                if selectedIndex >= 0 {
                    field.deselectItem(at: selectedIndex)
                }
                field.stringValue = normalized
            }
        }

        func setAvailableFormats(_ formats: [FormatOption], selecting codecName: String) {
            availableFormats = formats
            Self.populate(controls.formatPopup, with: formats.map(\.title))
            selectFormat(named: codecName)
        }

        func selectFormat(named codecName: String) {
            if let index = availableFormats.firstIndex(where: { $0.codecName == codecName }) {
                controls.formatPopup.selectItem(at: index)
            }
        }

        func selectMethod(named methodName: String) {
            guard let format = selectedFormatOption(),
                  let index = format.methods.firstIndex(where: { $0.methodName == methodName })
            else {
                return
            }
            controls.methodPopup.selectItem(at: index)
        }

        func selectLevel(_ levelValue: Int) {
            guard let format = selectedFormatOption() else { return }
            let options = selectedMethodOption()?.levelOptions ?? format.levelOptions
            if let index = options.firstIndex(where: { $0.levelValue == levelValue }) {
                controls.levelPopup.selectItem(at: index)
                syncLevelSlider(with: options)
            }
        }

        @discardableResult
        func applyLevelSliderSelection() -> Bool {
            let itemCount = controls.levelPopup.numberOfItems
            guard itemCount > 1 else { return false }
            let index = min(max(Int(controls.levelSlider.doubleValue.rounded()), 0), itemCount - 1)
            controls.levelSlider.doubleValue = Double(index)
            guard controls.levelPopup.indexOfSelectedItem != index else {
                return false
            }
            controls.levelPopup.selectItem(at: index)
            return true
        }

        func selectDictionarySize(_ dictionarySize: UInt64) {
            guard let method = selectedMethodOption() else { return }
            Self.selectOption(method.dictionaryOptions,
                              selectedValue: dictionarySize,
                              on: controls.dictionaryPopup)
        }

        func selectWordSize(_ wordSize: UInt32) {
            guard let method = selectedMethodOption() else { return }
            Self.selectOption(method.wordOptions,
                              selectedValue: wordSize,
                              on: controls.wordPopup)
        }

        func selectEncryption(_ encryption: SZEncryptionMethod) {
            guard let format = selectedFormatOption() else { return }
            Self.selectOption(format.encryptionOptions,
                              selectedValue: encryption,
                              on: controls.encryptionPopup)
        }

        func setAdvancedOptionsSummary(_ summary: String) {
            controls.advancedOptionsSummaryLabel.stringValue = summary
            controls.advancedOptionsSummaryLabel.toolTip = summary
        }

        func selectSolidMode(_ solidMode: Bool) {
            Self.selectOption(CompressDialogController.solidOptions,
                              selectedValue: solidMode,
                              on: controls.solidPopup)
        }

        func isThreadField(_ object: Any?) -> Bool {
            guard let comboBox = object as? NSComboBox else {
                return false
            }
            return comboBox === controls.threadField
        }

        func updatePasswordVisibilityUI() {
            let showsPassword = controls.showPasswordCheckbox.state == .on
            controls.passwordField.showsPassword = showsPassword
            controls.confirmationField.showsPassword = showsPassword
        }

        func refreshEncryptNamesAvailability() {
            guard let format = selectedFormatOption() else { return }
            let canEncryptNames = format.supportsEncryptFileNames && !currentPasswordValue().isEmpty
            controls.encryptNamesCheckbox.isEnabled = canEncryptNames
            controls.encryptNamesCheckbox.state = canEncryptNames && desiredEncryptFileNames ? .on : .off
        }

        @discardableResult
        func reloadFormatDependentControls(preferredLevel: Int?,
                                           preferredMethodName: String?,
                                           preferredDictionarySize: UInt64?,
                                           preferredWordSize: UInt32?,
                                           preferredEncryption: SZEncryptionMethod?,
                                           dependencies: CompressDialogContentRefreshDependencies) -> Bool
        {
            guard let format = selectedFormatOption() else { return false }

            if format.methods.isEmpty {
                Self.populate(controls.methodPopup, with: ["Default"])
                controls.methodPopup.selectItem(at: 0)
            } else {
                Self.populate(controls.methodPopup, with: format.methods.map(\.title))
                if let preferredMethodName,
                   let selectedIndex = format.methods.firstIndex(where: { $0.methodName == preferredMethodName })
                {
                    controls.methodPopup.selectItem(at: selectedIndex)
                } else {
                    controls.methodPopup.selectItem(at: 0)
                }
            }

            let levelOptions = dependencies.levelOptions(format, selectedMethodOption())
            Self.populate(controls.levelPopup, with: levelOptions.map(\.title))
            if let preferredLevel,
               let selectedIndex = levelOptions.firstIndex(where: { $0.levelValue == preferredLevel })
            {
                controls.levelPopup.selectItem(at: selectedIndex)
            } else {
                controls.levelPopup.selectItem(at: dependencies.defaultLevelIndex(format, selectedMethodOption()))
            }
            syncLevelSlider(with: levelOptions)

            if format.encryptionOptions.isEmpty {
                Self.populate(controls.encryptionPopup, with: ["Not available"])
                controls.encryptionPopup.selectItem(at: 0)
            } else {
                Self.populate(controls.encryptionPopup, with: format.encryptionOptions.map(\.title))
                if let preferredEncryption,
                   let selectedIndex = format.encryptionOptions.firstIndex(where: { $0.value == preferredEncryption })
                {
                    controls.encryptionPopup.selectItem(at: selectedIndex)
                } else {
                    controls.encryptionPopup.selectItem(at: 0)
                }
            }

            return reloadMethodDependentControls(preferredDictionarySize: preferredDictionarySize,
                                                 preferredWordSize: preferredWordSize,
                                                 dependencies: dependencies)
        }

        @discardableResult
        func reloadMethodDependentControls(preferredDictionarySize: UInt64?,
                                           preferredWordSize: UInt32?,
                                           dependencies: CompressDialogContentRefreshDependencies) -> Bool
        {
            let method = selectedMethodOption()
            controls.dictionaryLabel.stringValue = method?.dictionaryLabel ?? SZL10n.colonLabel("column.dictionary")
            controls.wordLabel.stringValue = method?.wordLabel ?? SZL10n.string("compress.wordSize")

            let dictionaryOptions = method?.dictionaryOptions ?? []
            if dictionaryOptions.isEmpty {
                Self.populate(controls.dictionaryPopup, with: ["Auto"])
                controls.dictionaryPopup.selectItem(at: 0)
            } else {
                Self.populate(controls.dictionaryPopup, with: dictionaryOptions.map(\.title))
                if let preferredDictionarySize,
                   let selectedIndex = dictionaryOptions.firstIndex(where: { $0.value == preferredDictionarySize })
                {
                    controls.dictionaryPopup.selectItem(at: selectedIndex)
                } else {
                    controls.dictionaryPopup.selectItem(at: 0)
                }
            }

            let wordOptions = method?.wordOptions ?? []
            if wordOptions.isEmpty {
                Self.populate(controls.wordPopup, with: ["Auto"])
                controls.wordPopup.selectItem(at: 0)
            } else {
                Self.populate(controls.wordPopup, with: wordOptions.map(\.title))
                if let preferredWordSize,
                   let selectedIndex = wordOptions.firstIndex(where: { $0.value == preferredWordSize })
                {
                    controls.wordPopup.selectItem(at: selectedIndex)
                } else {
                    controls.wordPopup.selectItem(at: 0)
                }
            }

            return refreshOptionAvailability(dependencies: dependencies)
        }

        @discardableResult
        func refreshOptionAvailability(dependencies: CompressDialogContentRefreshDependencies) -> Bool {
            guard let format = selectedFormatOption() else { return false }

            let method = selectedMethodOption()
            controls.levelPopup.isEnabled = controls.levelPopup.numberOfItems > 1
            controls.methodPopup.isEnabled = !format.methods.isEmpty
            controls.dictionaryPopup.isEnabled = !(method?.dictionaryOptions.isEmpty ?? true)
            controls.wordPopup.isEnabled = !(method?.wordOptions.isEmpty ?? true)
            controls.solidPopup.isEnabled = format.supportsSolid
            controls.threadField.isEnabled = format.supportsThreads

            if !format.supportsSolid {
                controls.solidPopup.selectItem(at: 0)
            }
            if !format.supportsThreads {
                controls.threadField.stringValue = "Auto"
            }

            let createSFXWasEnabled = controls.createSFXCheckbox.state == .on
            let canCreateSFX = dependencies.supportsSFX(format, method)
            controls.createSFXCheckbox.isEnabled = canCreateSFX
            if !canCreateSFX {
                controls.createSFXCheckbox.state = .off
            }

            let createSFX = effectiveCreateSFXState(for: format,
                                                    method: method,
                                                    supportsSFX: dependencies.supportsSFX)
            controls.splitVolumesField.isEnabled = !createSFX
            if createSFX {
                controls.splitVolumesField.stringValue = ""
            }

            controls.encryptionPopup.isEnabled = format.encryptionOptions.count > 1
            controls.passwordField.isEnabled = encryptionAvailable
            controls.confirmationField.isEnabled = encryptionAvailable
            controls.showPasswordCheckbox.isEnabled = encryptionAvailable

            refreshEncryptNamesAvailability()
            refreshCompressionSettings(dependencies: dependencies)
            dependencies.refreshAdvancedOptionsSummary()
            return createSFXWasEnabled != createSFX
        }

        func refreshCompressionSettings(dependencies: CompressDialogContentRefreshDependencies) {
            controls.levelSlider.doubleValue = Double(controls.levelPopup.indexOfSelectedItem)
            refreshCompressionEstimateSummary(dependencies: dependencies, updateAutoTitles: true)
        }

        func refreshCompressionEstimateSummary(dependencies: CompressDialogContentRefreshDependencies,
                                               updateAutoTitles: Bool = false)
        {
            guard let format = selectedFormatOption() else { return }

            let method = selectedMethodOption()
            let level = selectedLevelOption()?.levelValue ?? dependencies.defaultLevel(format.codecName, method?.methodName)
            let threadText = currentThreadText()
            let estimate = dependencies.compressionResourceEstimate(format,
                                                                    method,
                                                                    level,
                                                                    selectedDictionaryOption()?.value ?? 0,
                                                                    threadText,
                                                                    selectedMemoryUsageSpecValue())
            if updateAutoTitles {
                refreshDynamicCompressionControlTitles(for: format, method: method,
                                                       currentThreadText: threadText, estimate: estimate)
            }
            refreshCompressionResourceSummary(for: format, estimate: estimate)
        }

        func effectiveCreateSFXState(for format: FormatOption? = nil,
                                     method: MethodOption? = nil,
                                     supportsSFX: (FormatOption?, MethodOption?) -> Bool) -> Bool
        {
            guard controls.createSFXCheckbox.state == .on else {
                return false
            }
            return supportsSFX(format ?? selectedFormatOption(), method ?? selectedMethodOption())
        }

        private func syncLevelSlider(with levelOptions: [LevelOption]) {
            let count = levelOptions.count
            guard count > 1 else {
                controls.levelSlider.isEnabled = false
                controls.levelSlider.numberOfTickMarks = 0
                controls.levelSlider.allowsTickMarkValuesOnly = false
                controls.levelSlider.minValue = 0
                controls.levelSlider.maxValue = 1
                controls.levelSlider.doubleValue = 0
                controls.levelMinCaptionLabel.stringValue = levelOptions.first.map(Self.shortLevelEndpointCaption(for:)) ?? "—"
                controls.levelMaxCaptionLabel.stringValue = "—"
                controls.levelMinCaptionLabel.textColor = .tertiaryLabelColor
                controls.levelMaxCaptionLabel.textColor = .tertiaryLabelColor
                return
            }

            let selectedIndex = min(max(controls.levelPopup.indexOfSelectedItem, 0), count - 1)
            controls.levelSlider.isEnabled = true
            controls.levelSlider.minValue = 0
            controls.levelSlider.maxValue = Double(count - 1)
            if count <= 16 {
                controls.levelSlider.numberOfTickMarks = count
                controls.levelSlider.allowsTickMarkValuesOnly = true
            } else {
                // Dense numbered ranges (e.g. zstd -64..22 + Ultra+ = 87 stops) scrub smoothly without crowded ticks.
                controls.levelSlider.numberOfTickMarks = 0
                controls.levelSlider.allowsTickMarkValuesOnly = false
            }
            controls.levelSlider.doubleValue = Double(selectedIndex)
            controls.levelMinCaptionLabel.stringValue = Self.shortLevelEndpointCaption(for: levelOptions[0])
            controls.levelMaxCaptionLabel.stringValue = Self.shortLevelEndpointCaption(for: levelOptions[count - 1])
            controls.levelMinCaptionLabel.textColor = .secondaryLabelColor
            controls.levelMaxCaptionLabel.textColor = .secondaryLabelColor
        }

        private static func shortLevelEndpointCaption(for option: LevelOption) -> String {
            switch option.levelValue {
            case 0:
                SZL10n.string("level.store")
            case 255:
                SZL10n.string("app.compress.ultraPlusShort")
            case ..<0:
                "\(option.levelValue)"
            case 1:
                SZL10n.string("level.fastest")
            case 9:
                SZL10n.string("level.ultra")
            default:
                "L\(option.levelValue)"
            }
        }

        private func refreshCompressionResourceSummary(for format: FormatOption,
                                                       estimate: CompressionResourceEstimate)
        {
            controls.threadInfoLabel.stringValue = Self.cpuThreadSummary(forThreadedFormat: format.supportsThreads)
            controls.threadInfoLabel.isHidden = !format.supportsThreads

            let showsMemoryUsageControl = estimate.memoryUsageLimit != nil
            controls.memoryUsagePopup.isEnabled = showsMemoryUsageControl && controls.memoryUsagePopup.numberOfItems > 1

            let physicalMemory = ProcessInfo.processInfo.physicalMemory
            let hasEstimate = estimate.compressionMemory != nil || estimate.decompressionMemory != nil
            guard hasEstimate else {
                controls.memoryBudgetBar.configure(withUsedBytes: 0, limitBytes: 0, totalBytes: physicalMemory)
                controls.memoryBudgetBar.alphaValue = 0.45
                controls.compressionMemoryLabel.stringValue = "—"
                controls.compressionMemoryLabel.textColor = .tertiaryLabelColor
                controls.decompressionMemoryLabel.stringValue = "—"
                controls.decompressionMemoryLabel.textColor = .tertiaryLabelColor
                return
            }

            controls.memoryBudgetBar.alphaValue = 1.0
            controls.memoryBudgetBar.configure(withUsedBytes: estimate.compressionMemory ?? 0,
                                               limitBytes: estimate.memoryUsageLimit ?? 0,
                                               totalBytes: physicalMemory)

            let compBytesText = estimate.compressionMemory.map(CompressDialogController.memoryUsageText(for:)) ?? "?"
            if let limitBytes = estimate.memoryUsageLimit {
                let limitText = CompressDialogController.memoryUsageText(for: limitBytes)
                controls.compressionMemoryLabel.stringValue = SZL10n.string("app.compress.memoryCompressingWithLimit",
                                                                            compBytesText,
                                                                            limitText)
            } else {
                controls.compressionMemoryLabel.stringValue = SZL10n.string("app.compress.memoryCompressingShort",
                                                                            compBytesText)
            }

            let decompBytesText = estimate.decompressionMemory.map(CompressDialogController.memoryUsageText(for:)) ?? "?"
            controls.decompressionMemoryLabel.stringValue = SZL10n.string("app.compress.memoryDecompressingShort",
                                                                          decompBytesText)

            let exceedsMemoryLimit = if let compressionMemory = estimate.compressionMemory,
                                        let memoryUsageLimit = estimate.memoryUsageLimit
            {
                compressionMemory > memoryUsageLimit
            } else {
                false
            }
            controls.compressionMemoryLabel.textColor = exceedsMemoryLimit ? .systemOrange : .labelColor
            controls.decompressionMemoryLabel.textColor = .secondaryLabelColor
        }

        private func refreshDynamicCompressionControlTitles(for format: FormatOption,
                                                            method: MethodOption?,
                                                            currentThreadText: String,
                                                            estimate: CompressionResourceEstimate)
        {
            if let auto = method?.dictionaryOptions.first {
                let title = Self.autoDictionaryTitle(for: estimate.resolvedDictionarySize, fallback: auto.title)
                if controls.dictionaryPopup.item(at: 0)?.title != title {
                    controls.dictionaryPopup.item(at: 0)?.title = title
                }
            }

            if let auto = method?.wordOptions.first {
                let title = Self.autoWordTitle(for: estimate.resolvedWordSize, fallback: auto.title)
                if controls.wordPopup.item(at: 0)?.title != title {
                    controls.wordPopup.item(at: 0)?.title = title
                }
            }

            guard format.supportsThreads else { return }
            let autoTitle = Self.autoThreadTitle(for: estimate.resolvedNumThreads)
            let field = controls.threadField
            guard field.currentEditor() == nil, field.itemObjectValue(at: 0) as? String != autoTitle else { return }
            field.removeItem(at: 0)
            field.insertItem(withObjectValue: autoTitle, at: 0)
            setThreadText(currentThreadText)
        }

        private static func populate(_ popup: NSPopUpButton,
                                     with titles: [String])
        {
            popup.removeAllItems()
            popup.addItems(withTitles: titles)
        }

        private static func selectOption<Value: Equatable>(_ options: [Option<Value>],
                                                           selectedValue: Value,
                                                           on popup: NSPopUpButton)
        {
            if let selectedIndex = options.firstIndex(where: { $0.value == selectedValue }) {
                popup.selectItem(at: selectedIndex)
            } else {
                popup.selectItem(at: 0)
            }
        }

        private static func cpuThreadCounts() -> (available: Int, total: Int) {
            let processInfo = ProcessInfo.processInfo
            return (available: max(1, processInfo.activeProcessorCount),
                    total: max(1, processInfo.processorCount))
        }

        private static func cpuThreadSummary(forThreadedFormat isThreaded: Bool) -> String {
            guard isThreaded else {
                return ""
            }

            let counts = cpuThreadCounts()
            if counts.available == counts.total {
                return "/ \(counts.total)"
            }
            return "/ \(counts.available) / \(counts.total)"
        }

        private static func autoDictionaryTitle(for bytes: UInt64?,
                                                fallback: String) -> String
        {
            guard let bytes, bytes > 0 else {
                return fallback
            }
            return "Auto: \(CompressDialogController.memoryUsageText(for: bytes))"
        }

        private static func autoWordTitle(for value: UInt32?,
                                          fallback: String) -> String
        {
            guard let value, value > 0 else {
                return fallback
            }
            return "Auto: \(value)"
        }

        private static func autoThreadTitle(for value: UInt32?) -> String {
            guard let value, value > 0 else {
                return "Auto"
            }
            return "Auto: \(value)"
        }
    }
}
