import AppKit

private let showPasswordInPromptsKey = "SZShowPasswordInPrompts"

private func szDialogStyle(for promptStyle: SZOperationPromptStyle) -> SZDialogStyle {
    switch promptStyle {
    case .warning:
        .warning
    case .critical:
        .critical
    case .informational:
        .informational
    @unknown default:
        .informational
    }
}

// MARK: - Password Prompt

@MainActor
private final class PasswordPromptAccessoryView: NSView {
    let passwordField: SZPasswordField
    private let showPasswordButton: NSButton

    var password: String {
        passwordField.stringValue
    }

    var showsPassword: Bool {
        showPasswordButton.state == .on
    }

    var preferredFirstResponderView: NSView {
        passwordField.visibleField
    }

    init(initialValue: String?, errorText: String?) {
        passwordField = SZPasswordField(value: initialValue ?? "",
                                        placeholder: SZL10n.string("password.password"),
                                        accessibilityIdentifier: "passwordPrompt.password")
        showPasswordButton = NSButton(checkboxWithTitle: SZL10n.string("password.showPassword"),
                                      target: nil,
                                      action: nil)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        showPasswordButton.translatesAutoresizingMaskIntoConstraints = false
        showPasswordButton.target = self
        showPasswordButton.action = #selector(togglePasswordVisibility(_:))
        showPasswordButton.state = SZSharedUserDefaults.defaults.bool(forKey: showPasswordInPromptsKey) ? .on : .off
        showPasswordButton.setAccessibilityIdentifier("passwordPrompt.showPassword")
        showPasswordButton.setContentCompressionResistancePriority(.required, for: .vertical)

        var minFieldWidth: CGFloat = 360
        let bottomRow = NSView()
        bottomRow.translatesAutoresizingMaskIntoConstraints = false
        bottomRow.addSubview(showPasswordButton)
        NSLayoutConstraint.activate([
            showPasswordButton.leadingAnchor.constraint(equalTo: bottomRow.leadingAnchor),
            showPasswordButton.topAnchor.constraint(equalTo: bottomRow.topAnchor),
            showPasswordButton.bottomAnchor.constraint(equalTo: bottomRow.bottomAnchor),
        ])

        if let errorText, !errorText.isEmpty {
            let errIcon = NSImageView()
            errIcon.translatesAutoresizingMaskIntoConstraints = false
            if let baseSym = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil) {
                let sizeCfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                let palCfg = NSImage.SymbolConfiguration(paletteColors: [.white, .systemRed])
                errIcon.image = baseSym.withSymbolConfiguration(sizeCfg.applying(palCfg))
            }
            NSLayoutConstraint.activate([
                errIcon.widthAnchor.constraint(equalToConstant: 14),
                errIcon.heightAnchor.constraint(equalToConstant: 14),
            ])

            let errLabel = DialogLayout.makeLabel(errorText, size: 12, weight: .medium, color: .systemRed)
            errLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            let badgeRow = DialogLayout.hStack([errIcon, errLabel], spacing: 4, alignment: .centerY)
            badgeRow.setAccessibilityIdentifier("passwordPrompt.error")
            bottomRow.addSubview(badgeRow)
            NSLayoutConstraint.activate([
                badgeRow.trailingAnchor.constraint(equalTo: bottomRow.trailingAnchor),
                badgeRow.centerYAnchor.constraint(equalTo: showPasswordButton.centerYAnchor),
                badgeRow.leadingAnchor.constraint(greaterThanOrEqualTo: showPasswordButton.trailingAnchor, constant: 14),
            ])

            let neededRowWidth = DialogLayout.measureLabelWidth(showPasswordButton.title, size: 13) + 22 + 16 + 18
                + DialogLayout.measureLabelWidth(errorText, size: 12, weight: .medium)
            minFieldWidth = max(minFieldWidth, neededRowWidth)

            passwordField.textDidChangeHandler = { [weak badgeRow] _ in
                badgeRow?.isHidden = true
            }
        } else {
            showPasswordButton.trailingAnchor.constraint(lessThanOrEqualTo: bottomRow.trailingAnchor).isActive = true
        }

        let stack = DialogLayout.vStack([passwordField, bottomRow], spacing: 8)
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: minFieldWidth),
            passwordField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bottomRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        passwordField.showsPassword = showsPassword
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func togglePasswordVisibility(_: NSButton) {
        passwordField.setShowsPassword(showsPassword, moveFocus: true)
    }
}

@MainActor
private func szBuildPasswordDialog(for request: SZOperationPasswordRequest) -> (SZModalDialogController, PasswordPromptAccessoryView) {
    var detailRows: [SZDetailRow] = []
    if let archivePath = request.archivePath, !archivePath.isEmpty {
        detailRows.append(SZDetailRow(label: SZL10n.string("compress.archive"),
                                      value: archivePath,
                                      monospaced: true))
    }
    if let entryPath = request.entryPath, !entryPath.isEmpty {
        detailRows.append(SZDetailRow(label: SZL10n.colonLabel("menu.file"),
                                      value: entryPath,
                                      monospaced: true))
    }

    let detailsWell = detailRows.isEmpty ? nil : SZDetailsWellView(rows: detailRows, maxWidth: 460)
    let effectiveMessage = detailRows.isEmpty ? request.message : nil
    let errorText = request.isRetryAfterFailure ? SZL10n.string("error.wrongPasswordGeneric") : nil
    let accessoryView = PasswordPromptAccessoryView(initialValue: request.initialValue, errorText: errorText)

    let controller = SZModalDialogController(
        style: .password,
        title: request.title,
        message: effectiveMessage,
        detailsView: detailsWell,
        actions: [
            SZDialogAction(title: SZL10n.string("common.cancel"), roles: .cancel),
            SZDialogAction(title: SZL10n.string("common.ok"), roles: .default),
        ],
        accessoryView: accessoryView,
        preferredFirstResponder: accessoryView.preferredFirstResponderView,
    )
    return (controller, accessoryView)
}

@MainActor
func szMakePasswordDialogController(for request: SZOperationPasswordRequest) -> SZModalDialogController {
    szBuildPasswordDialog(for: request).0
}

@MainActor
func szPromptForPasswordSync(request: SZOperationPasswordRequest) -> String? {
    let (controller, accessoryView) = szBuildPasswordDialog(for: request)
    guard controller.runModal() == 1 else { return nil }
    SZSharedUserDefaults.defaults.set(accessoryView.showsPassword, forKey: showPasswordInPromptsKey)
    return accessoryView.password
}

// MARK: - Choice & Confirm File Replace

@MainActor
private func szMeasuredSizePairWidth(for item: SZFileComparisonItem) -> CGFloat {
    guard let sizeText = item.sizeText, !sizeText.isEmpty else { return 0 }
    let sizeKeyText = SZL10n.colonLabel("column.size")
    let keyW = DialogLayout.measureTextWidth(sizeKeyText, size: 12)
    let valW = DialogLayout.measureTextWidth(sizeText, size: 12, weight: .medium, monospacedDigits: true)
    return keyW + 5 + valW + 8
}

@MainActor
private func szMakeComparisonSection(heading: String,
                                     item: SZFileComparisonItem,
                                     innerWidth: CGFloat,
                                     sizeColumnWidth: CGFloat) -> NSView
{
    let arranged: [NSView] = [
        DialogLayout.makeLabel(heading, size: 12, weight: .semibold, color: .secondaryLabelColor),
        DialogLayout.makeWrappingLabel(item.path, maxWidth: innerWidth, size: 11.5, monospaced: true, selectable: true),
    ]

    let sizePair: NSStackView? = if let sizeText = item.sizeText, !sizeText.isEmpty {
        DialogLayout.hStack([
            DialogLayout.makeLabel(SZL10n.colonLabel("column.size"), size: 12, color: .secondaryLabelColor),
            DialogLayout.makeLabel(sizeText, size: 12, weight: .medium, color: .labelColor, monospacedDigits: true),
        ], spacing: 5, alignment: .firstBaseline)
    } else {
        nil
    }

    let modPair: NSStackView? = if let modText = item.modifiedText, !modText.isEmpty {
        DialogLayout.hStack([
            DialogLayout.makeLabel(SZL10n.colonLabel("column.modified"), size: 12, color: .secondaryLabelColor),
            DialogLayout.makeLabel(modText, size: 12, weight: .medium, color: .labelColor, monospacedDigits: true),
        ], spacing: 5, alignment: .firstBaseline)
    } else {
        nil
    }

    let stack = DialogLayout.vStack(arranged, spacing: 4)
    if let sizePair, let modPair {
        let metaRow = NSView()
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        metaRow.addSubview(sizePair)
        metaRow.addSubview(modPair)
        NSLayoutConstraint.activate([
            sizePair.leadingAnchor.constraint(equalTo: metaRow.leadingAnchor),
            sizePair.topAnchor.constraint(equalTo: metaRow.topAnchor),
            sizePair.bottomAnchor.constraint(equalTo: metaRow.bottomAnchor),
            sizePair.trailingAnchor.constraint(lessThanOrEqualTo: modPair.leadingAnchor, constant: -16),
            modPair.leadingAnchor.constraint(equalTo: metaRow.leadingAnchor, constant: sizeColumnWidth + 18),
            modPair.centerYAnchor.constraint(equalTo: sizePair.centerYAnchor),
            modPair.trailingAnchor.constraint(lessThanOrEqualTo: metaRow.trailingAnchor),
        ])
        stack.addArrangedSubview(metaRow)
        metaRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    } else if let sizePair {
        stack.addArrangedSubview(sizePair)
    } else if let modPair {
        stack.addArrangedSubview(modPair)
    }
    return stack
}

@MainActor
private func szBuildFileComparisonView(existingItem: SZFileComparisonItem,
                                       replacementItem: SZFileComparisonItem,
                                       minimumWidth: CGFloat) -> NSView
{
    let cardWidth = max(456, minimumWidth)
    let innerWidth = cardWidth - 24
    let sizeColumnWidth = max(128, max(szMeasuredSizePairWidth(for: existingItem),
                                       szMeasuredSizePairWidth(for: replacementItem)))

    let existingSection = szMakeComparisonSection(heading: SZL10n.string("replace.wouldYouLike"),
                                                  item: existingItem,
                                                  innerWidth: innerWidth,
                                                  sizeColumnWidth: sizeColumnWidth)
    let separator = DialogLayout.makeHorizontalSeparator()
    let replacementSection = szMakeComparisonSection(heading: SZL10n.string("replace.withThisOne"),
                                                     item: replacementItem,
                                                     innerWidth: innerWidth,
                                                     sizeColumnWidth: sizeColumnWidth)

    let stack = DialogLayout.vStack([existingSection, separator, replacementSection], spacing: 10)
    NSLayoutConstraint.activate([
        existingSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
        separator.widthAnchor.constraint(equalTo: stack.widthAnchor),
        replacementSection.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])

    let well = SZDetailsWellView(contentView: stack,
                                 insets: NSEdgeInsets(top: 11, left: 12, bottom: 11, right: 12))
    let minWidthConstraint = well.widthAnchor.constraint(greaterThanOrEqualToConstant: cardWidth)
    minWidthConstraint.priority = .defaultHigh
    minWidthConstraint.isActive = true
    return well
}

@MainActor
func szMakeChoiceDialogController(for request: SZOperationChoiceRequest) -> SZModalDialogController {
    let count = request.buttonTitles.count
    let isComparison = request.existingItem != nil && request.replacementItem != nil
    let reverseActions = isComparison && (count == 5 || count == 6)
        && request.defaultButtonIndex == 0 && request.cancelButtonIndex == count - 1
    let actions = request.buttonTitles.enumerated().map { index, title in
        var roles: SZDialogActionRole = []
        if index == request.defaultButtonIndex {
            roles.insert(.default)
        }
        if index == request.cancelButtonIndex {
            roles.insert(.cancel)
        }
        let autoRename = reverseActions && count == 6 && index == 4
        return SZDialogAction(title: title, roles: roles, placement: autoRename ? .leading : .trailing,
                              order: reverseActions ? -index : index)
    }

    var comparisonDetails: NSView?
    var effectiveMessage = request.message

    if let existingItem = request.existingItem, let replacementItem = request.replacementItem {
        let minBtnWidth = SZDialogAction.minimumButtonWidth(count: count)
        let buttonsSum = actions.reduce(CGFloat(0)) { sum, action in
            sum + max(minBtnWidth, DialogLayout.measureLabelWidth(action.title, size: 13) + 24)
        }
        let buttonBarWidth = 40
            + (actions.count > 1 ? CGFloat(actions.count - 1) * 8 : 0)
            + (actions.count == 6 ? 18 : 0)
            + buttonsSum
        comparisonDetails = szBuildFileComparisonView(existingItem: existingItem,
                                                      replacementItem: replacementItem,
                                                      minimumWidth: max(456, buttonBarWidth - 88))
        effectiveMessage = SZL10n.string("replace.alreadyContains")
    }

    return SZModalDialogController(
        style: szDialogStyle(for: request.style),
        title: request.title,
        message: effectiveMessage,
        messagePosition: .header,
        detailsView: comparisonDetails,
        actions: actions,
    )
}

@MainActor
func szRunChoiceDialog(_ request: SZOperationChoiceRequest) -> Int {
    szMakeChoiceDialogController(for: request).runModal()
}

// MARK: - Extraction Memory Limit Prompt

func szRoundUpByteCountToGB(_ byteCount: UInt64) -> UInt32 {
    guard byteCount > 0 else { return 1 }
    let rounded = 1 + ((byteCount - 1) >> 30)
    return UInt32(min(rounded, UInt64(UInt32.max)))
}

@MainActor
final class MemoryLimitAccessoryView: NSView {
    private static let allowedLimit = 1 ... 16384
    private static let limitFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimum = NSNumber(value: allowedLimit.lowerBound)
        formatter.maximum = NSNumber(value: allowedLimit.upperBound)
        formatter.allowsFloats = false
        formatter.generatesDecimalNumbers = false
        return formatter
    }()

    private let requiredGB: UInt32
    private let showRemember: Bool
    private(set) var limitGB: UInt32
    let installedRAMIsInsufficient: Bool
    let telemetryWell: SZDetailsWellView

    private let allowButton: NSButton
    private let skipButton: NSButton
    private let rememberButton: NSButton
    private let saveLimitButton: NSButton
    private let limitField: NSTextField
    private let limitUnitLabel: NSTextField

    var saveLimit: Bool {
        saveLimitButton.state == .on
    }

    var skipArchive: Bool {
        skipButton.state == .on
    }

    var rememberChoice: Bool {
        showRemember && rememberButton.state == .on
    }

    func commitLimit() -> Bool {
        guard saveLimit else { return true }
        // Validate the active editor, not the previous object value. A formatter can parse
        // just a prefix (e.g. the integer part of a fraction), so require the entire input.
        let text = limitField.currentEditor()?.string ?? limitField.stringValue
        var range = NSRange(location: 0, length: text.utf16.count)
        var value: AnyObject?
        try? Self.limitFormatter.getObjectValue(&value, for: text, range: &range)
        guard let number = value as? NSNumber, range.length == text.utf16.count,
              Self.allowedLimit.contains(number.intValue)
        else {
            window?.makeFirstResponder(limitField)
            limitField.selectText(nil)
            NSSound.beep()
            return false
        }
        window?.endEditing(for: nil)
        limitGB = number.uint32Value
        return true
    }

    var preferredFirstResponderView: NSView {
        allowButton
    }

    init(requiredBytes: UInt64,
         currentLimitBytes: UInt64,
         archivePath: String?,
         filePath: String?,
         showRemember: Bool,
         physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory)
    {
        installedRAMIsInsufficient = physicalMemoryBytes > 0 && requiredBytes > physicalMemoryBytes
        requiredGB = szRoundUpByteCountToGB(requiredBytes)
        limitGB = szRoundUpByteCountToGB(currentLimitBytes)
        self.showRemember = showRemember

        let saveTitle = SZL10n.string("memory.changeAllowedLimit")
        let panelWidth = max(456, DialogLayout.measureLabelWidth(saveTitle, size: 13) + 116)

        allowButton = NSButton(radioButtonWithTitle: SZL10n.string("memory.allowUnpacking"), target: nil, action: nil)
        skipButton = NSButton(radioButtonWithTitle: SZL10n.string("memory.skipUnpacking"), target: nil, action: nil)
        rememberButton = NSButton(checkboxWithTitle: SZL10n.string("memory.repeatAction"), target: nil, action: nil)
        saveLimitButton = NSButton(checkboxWithTitle: saveTitle, target: nil, action: nil)
        limitField = NSTextField(frame: .zero)
        limitUnitLabel = DialogLayout.makeLabel("GB", size: 13, color: .secondaryLabelColor)

        telemetryWell = Self.makeTelemetryWell(
            width: panelWidth,
            requiredBytes: requiredBytes,
            currentLimitBytes: currentLimitBytes,
            physicalMemoryBytes: physicalMemoryBytes,
            requiredGB: requiredGB,
            currentLimitGB: limitGB,
            installedRAMGB: szRoundUpByteCountToGB(physicalMemoryBytes),
            archivePath: archivePath,
            filePath: filePath,
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        for button in [allowButton, skipButton, rememberButton, saveLimitButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        allowButton.target = self
        allowButton.action = #selector(selectActionButton(_:))
        allowButton.state = installedRAMIsInsufficient ? .off : .on
        allowButton.setAccessibilityIdentifier("memoryLimit.allowButton")

        skipButton.target = self
        skipButton.action = #selector(selectActionButton(_:))
        skipButton.state = installedRAMIsInsufficient ? .on : .off
        skipButton.setAccessibilityIdentifier("memoryLimit.skipButton")

        rememberButton.isHidden = !showRemember
        rememberButton.setAccessibilityIdentifier("memoryLimit.rememberButton")

        saveLimitButton.target = self
        saveLimitButton.action = #selector(toggleSaveLimit(_:))
        saveLimitButton.setAccessibilityIdentifier("memoryLimit.saveLimit")

        limitField.translatesAutoresizingMaskIntoConstraints = false
        limitField.formatter = Self.limitFormatter
        limitField.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        limitField.alignment = .right
        limitField.stringValue = "\(requiredGB)"
        limitField.isEnabled = false
        limitField.setAccessibilityIdentifier("memoryLimit.limitField")
        limitField.setContentCompressionResistancePriority(.required, for: .vertical)
        limitField.setContentHuggingPriority(.required, for: .vertical)
        limitField.widthAnchor.constraint(equalToConstant: 56).isActive = true
        limitUnitLabel.isEnabled = false

        let actionStack = DialogLayout.vStack([allowButton, skipButton], spacing: 7)
        let limitStack = DialogLayout.hStack([saveLimitButton, limitField, limitUnitLabel], spacing: 6)

        var arranged: [NSView] = [actionStack]
        if showRemember {
            arranged.append(rememberButton)
        }
        arranged.append(limitStack)

        let stack = DialogLayout.vStack(arranged, spacing: 12)
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: panelWidth),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeTelemetryWell(width wellWidth: CGFloat,
                                          requiredBytes: UInt64,
                                          currentLimitBytes: UInt64,
                                          physicalMemoryBytes: UInt64,
                                          requiredGB: UInt32,
                                          currentLimitGB: UInt32,
                                          installedRAMGB: UInt32,
                                          archivePath: String?,
                                          filePath: String?) -> SZDetailsWellView
    {
        let innerWidth = wellWidth - 24
        var wellViews: [NSView] = []
        var dividerView: NSBox?

        var pathPairs: [(String, String)] = []
        if let archivePath, !archivePath.isEmpty {
            pathPairs.append((SZL10n.string("compress.archive"), archivePath))
        }
        if let filePath, !filePath.isEmpty {
            pathPairs.append((SZL10n.colonLabel("menu.file"), filePath))
        }
        if !pathPairs.isEmpty {
            let maxKeyW = pathPairs.reduce(CGFloat(42)) { max($0, DialogLayout.measureLabelWidth($1.0, size: 12)) }
            let valMaxW = max(180, innerWidth - maxKeyW - 8)
            let pathGrid = NSGridView(numberOfColumns: 2, rows: 0)
            pathGrid.translatesAutoresizingMaskIntoConstraints = false
            pathGrid.rowSpacing = 5
            pathGrid.columnSpacing = 8
            pathGrid.rowAlignment = .firstBaseline
            pathGrid.column(at: 0).xPlacement = .leading
            pathGrid.column(at: 0).width = maxKeyW
            pathGrid.column(at: 1).xPlacement = .leading
            for (key, value) in pathPairs {
                pathGrid.addRow(with: [
                    DialogLayout.makeLabel(key, size: 12, color: .secondaryLabelColor),
                    DialogLayout.makeWrappingLabel(value, maxWidth: valMaxW, size: 11.5, monospaced: true, selectable: true),
                ])
            }
            wellViews.append(pathGrid)
            let divider = DialogLayout.makeHorizontalSeparator()
            dividerView = divider
            wellViews.append(divider)
        }

        let gauge = SZCapacityBarView(frame: .zero)
        gauge.configure(withUsedBytes: requiredBytes,
                        limitBytes: currentLimitBytes,
                        totalBytes: physicalMemoryBytes)
        wellViews.append(gauge)

        let colWidth = floor((innerWidth - 16) / 3)
        let metricsSpec: [(String, String, NSFont.Weight, NSColor)] = [
            (SZL10n.string("memory.requiredSize"), "\(requiredGB) GB", .semibold, .labelColor),
            (SZL10n.string("memory.allowedLimit"), "\(currentLimitGB) GB", .medium, .labelColor),
            (SZL10n.string("memory.ramSize"), "\(installedRAMGB) GB", .regular, .secondaryLabelColor),
        ]
        let metricColumns = metricsSpec.map { title, value, weight, color -> NSView in
            DialogLayout.vStack([
                DialogLayout.makeWrappingLabel(title, maxWidth: colWidth - 4, size: 11.5, color: .secondaryLabelColor),
                DialogLayout.makeLabel(value, size: 14, weight: weight, color: color, monospacedDigits: true),
            ], spacing: 3)
        }
        let metricsRow = DialogLayout.hStack(metricColumns, spacing: 8, alignment: .top)
        metricsRow.distribution = .fillEqually
        wellViews.append(metricsRow)

        let wellStack = DialogLayout.vStack(wellViews, spacing: 9)
        if let dividerView {
            dividerView.widthAnchor.constraint(equalTo: wellStack.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            gauge.widthAnchor.constraint(equalTo: wellStack.widthAnchor),
            metricsRow.widthAnchor.constraint(equalTo: wellStack.widthAnchor),
        ])

        let well = SZDetailsWellView(contentView: wellStack,
                                     insets: NSEdgeInsets(top: 11, left: 12, bottom: 11, right: 12))
        let minWidthConstraint = well.widthAnchor.constraint(greaterThanOrEqualToConstant: wellWidth)
        minWidthConstraint.priority = .defaultHigh
        minWidthConstraint.isActive = true
        return well
    }

    @objc private func toggleSaveLimit(_ sender: NSButton) {
        let enabled = sender.state == .on
        limitField.isEnabled = enabled
        limitUnitLabel.isEnabled = enabled
        if enabled, limitField.integerValue <= 0 {
            limitField.stringValue = "\(requiredGB)"
        }
    }

    @objc private func selectActionButton(_ sender: NSButton) {
        let shouldSkip = sender === skipButton
        allowButton.state = shouldSkip ? .off : .on
        skipButton.state = shouldSkip ? .on : .off
    }
}

@MainActor
func szPromptForMemoryLimit(requiredBytes: UInt64,
                            currentLimitBytes: UInt64,
                            archivePath: String?,
                            filePath: String?,
                            showRemember: Bool) -> SZMemoryLimitPromptResult?
{
    let accessoryView = MemoryLimitAccessoryView(requiredBytes: requiredBytes,
                                                 currentLimitBytes: currentLimitBytes,
                                                 archivePath: archivePath,
                                                 filePath: filePath,
                                                 showRemember: showRemember)
    var message = SZL10n.string("memory.requiresBigRAM")
    if accessoryView.installedRAMIsInsufficient {
        message += " \(SZL10n.string("memory.blocked"))"
    }

    let controller = SZModalDialogController(
        style: accessoryView.installedRAMIsInsufficient ? .critical : .warning,
        title: SZL10n.string("memory.usageRequest"),
        message: message,
        messagePosition: .header,
        detailsView: accessoryView.telemetryWell,
        actions: [
            SZDialogAction(title: SZL10n.string("common.cancel"), roles: .cancel),
            SZDialogAction(title: SZL10n.string("common.continue"), roles: .default),
        ],
        accessoryView: accessoryView,
        preferredFirstResponder: accessoryView.preferredFirstResponderView,
    )
    controller.shouldFinishHandler = { index in
        index != 1 || accessoryView.commitLimit()
    }
    guard controller.runModal() == 1 else { return nil }
    return SZMemoryLimitPromptResult(saveLimit: accessoryView.saveLimit,
                                     skipArchive: accessoryView.skipArchive,
                                     rememberChoice: accessoryView.rememberChoice,
                                     limitGB: accessoryView.limitGB)
}
