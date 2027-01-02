import Cocoa

struct ExtractDialogOption<Value: Equatable> {
    let title: String
    let value: Value
}

struct ExtractDialogState: Equatable {
    var destinationPath: String
    var pathMode: SZPathMode
    var overwriteMode: SZOverwriteMode
    var password: String
    var preserveNtSecurityInfo: Bool
    var eliminateDuplicates: Bool
    var destinationFolder: ExtractDestinationFolder
    var showPassword: Bool
    var moveArchiveToTrashAfterExtraction: Bool
    var inheritDownloadedFileQuarantine: Bool
    var revealAfterExtractInFileManager: Bool
}

struct ExtractDialogResolvedResult {
    let baseDestinationURL: URL
    let result: ExtractDialogResult
}

struct ExtractDialogResultBuilder {
    let baseDirectory: URL

    init(baseDirectory: URL) {
        self.baseDirectory = URL(filePath: baseDirectory.path, directoryHint: .isDirectory)
    }

    func buildResult(from state: ExtractDialogState) throws(CocoaError) -> ExtractDialogResolvedResult {
        let baseDestinationURL = try lexicalBaseURL(from: state.destinationPath)
        if FileManager.default.szExistingItemKind(at: baseDestinationURL) == .nonDirectory {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: baseDestinationURL.path,
                NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR)),
            ])
        }
        let destinationURL = try state.destinationFolder.destinationURL(in: baseDestinationURL)
        let result = ExtractDialogResult(destinationURL: destinationURL,
                                         overwriteMode: state.overwriteMode,
                                         pathMode: state.pathMode,
                                         password: Self.normalizedPassword(from: state.password),
                                         preserveNtSecurityInfo: state.preserveNtSecurityInfo,
                                         eliminateDuplicates: state.eliminateDuplicates,
                                         moveArchiveToTrashAfterExtraction: state.moveArchiveToTrashAfterExtraction,
                                         inheritDownloadedFileQuarantine: state.inheritDownloadedFileQuarantine,
                                         revealAfterExtractInFileManager: state.revealAfterExtractInFileManager)
        return ExtractDialogResolvedResult(baseDestinationURL: baseDestinationURL,
                                           result: result)
    }

    static func normalizedPassword(from rawValue: String) -> String? {
        rawValue.isEmpty ? nil : rawValue
    }

    func lexicalBaseURL(from enteredPath: String) throws(CocoaError) -> URL {
        let trimmedPath = enteredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: SZL10n.string("fileop.selectDestination")])
        }
        guard !trimmedPath.contains("\0") else { throw CocoaError(.fileWriteInvalidFileName) }
        return szStandardizedFileURL(fromUserPath: trimmedPath, relativeTo: baseDirectory, directoryHint: .isDirectory)
    }
}

@MainActor
final class ExtractDialogContentController: NSObject, NSTextFieldDelegate, NSComboBoxDelegate {
    let resultBuilder: ExtractDialogResultBuilder
    private var previewBase: (path: String, url: URL?)?
    private let pathModeOptions: [ExtractDialogOption<SZPathMode>]
    private let overwriteModeOptions: [ExtractDialogOption<SZOverwriteMode>]
    private let sourceArchiveAvailableForMoveToTrash: Bool
    private let sourceArchiveAvailableForQuarantineInheritance: Bool

    private let pathField = SZAlignedComboBox(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
    private let browseButton = NSButton(title: SZL10n.string("compress.browse"), target: nil, action: nil)
    private let destinationFolderControl: ExtractDestinationFolderControl
    private let resolvedPathPreviewLabel = DialogLayout.makeLabel("",
                                                                  size: 11.5,
                                                                  color: .secondaryLabelColor,
                                                                  monospaced: true,
                                                                  selectable: true)
    private let pathModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let overwriteModePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let passwordField = SZPasswordField(value: "",
                                                placeholder: SZL10n.string("app.optional"),
                                                accessibilityIdentifier: "extract.password")
    private let showPasswordCheckbox = NSButton(checkboxWithTitle: SZL10n.string("password.showPassword"), target: nil, action: nil)
    private let ntSecurityCheckbox = NSButton(checkboxWithTitle: SZL10n.string("extract.restoreSecurity"), target: nil, action: nil)
    private let eliminateDuplicatesCheckbox = NSButton(checkboxWithTitle: SZL10n.string("extract.eliminateDuplication"), target: nil, action: nil)
    private let moveArchiveToTrashCheckbox = NSButton(checkboxWithTitle: SZL10n.string("app.extract.moveToTrash"), target: nil, action: nil)
    private let inheritDownloadedFileQuarantineCheckbox = NSButton(checkboxWithTitle: SZL10n.string("app.extract.inheritQuarantine"), target: nil, action: nil)
    private let revealAfterExtractInFileManagerCheckbox = NSButton(checkboxWithTitle: SZL10n.string("app.fileManager.revealAfterExtract"), target: nil, action: nil)
    private var destinationPicker: DirectoryDestinationPicker?
    private var destinationRow: NSStackView!

    private(set) var view = NSView()
    private(set) var state: ExtractDialogState
    private(set) var preferredContentWidth: CGFloat = 460

    var preferredFirstResponder: NSView {
        pathField
    }

    init(state: ExtractDialogState,
         pathModeOptions: [ExtractDialogOption<SZPathMode>],
         overwriteModeOptions: [ExtractDialogOption<SZOverwriteMode>],
         destinationHistoryEntries: [String],
         baseDirectory: URL,
         sourceArchiveAvailableForMoveToTrash: Bool,
         sourceArchiveAvailableForQuarantineInheritance: Bool)
    {
        self.state = state
        self.pathModeOptions = pathModeOptions
        self.overwriteModeOptions = overwriteModeOptions
        resultBuilder = ExtractDialogResultBuilder(baseDirectory: baseDirectory)
        self.sourceArchiveAvailableForMoveToTrash = sourceArchiveAvailableForMoveToTrash
        self.sourceArchiveAvailableForQuarantineInheritance = sourceArchiveAvailableForQuarantineInheritance
        destinationFolderControl = ExtractDestinationFolderControl(value: state.destinationFolder,
                                                                   accessibilityPrefix: "extract")

        super.init()

        configureControls(destinationHistoryEntries: destinationHistoryEntries)
        view = makeContentView()
        updatePasswordVisibilityUI(moveFocus: false)
        refreshResolvedPathPreview()
    }

    func attach(to ownerWindow: NSWindow?) {
        let picker = DirectoryDestinationPicker(ownerWindow: ownerWindow,
                                                pathField: pathField,
                                                baseDirectory: resultBuilder.baseDirectory)
        { [weak self] in
            self?.refreshResolvedPathPreview()
        }
        destinationPicker = picker
        browseButton.target = picker
        browseButton.action = #selector(DirectoryDestinationPicker.browse(_:))
    }

    func updateStateFromControls() {
        state.destinationPath = pathField.stringValue
        state.destinationFolder = destinationFolderControl.value
        state.password = passwordField.stringValue
        state.showPassword = showPasswordCheckbox.state == .on
        state.pathMode = selectedValue(from: pathModeOptions,
                                       popup: pathModePopup,
                                       fallback: state.pathMode)
        state.overwriteMode = selectedValue(from: overwriteModeOptions,
                                            popup: overwriteModePopup,
                                            fallback: state.overwriteMode)
        state.preserveNtSecurityInfo = ntSecurityCheckbox.state == .on
        state.eliminateDuplicates = eliminateDuplicatesCheckbox.state == .on
        state.moveArchiveToTrashAfterExtraction = moveArchiveToTrashCheckbox.state == .on
        state.inheritDownloadedFileQuarantine = inheritDownloadedFileQuarantineCheckbox.state == .on
        state.revealAfterExtractInFileManager = revealAfterExtractInFileManagerCheckbox.state == .on
    }

    func controlTextDidChange(_: Notification) {
        refreshResolvedPathPreview()
    }

    func comboBoxSelectionDidChange(_: Notification) {
        // Read AppKit's final field value on the next turn, including in an app-modal loop.
        RunLoop.main.perform(inModes: [.default, .modalPanel]) { [weak self] in
            MainActor.assumeIsolated { self?.refreshResolvedPathPreview() }
        }
    }

    private func configureControls(destinationHistoryEntries: [String]) {
        destinationRow = DialogLayout.configurePathComboRow(
            pathField: pathField,
            browseButton: browseButton,
            initialPath: state.destinationPath,
            historyEntries: destinationHistoryEntries,
            fieldIdentifier: "extract.destinationPath",
            browseIdentifier: "extract.browseButton",
            delegate: self,
        )

        destinationFolderControl.onChange = { [weak self] in
            self?.refreshResolvedPathPreview()
        }

        resolvedPathPreviewLabel.usesSingleLineMode = true
        resolvedPathPreviewLabel.lineBreakMode = .byTruncatingMiddle
        resolvedPathPreviewLabel.setAccessibilityIdentifier("extract.resolvedPath")
        resolvedPathPreviewLabel.cell?.wraps = false
        resolvedPathPreviewLabel.setContentCompressionResistancePriority(.init(49), for: .horizontal)

        for popup in [pathModePopup, overwriteModePopup] {
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.setContentCompressionResistancePriority(.required, for: .vertical)
            popup.setContentHuggingPriority(.required, for: .vertical)
        }

        pathModeOptions.forEach { pathModePopup.addItem(withTitle: $0.title) }
        select(state.pathMode, in: pathModePopup, options: pathModeOptions)
        pathModePopup.setAccessibilityIdentifier("extract.pathMode")

        overwriteModeOptions.forEach { overwriteModePopup.addItem(withTitle: $0.title) }
        select(state.overwriteMode, in: overwriteModePopup, options: overwriteModeOptions)
        overwriteModePopup.setAccessibilityIdentifier("extract.overwriteMode")

        passwordField.stringValue = state.password

        for checkbox in [
            showPasswordCheckbox,
            ntSecurityCheckbox,
            eliminateDuplicatesCheckbox,
            moveArchiveToTrashCheckbox,
            inheritDownloadedFileQuarantineCheckbox,
            revealAfterExtractInFileManagerCheckbox,
        ] {
            checkbox.translatesAutoresizingMaskIntoConstraints = false
            checkbox.setContentCompressionResistancePriority(.required, for: .vertical)
        }

        showPasswordCheckbox.target = self
        showPasswordCheckbox.action = #selector(showPasswordToggled(_:))
        showPasswordCheckbox.state = state.showPassword ? .on : .off
        showPasswordCheckbox.setAccessibilityIdentifier("extract.showPassword")

        ntSecurityCheckbox.state = state.preserveNtSecurityInfo ? .on : .off
        ntSecurityCheckbox.setAccessibilityIdentifier("extract.ntSecurity")

        eliminateDuplicatesCheckbox.state = state.eliminateDuplicates ? .on : .off
        eliminateDuplicatesCheckbox.setAccessibilityIdentifier("extract.eliminateDuplicates")

        moveArchiveToTrashCheckbox.state = state.moveArchiveToTrashAfterExtraction ? .on : .off
        moveArchiveToTrashCheckbox.isEnabled = sourceArchiveAvailableForMoveToTrash
        moveArchiveToTrashCheckbox.setAccessibilityIdentifier("extract.moveToTrash")

        inheritDownloadedFileQuarantineCheckbox.state = state.inheritDownloadedFileQuarantine ? .on : .off
        inheritDownloadedFileQuarantineCheckbox.isEnabled = sourceArchiveAvailableForQuarantineInheritance
        inheritDownloadedFileQuarantineCheckbox.setAccessibilityIdentifier("extract.inheritQuarantine")

        revealAfterExtractInFileManagerCheckbox.state = state.revealAfterExtractInFileManager ? .on : .off
        revealAfterExtractInFileManagerCheckbox.setAccessibilityIdentifier("extract.revealInFinder")
    }

    private func makeContentView() -> NSView {
        let extractToTitle = SZL10n.string("extract.extractTo")
        let separateFolderTitle = SZL10n.string("app.extract.separateFolder")
        let pathModeTitle = SZL10n.string("extract.pathMode")
        let overwriteModeTitle = SZL10n.string("extract.overwriteMode")
        let passwordTitle = SZL10n.colonLabel("password.password")

        let formLabels = [extractToTitle, separateFolderTitle, pathModeTitle, overwriteModeTitle, passwordTitle]
        let labelWidth = min(144, formLabels.reduce(CGFloat(96)) { max($0, DialogLayout.measureLabelWidth($1)) })

        let checkboxWidths = [
            eliminateDuplicatesCheckbox.title,
            inheritDownloadedFileQuarantineCheckbox.title,
            ntSecurityCheckbox.title,
            revealAfterExtractInFileManagerCheckbox.title,
            moveArchiveToTrashCheckbox.title,
        ].map { DialogLayout.measureLabelWidth($0, size: 13) + 28 }

        let minControlWidth: CGFloat = 316
        let contentWidth = max(labelWidth + 10 + minControlWidth, checkboxWidths.max() ?? 400)
        let controlWidth = contentWidth - labelWidth - 10
        preferredContentWidth = contentWidth

        destinationRow.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true

        destinationFolderControl.view.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true
        resolvedPathPreviewLabel.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true

        let targetGrid = DialogLayout.makeFormGrid(labelWidth: labelWidth,
                                                   controlWidth: controlWidth,
                                                   rowSpacing: 9,
                                                   columnSpacing: 10)
        DialogLayout.addLabeledRow(to: targetGrid,
                                   label: DialogLayout.makeFormLabel(extractToTitle, maxWidth: labelWidth),
                                   control: destinationRow,
                                   accessibilityTarget: pathField)
        DialogLayout.addLabeledRow(to: targetGrid,
                                   label: DialogLayout.makeFormLabel(separateFolderTitle, maxWidth: labelWidth),
                                   control: destinationFolderControl.view)
        let previewRow = targetGrid.addRow(with: [NSGridCell.emptyContentView, resolvedPathPreviewLabel])
        previewRow.topPadding = -3

        pathModePopup.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true
        overwriteModePopup.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true
        passwordField.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true

        let strategyGrid = DialogLayout.makeFormGrid(labelWidth: labelWidth,
                                                     controlWidth: controlWidth,
                                                     rowSpacing: 9,
                                                     columnSpacing: 10)
        DialogLayout.addLabeledRow(to: strategyGrid,
                                   label: DialogLayout.makeFormLabel(pathModeTitle, maxWidth: labelWidth),
                                   control: pathModePopup)
        DialogLayout.addLabeledRow(to: strategyGrid,
                                   label: DialogLayout.makeFormLabel(overwriteModeTitle, maxWidth: labelWidth),
                                   control: overwriteModePopup)
        DialogLayout.addLabeledRow(to: strategyGrid,
                                   label: DialogLayout.makeFormLabel(passwordTitle, maxWidth: labelWidth),
                                   control: passwordField)
        let showPwdRow = strategyGrid.addRow(with: [NSGridCell.emptyContentView, showPasswordCheckbox])
        showPwdRow.topPadding = -2

        let optionsChecks = DialogLayout.vStack([
            eliminateDuplicatesCheckbox,
            inheritDownloadedFileQuarantineCheckbox,
            ntSecurityCheckbox,
            DialogLayout.makeHorizontalSeparator(width: contentWidth),
            revealAfterExtractInFileManagerCheckbox,
            moveArchiveToTrashCheckbox,
        ], spacing: 8)
        let optionsSection = DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("compress.options")),
            optionsChecks,
        ], spacing: 8)

        let root = DialogLayout.vStack([
            targetGrid,
            DialogLayout.makeHorizontalSeparator(width: contentWidth),
            strategyGrid,
            DialogLayout.makeHorizontalSeparator(width: contentWidth),
            optionsSection,
        ], spacing: 13)
        root.widthAnchor.constraint(greaterThanOrEqualToConstant: contentWidth).isActive = true
        return root
    }

    private func refreshResolvedPathPreview() {
        let path = pathField.stringValue
        if previewBase?.path != path {
            previewBase = (path, try? resultBuilder.lexicalBaseURL(from: path))
        }
        let destination = previewBase?.url.flatMap { try? destinationFolderControl.value.lexicalDestinationURL(in: $0) }
        let preview = destination?.path(percentEncoded: false)
        resolvedPathPreviewLabel.stringValue = preview ?? ""
        resolvedPathPreviewLabel.toolTip = preview
    }

    private func select<Value>(_ value: Value,
                               in popup: NSPopUpButton,
                               options: [ExtractDialogOption<Value>])
    {
        if let selectedIndex = options.firstIndex(where: { $0.value == value }) {
            popup.selectItem(at: selectedIndex)
        }
    }

    private func selectedValue<Value>(from options: [ExtractDialogOption<Value>],
                                      popup: NSPopUpButton,
                                      fallback: Value) -> Value
    {
        let index = popup.indexOfSelectedItem
        guard options.indices.contains(index) else {
            return fallback
        }
        return options[index].value
    }

    @objc private func showPasswordToggled(_: Any?) {
        updatePasswordVisibilityUI(moveFocus: true)
    }

    private func updatePasswordVisibilityUI(moveFocus: Bool) {
        passwordField.setShowsPassword(showPasswordCheckbox.state == .on, moveFocus: moveFocus)
    }
}
