import Cocoa

@MainActor
extension CompressDialogController {
    struct Option<Value: Equatable & Sendable>: Equatable {
        let title: String
        let value: Value
    }

    struct LevelOption: Equatable {
        let title: String
        let levelValue: Int
        let isDefault: Bool
    }

    struct MethodOption: Equatable {
        let title: String
        let enumValue: SZCompressionMethod?
        let methodName: String
        let levelOptions: [LevelOption]?
        let dictionaryLabel: String
        let dictionaryOptions: [Option<UInt64>]
        let wordLabel: String
        let wordOptions: [Option<UInt32>]

        init(title: String,
             enumValue: SZCompressionMethod?,
             methodName: String,
             levelOptions: [LevelOption]? = nil,
             dictionaryLabel: String,
             dictionaryOptions: [Option<UInt64>],
             wordLabel: String,
             wordOptions: [Option<UInt32>])
        {
            self.title = title
            self.enumValue = enumValue
            self.methodName = methodName
            self.levelOptions = levelOptions
            self.dictionaryLabel = dictionaryLabel
            self.dictionaryOptions = dictionaryOptions
            self.wordLabel = wordLabel
            self.wordOptions = wordOptions
        }
    }

    struct FormatOption: Equatable {
        let title: String
        let codecName: String
        let format: SZArchiveFormat
        let defaultExtension: String
        let levelOptions: [LevelOption]
        let methods: [MethodOption]
        let supportsSolid: Bool
        let supportsThreads: Bool
        let encryptionOptions: [Option<SZEncryptionMethod>]
        let supportsEncryptFileNames: Bool
        let keepsName: Bool
    }

    struct AdvancedBoolPairState: Equatable {
        var isSet: Bool
        var value: Bool
    }

    struct AdvancedTimePrecisionState: Equatable {
        var isSet: Bool
        var value: SZCompressionTimePrecision
    }

    struct AdvancedOptionsState: Equatable {
        var storeSymbolicLinks: Bool
        var storeHardLinks: Bool
        var storeAlternateDataStreams: Bool
        var storeFileSecurity: Bool
        var preserveSourceAccessTime: Bool
        var storeModificationTime: AdvancedBoolPairState
        var storeCreationTime: AdvancedBoolPairState
        var storeAccessTime: AdvancedBoolPairState
        var setArchiveTimeToLatestFile: AdvancedBoolPairState
        var timePrecision: AdvancedTimePrecisionState
    }

    struct AdvancedOptionsCapabilities {
        var supportsSymbolicLinks: Bool
        var supportsHardLinks: Bool
        var supportsAlternateDataStreams: Bool
        var supportsFileSecurity: Bool
        var supportsModificationTime: Bool
        var supportsCreationTime: Bool
        var supportsAccessTime: Bool
        var defaultModificationTime: Bool
        var defaultCreationTime: Bool
        var defaultAccessTime: Bool
        var keepsName: Bool
        var supportedTimePrecisions: [SZCompressionTimePrecision]
        var defaultTimePrecision: SZCompressionTimePrecision

        var hasMetadataControls: Bool {
            supportsSymbolicLinks || supportsHardLinks || supportsAlternateDataStreams || supportsFileSecurity
        }
    }

    struct CompressionResourceEstimate {
        let compressionMemory: UInt64?
        let decompressionMemory: UInt64?
        let memoryUsageLimit: UInt64?
        let resolvedDictionarySize: UInt64?
        let resolvedWordSize: UInt32?
        let resolvedNumThreads: UInt32?
    }

    enum MemoryUsageSelection: Equatable {
        case auto
        case percent(UInt64)
        case bytes(UInt64)
    }

    @MainActor
    struct CompressDialogControls {
        let archivePathField: NSComboBox
        let browseButton: NSButton
        let formatPopup: NSPopUpButton
        let levelPopup: NSPopUpButton
        let levelSlider: NSSlider
        let levelMinCaptionLabel: NSTextField
        let levelMaxCaptionLabel: NSTextField
        let methodPopup: NSPopUpButton
        let dictionaryPopup: NSPopUpButton
        let wordPopup: NSPopUpButton
        let solidPopup: NSPopUpButton
        let threadField: NSComboBox
        let memoryUsagePopup: NSPopUpButton
        let memoryBudgetBar: SZCapacityBarView
        let splitVolumesField: NSComboBox
        let parametersField: NSTextField
        let updateModePopup: NSPopUpButton
        let pathModePopup: NSPopUpButton
        let encryptionPopup: NSPopUpButton
        let encryptNamesCheckbox: NSButton
        let createSFXCheckbox: NSButton
        let excludeMacResourceFilesCheckbox: NSButton
        let excludeOfficeLockFilesCheckbox: NSButton
        let openSharedCheckbox: NSButton
        let deleteAfterCheckbox: NSButton
        let dictionaryLabel: NSTextField
        let wordLabel: NSTextField
        let threadInfoLabel: NSTextField
        let compressionMemoryLabel: NSTextField
        let decompressionMemoryLabel: NSTextField
        let passwordField: SZPasswordField
        let confirmationField: SZPasswordField
        let showPasswordCheckbox: NSButton
        let advancedOptionsSummaryLabel: NSTextField
    }

    struct CompressDialogContentRefreshDependencies {
        let levelOptions: (FormatOption, MethodOption?) -> [LevelOption]
        let defaultLevel: (String, String?) -> Int
        let defaultLevelIndex: (FormatOption, MethodOption?) -> Int
        let supportsSFX: (FormatOption?, MethodOption?) -> Bool
        let compressionResourceEstimate: (FormatOption, MethodOption?, Int, UInt64, String, String) -> CompressionResourceEstimate
        let refreshAdvancedOptionsSummary: () -> Void
    }
}

extension CompressDialogController.CompressDialogControls {
    private typealias Layout = CompressDialogController.CompressDialogLayout

    init(owner: CompressDialogController, state: CompressDialogController.CompressDialogState,
         left: CompressDialogController.CompressDialogLayout.Column,
         right: CompressDialogController.CompressDialogLayout.Column)
    {
        archivePathField = SZAlignedComboBox(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        formatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        browseButton = NSButton(title: SZL10n.string("compress.browse"), target: nil, action: nil)

        let settingsChanged = #selector(CompressDialogController.compressionSettingsChanged(_:))
        levelPopup = left.makePopup("compress.level", owner: owner, action: settingsChanged)
        levelSlider = NSSlider(value: 0, minValue: 0, maxValue: 5, target: owner,
                               action: #selector(CompressDialogController.levelSliderChanged(_:)))
        levelMinCaptionLabel = DialogLayout.makeLabel("", size: 10.5, color: .secondaryLabelColor)
        levelMaxCaptionLabel = DialogLayout.makeLabel("", size: 10.5, color: .secondaryLabelColor)
        methodPopup = left.makePopup("compress.method", owner: owner, action: #selector(CompressDialogController.methodChanged(_:)))
        dictionaryPopup = left.makePopup("compress.dictionary", owner: owner, action: settingsChanged)
        wordPopup = left.makePopup("compress.word", owner: owner, action: settingsChanged)
        solidPopup = left.makePopup("compress.solid", owner: owner, action: settingsChanged)
        dictionaryLabel = left.label(SZL10n.colonLabel("column.dictionary"))
        wordLabel = left.label(SZL10n.string("compress.wordSize"))

        let leftFrame = NSRect(x: 0, y: 0, width: left.controlWidth, height: 24)
        splitVolumesField = SZAlignedComboBox(frame: leftFrame)
        parametersField = NSTextField(frame: leftFrame)
        threadField = SZAlignedComboBox(frame: NSRect(x: 0, y: 0, width: 150, height: 24))
        threadInfoLabel = DialogLayout.makeLabel("", size: 12, color: .secondaryLabelColor, monospacedDigits: true)
        memoryUsagePopup = left.makePopup("compress.memoryUsage", owner: owner, action: settingsChanged)
        memoryBudgetBar = SZCapacityBarView(frame: .zero)
        compressionMemoryLabel = DialogLayout.makeLabel("—", size: 11.5, weight: .medium, monospacedDigits: true)
        decompressionMemoryLabel = DialogLayout.makeLabel("—", size: 11.5, color: .secondaryLabelColor, monospacedDigits: true)

        updateModePopup = right.makePopup("compress.updateMode")
        pathModePopup = right.makePopup("compress.pathMode")
        excludeMacResourceFilesCheckbox = Layout.checkbox("compress.excludeMacResources",
                                                          title: SZL10n.string("app.compress.excludeMacResources"),
                                                          checked: state.excludeMacResourceFiles)
        excludeOfficeLockFilesCheckbox = Layout.checkbox("compress.excludeOfficeLockFiles",
                                                         title: SZL10n.string("app.compress.excludeOfficeLockFiles"),
                                                         checked: state.excludeOfficeLockFiles)
        openSharedCheckbox = Layout.checkbox("compress.openShared", title: SZL10n.string("compress.compressShared"),
                                             checked: state.openSharedFiles)
        createSFXCheckbox = Layout.checkbox("compress.createSFX", title: SZL10n.string("compress.createSFX"),
                                            checked: state.createSFX, owner: owner,
                                            action: #selector(CompressDialogController.createSFXToggled(_:)))
        deleteAfterCheckbox = Layout.checkbox("compress.deleteAfter", title: SZL10n.string("compress.deleteAfter"),
                                              checked: state.deleteAfterCompression)

        encryptionPopup = right.makePopup("compress.encryption")
        passwordField = SZPasswordField(value: state.password, placeholder: SZL10n.string("app.optional"),
                                        accessibilityIdentifier: "compress.password")
        confirmationField = SZPasswordField(value: state.confirmation,
                                            placeholder: SZL10n.strippingTrailingColon(SZL10n.string("password.reenterPassword")),
                                            accessibilityIdentifier: "compress.confirmPassword")
        showPasswordCheckbox = Layout.checkbox("compress.showPassword", title: SZL10n.string("password.showPassword"),
                                               checked: state.showPassword, owner: owner,
                                               action: #selector(CompressDialogController.showPasswordToggled(_:)))
        encryptNamesCheckbox = Layout.checkbox("compress.encryptNames", title: SZL10n.string("compress.encryptFileNames"),
                                               checked: state.encryptNames, owner: owner,
                                               action: #selector(CompressDialogController.encryptNamesToggled(_:)))
        advancedOptionsSummaryLabel = DialogLayout.makeLabel("", size: 11.5, color: .secondaryLabelColor,
                                                             monospaced: true, selectable: true)
    }
}
