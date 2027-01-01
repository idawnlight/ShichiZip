import Cocoa

@MainActor
extension CompressDialogController {
    static let columnSeparatorInset: CGFloat = 20

    static var updateModeOptions: [Option<SZCompressionUpdateMode>] {
        [
            Option(title: SZL10n.string("update.addReplace"), value: .add),
            Option(title: SZL10n.string("update.updateAdd"), value: .update),
            Option(title: SZL10n.string("update.freshen"), value: .fresh),
            Option(title: SZL10n.string("update.synchronize"), value: .sync),
        ]
    }

    static var pathModeOptions: [Option<SZCompressionPathMode>] {
        [
            Option(title: SZL10n.string("extract.relativePathnames"), value: .relativePaths),
            Option(title: SZL10n.string("extract.fullPathnames"), value: .fullPaths),
            Option(title: SZL10n.string("extract.absolutePathnames"), value: .absolutePaths),
        ]
    }

    static let splitVolumePresets = [
        "10M",
        "100M",
        "1000M",
        "650M - CD",
        "700M - CD",
        "4092M - FAT",
        "4480M - DVD",
        "8128M - DVD DL",
        "23040M - BD",
    ]

    @MainActor
    enum CompressDialogLayout {
        @MainActor
        struct Column {
            let labelWidth: CGFloat
            let controlWidth: CGFloat
            var width: CGFloat { labelWidth + 8 + controlWidth }

            func makePopup(_ identifier: String, owner: CompressDialogController? = nil,
                           action: Selector? = nil) -> NSPopUpButton
            {
                let popup = NSPopUpButton(frame: .zero, pullsDown: false)
                popup.translatesAutoresizingMaskIntoConstraints = false
                popup.target = owner
                popup.action = action
                popup.setContentCompressionResistancePriority(.required, for: .vertical)
                popup.setContentHuggingPriority(.required, for: .vertical)
                popup.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true
                popup.setAccessibilityIdentifier(identifier)
                return popup
            }

            func grid() -> NSGridView {
                DialogLayout.makeFormGrid(labelWidth: labelWidth, controlWidth: controlWidth)
            }

            func label(_ title: String) -> NSTextField {
                DialogLayout.makeFormLabel(title, maxWidth: labelWidth)
            }

            func stack(_ top: NSView, _ middle: NSView, _ bottom: NSView) -> NSView {
                let stack = DialogLayout.vStack([
                    top, DialogLayout.makeHorizontalSeparator(width: width),
                    middle, DialogLayout.makeHorizontalSeparator(width: width), bottom,
                ], spacing: 12)
                stack.widthAnchor.constraint(equalToConstant: width).isActive = true
                return stack
            }
        }

        static func columns() -> (left: Column, right: Column) {
            func labelWidth(_ titles: [String]) -> CGFloat {
                min(136, titles.lazy.map { DialogLayout.measureLabelWidth($0) }.max() ?? 84)
            }
            let leftLabel = labelWidth([
                SZL10n.string("compress.compressionLevel"), SZL10n.string("compress.compressionMethod"),
                SZL10n.colonLabel("column.dictionary"), SZL10n.string("benchmark.memoryUsage"),
                SZL10n.string("compress.wordSize"), SZL10n.string("app.compress.order"),
                SZL10n.string("compress.solidBlockSize"), SZL10n.string("split.toVolumesBytes"),
                SZL10n.string("compress.parameters"), SZL10n.string("compress.cpuThreads"),
                SZL10n.string("app.compress.memoryLimitShort"),
            ])
            let rightLabel = labelWidth([
                SZL10n.string("compress.updateMode"), SZL10n.string("extract.pathMode"),
                SZL10n.colonLabel("column.method"), SZL10n.colonLabel("password.password"),
                SZL10n.string("password.reenterPassword"),
            ])
            let optionsWidth = [
                SZL10n.string("app.compress.excludeMacResources"), SZL10n.string("app.compress.excludeOfficeLockFiles"),
                SZL10n.string("compress.compressShared"), SZL10n.string("compress.createSFX"),
                SZL10n.string("compress.deleteAfter"),
            ].lazy.map { DialogLayout.measureLabelWidth($0, size: 13) + 28 }.max() ?? 240
            let updateWidth = CompressDialogController.updateModeOptions.lazy
                .map { DialogLayout.measureLabelWidth($0.title, size: 13) + 44 }.max() ?? 220
            return (Column(labelWidth: leftLabel, controlWidth: 236),
                    Column(labelWidth: rightLabel, controlWidth: max(220, updateWidth, optionsWidth - rightLabel - 8)))
        }

        static func checkbox(_ identifier: String, title: String, checked: Bool,
                             owner: CompressDialogController? = nil, action: Selector? = nil) -> NSButton
        {
            let button = NSButton(checkboxWithTitle: title, target: owner, action: action)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.state = checked ? .on : .off
            button.setContentCompressionResistancePriority(.required, for: .vertical)
            button.setContentHuggingPriority(.required, for: .vertical)
            button.setAccessibilityIdentifier(identifier)
            return button
        }

        static func makeContentView(output: NSView, left: NSView, right: NSView, width: CGFloat) -> NSView {
            let sepInset = CompressDialogController.columnSeparatorInset
            let separator = DialogLayout.makeVerticalSeparator()
            let columns = NSView()
            columns.translatesAutoresizingMaskIntoConstraints = false
            columns.widthAnchor.constraint(equalToConstant: width).isActive = true
            columns.addSubview(left)
            columns.addSubview(separator)
            columns.addSubview(right)
            // Only the divider spans the taller column. Tying both stack bottoms to it
            // stretches the shorter column's grid rows, including the encryption controls.
            NSLayoutConstraint.activate([
                left.leadingAnchor.constraint(equalTo: columns.leadingAnchor),
                left.topAnchor.constraint(equalTo: columns.topAnchor),
                left.bottomAnchor.constraint(lessThanOrEqualTo: columns.bottomAnchor),
                separator.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: sepInset),
                separator.topAnchor.constraint(equalTo: columns.topAnchor, constant: 2),
                separator.bottomAnchor.constraint(equalTo: columns.bottomAnchor, constant: -2),
                right.leadingAnchor.constraint(equalTo: separator.trailingAnchor, constant: sepInset),
                right.trailingAnchor.constraint(equalTo: columns.trailingAnchor),
                right.topAnchor.constraint(equalTo: columns.topAnchor),
                right.bottomAnchor.constraint(lessThanOrEqualTo: columns.bottomAnchor),
            ])
            let root = DialogLayout.vStack([output, columns], spacing: 14)
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: width).isActive = true
            return root
        }

        static func makeTitledSection(title: String,
                                      rows: [NSView]) -> NSView
        {
            let heading = DialogLayout.makeSectionHeading(title)
            let content = DialogLayout.vStack(rows, spacing: 8)
            let well = SZDetailsWellView(contentView: content,
                                         insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
            let section = DialogLayout.vStack([heading, well], spacing: 6)
            well.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
            return section
        }

        static func makeOutputTargetWell(archiveLabelTitle: String,
                                         pathField: NSComboBox,
                                         formatLabelTitle: String,
                                         formatPopup: NSPopUpButton,
                                         browseButton: NSButton,
                                         width: CGFloat) -> SZDetailsWellView
        {
            let archiveLabel = DialogLayout.makeLabel(archiveLabelTitle, size: 12.5, weight: .medium)
            archiveLabel.setContentHuggingPriority(.required, for: .horizontal)
            pathField.setAccessibilityTitleUIElement(archiveLabel)

            let formatLabel = DialogLayout.makeLabel(formatLabelTitle, size: 12.5, weight: .medium)
            formatLabel.setContentHuggingPriority(.required, for: .horizontal)
            formatPopup.setAccessibilityTitleUIElement(formatLabel)

            // Single-line mixed control bar uses .centerY so all 24pt bezels align to exact pixel center.
            let row = DialogLayout.hStack([archiveLabel, pathField, formatLabel, formatPopup, browseButton],
                                          spacing: 8,
                                          alignment: .centerY)
            row.setContentCompressionResistancePriority(.required, for: .vertical)

            let well = SZDetailsWellView(contentView: row,
                                         insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
            well.widthAnchor.constraint(equalToConstant: width).isActive = true
            return well
        }

        static func makeMemoryBudgetWell(gauge: SZCapacityBarView,
                                         compressionLabel: NSTextField,
                                         decompressionLabel: NSTextField,
                                         width: CGFloat) -> SZDetailsWellView
        {
            let innerWidth = width - 24
            gauge.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true

            let metricsRow = NSView()
            metricsRow.translatesAutoresizingMaskIntoConstraints = false
            metricsRow.widthAnchor.constraint(equalToConstant: innerWidth).isActive = true
            metricsRow.addSubview(compressionLabel)
            metricsRow.addSubview(decompressionLabel)

            decompressionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            compressionLabel.usesSingleLineMode = true
            compressionLabel.setContentCompressionResistancePriority(.init(49), for: .horizontal)
            compressionLabel.lineBreakMode = .byTruncatingTail

            NSLayoutConstraint.activate([
                compressionLabel.leadingAnchor.constraint(equalTo: metricsRow.leadingAnchor),
                compressionLabel.topAnchor.constraint(equalTo: metricsRow.topAnchor),
                compressionLabel.bottomAnchor.constraint(equalTo: metricsRow.bottomAnchor),

                decompressionLabel.leadingAnchor.constraint(greaterThanOrEqualTo: compressionLabel.trailingAnchor, constant: 8),
                decompressionLabel.trailingAnchor.constraint(equalTo: metricsRow.trailingAnchor),
                decompressionLabel.centerYAnchor.constraint(equalTo: compressionLabel.centerYAnchor),
            ])

            let stack = DialogLayout.vStack([gauge, metricsRow], spacing: 5)
            let well = SZDetailsWellView(contentView: stack,
                                         insets: NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12))
            well.widthAnchor.constraint(equalToConstant: width).isActive = true
            return well
        }

        static func makeSubtitleRow(sourcePath: String,
                                    selectionSummary: String,
                                    width: CGFloat) -> (view: NSView, summary: NSTextField?)
        {
            let pathLabel = DialogLayout.makeLabel(sourcePath,
                                                   size: 12,
                                                   color: .secondaryLabelColor,
                                                   monospaced: true,
                                                   selectable: true)
            pathLabel.usesSingleLineMode = true
            pathLabel.lineBreakMode = .byTruncatingMiddle
            pathLabel.toolTip = sourcePath
            pathLabel.setAccessibilityIdentifier("compress.sourcePath")
            // A display-only string must yield before Auto Layout's fitting-size priority (50).
            pathLabel.setContentCompressionResistancePriority(.init(49), for: .horizontal)

            let row = NSView()
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: width).isActive = true
            row.addSubview(pathLabel)

            if selectionSummary.isEmpty {
                NSLayoutConstraint.activate([
                    pathLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                    pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
                    pathLabel.topAnchor.constraint(equalTo: row.topAnchor),
                    pathLabel.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                ])
                return (row, nil)
            }

            let summaryLabel = DialogLayout.makeLabel(selectionSummary,
                                                      size: 12,
                                                      color: .secondaryLabelColor)
            summaryLabel.usesSingleLineMode = true
            summaryLabel.lineBreakMode = .byTruncatingTail
            summaryLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            row.addSubview(summaryLabel)

            NSLayoutConstraint.activate([
                pathLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                pathLabel.topAnchor.constraint(equalTo: row.topAnchor),
                pathLabel.bottomAnchor.constraint(equalTo: row.bottomAnchor),

                summaryLabel.leadingAnchor.constraint(greaterThanOrEqualTo: pathLabel.trailingAnchor, constant: 12),
                summaryLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                summaryLabel.centerYAnchor.constraint(equalTo: pathLabel.centerYAnchor),
            ])
            return (row, summaryLabel)
        }
    }
}

// MARK: - Compression form sections

extension CompressDialogController.CompressDialogControls {
    typealias Column = CompressDialogController.CompressDialogLayout.Column

    func makeOutputSection(owner: CompressDialogController, path: String, width: CGFloat) -> NSView {
        archivePathField.usesDataSource = false
        archivePathField.completes = false
        archivePathField.isEditable = true
        archivePathField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        archivePathField.addItems(withObjectValues: owner.archivePathHistory.entries())
        archivePathField.stringValue = path
        archivePathField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        archivePathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        archivePathField.widthAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        archivePathField.setAccessibilityIdentifier("compress.archivePath")

        formatPopup.translatesAutoresizingMaskIntoConstraints = false
        formatPopup.target = owner
        formatPopup.action = #selector(CompressDialogController.formatChanged(_:))
        formatPopup.setContentHuggingPriority(.required, for: .horizontal)
        formatPopup.setContentCompressionResistancePriority(.required, for: .vertical)
        formatPopup.setContentHuggingPriority(.required, for: .vertical)
        formatPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 82).isActive = true
        formatPopup.setAccessibilityIdentifier("compress.format")

        browseButton.translatesAutoresizingMaskIntoConstraints = false
        browseButton.bezelStyle = .rounded
        browseButton.setContentHuggingPriority(.required, for: .horizontal)
        browseButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        browseButton.setContentCompressionResistancePriority(.required, for: .vertical)
        browseButton.setContentHuggingPriority(.required, for: .vertical)
        browseButton.setAccessibilityIdentifier("compress.browseButton")
        return CompressDialogController.CompressDialogLayout.makeOutputTargetWell(
            archiveLabelTitle: SZL10n.string("app.compress.saveAs"), pathField: archivePathField,
            formatLabelTitle: SZL10n.string("compress.archiveFormat"), formatPopup: formatPopup,
            browseButton: browseButton, width: width,
        )
    }

    func makeCompressionSection(_ column: Column) -> NSView {
        levelSlider.translatesAutoresizingMaskIntoConstraints = false
        levelSlider.controlSize = .small
        levelSlider.isContinuous = true
        levelSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        levelSlider.setContentCompressionResistancePriority(.required, for: .vertical)
        levelSlider.setAccessibilityIdentifier("compress.levelSlider")
        levelMinCaptionLabel.setContentHuggingPriority(.required, for: .horizontal)
        levelMaxCaptionLabel.setContentHuggingPriority(.required, for: .horizontal)
        let sliderRow = DialogLayout.hStack([levelMinCaptionLabel, levelSlider, levelMaxCaptionLabel], spacing: 6)
        sliderRow.widthAnchor.constraint(equalToConstant: column.controlWidth).isActive = true
        // Toggling discrete ticks must not change the height of the rows below.
        sliderRow.heightAnchor.constraint(equalToConstant: 20).isActive = true
        solidPopup.addItems(withTitles: CompressDialogController.solidOptions.map(\.title))

        let grid = column.grid()
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("compress.compressionLevel")), control: levelPopup)
        let slider = grid.addRow(with: [NSGridCell.emptyContentView, sliderRow])
        slider.topPadding = -2
        slider.bottomPadding = 2
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("compress.compressionMethod")), control: methodPopup)
        DialogLayout.addLabeledRow(to: grid, label: dictionaryLabel, control: dictionaryPopup)
        DialogLayout.addLabeledRow(to: grid, label: wordLabel, control: wordPopup)
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("compress.solidBlockSize")), control: solidPopup)
        return DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("app.settings.compression")), grid,
        ], spacing: 8)
    }

    func makeVolumesSection(_ column: Column, state: CompressDialogController.CompressDialogState) -> NSView {
        splitVolumesField.usesDataSource = false
        splitVolumesField.completes = false
        splitVolumesField.isEditable = true
        splitVolumesField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        splitVolumesField.placeholderString = SZL10n.string("app.compress.splitPlaceholder")
        splitVolumesField.addItems(withObjectValues: CompressDialogController.splitVolumePresets)
        splitVolumesField.stringValue = state.splitVolumes
        splitVolumesField.widthAnchor.constraint(equalToConstant: column.controlWidth).isActive = true
        splitVolumesField.setAccessibilityIdentifier("compress.splitVolumes")

        parametersField.translatesAutoresizingMaskIntoConstraints = false
        parametersField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        parametersField.stringValue = state.parameters
        parametersField.placeholderString = "e.g. d=64m fb=273"
        parametersField.setContentCompressionResistancePriority(.required, for: .vertical)
        parametersField.setContentHuggingPriority(.required, for: .vertical)
        parametersField.widthAnchor.constraint(equalToConstant: column.controlWidth).isActive = true
        parametersField.setAccessibilityIdentifier("compress.parameters")

        let grid = column.grid()
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("split.toVolumesBytes")), control: splitVolumesField)
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("compress.parameters")), control: parametersField)
        return DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("app.compress.section.volumes")), grid,
        ], spacing: 8)
    }

    func makePerformanceSection(_ column: Column, owner: CompressDialogController,
                                state: CompressDialogController.CompressDialogState) -> NSView
    {
        threadField.usesDataSource = false
        threadField.completes = false
        threadField.isEditable = true
        threadField.addItems(withObjectValues: ["Auto"] + CompressDialogController.threadChoices())
        threadField.stringValue = state.threadText
        threadField.delegate = owner
        threadField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        threadField.setAccessibilityIdentifier("compress.threads")
        threadInfoLabel.setContentHuggingPriority(.required, for: .horizontal)
        threadInfoLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let threadRow = DialogLayout.hStack([threadField, threadInfoLabel], spacing: 6)
        threadRow.setContentCompressionResistancePriority(.required, for: .vertical)
        threadRow.heightAnchor.constraint(equalTo: threadField.heightAnchor).isActive = true
        threadRow.widthAnchor.constraint(equalToConstant: column.controlWidth).isActive = true
        let options = CompressDialogController.makeMemoryUsageOptions(preferredSpec: state.memoryUsageSpec)
        CompressDialogController.populateMemoryUsagePopup(memoryUsagePopup, with: options, selectedSpec: state.memoryUsageSpec)

        let grid = column.grid()
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("compress.cpuThreads")),
                                   control: threadRow, accessibilityTarget: threadField)
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("app.compress.memoryLimitShort")),
                                   control: memoryUsagePopup)
        let well = CompressDialogController.CompressDialogLayout.makeMemoryBudgetWell(
            gauge: memoryBudgetBar, compressionLabel: compressionMemoryLabel,
            decompressionLabel: decompressionMemoryLabel, width: column.width,
        )
        return DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("app.compress.section.performance")), grid, well,
        ], spacing: 8)
    }

    func makeUpdateSection(_ column: Column, state: CompressDialogController.CompressDialogState) -> NSView {
        let updateOptions = CompressDialogController.updateModeOptions
        updateModePopup.addItems(withTitles: updateOptions.map(\.title))
        if let index = updateOptions.firstIndex(where: { $0.value == state.updateMode }) {
            updateModePopup.selectItem(at: index)
        }
        let pathOptions = CompressDialogController.pathModeOptions
        pathModePopup.addItems(withTitles: pathOptions.map(\.title))
        if let index = pathOptions.firstIndex(where: { $0.value == state.pathMode }) {
            pathModePopup.selectItem(at: index)
        }

        let grid = column.grid()
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("compress.updateMode")), control: updateModePopup)
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("extract.pathMode")), control: pathModePopup)
        return DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("app.compress.section.updateAndPaths")), grid,
        ], spacing: 8)
    }

    func makeFileOptionsSection(_: Column) -> NSView {
        excludeOfficeLockFilesCheckbox.toolTip = SZL10n.string("app.compress.excludeOfficeLockFilesHelp")
        let checks = DialogLayout.vStack([
            excludeMacResourceFilesCheckbox,
            excludeOfficeLockFilesCheckbox,
            openSharedCheckbox,
            createSFXCheckbox,
            deleteAfterCheckbox,
        ], spacing: 8)
        return DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("compress.options")), checks,
        ], spacing: 8)
    }

    func makeEncryptionSection(_ column: Column) -> NSView {
        for field in [passwordField, confirmationField] {
            field.widthAnchor.constraint(equalToConstant: column.controlWidth).isActive = true
            field.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        let grid = column.grid()
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.colonLabel("column.method")), control: encryptionPopup)
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.colonLabel("password.password")), control: passwordField)
        DialogLayout.addLabeledRow(to: grid, label: column.label(SZL10n.string("password.reenterPassword")), control: confirmationField)
        grid.addRow(with: [NSGridCell.emptyContentView, showPasswordCheckbox]).topPadding = -2
        grid.addRow(with: [NSGridCell.emptyContentView, encryptNamesCheckbox]).topPadding = -2
        return DialogLayout.vStack([
            DialogLayout.makeSectionHeading(SZL10n.string("compress.encryption")), grid,
        ], spacing: 8)
    }

    func makeAdvancedOptionsFooter(owner: CompressDialogController) -> NSView {
        let button = NSButton(title: SZL10n.string("app.compress.advancedOptions"), target: owner,
                              action: #selector(CompressDialogController.showAdvancedOptions(_:)))
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        button.setAccessibilityIdentifier("compress.advancedOptions")
        advancedOptionsSummaryLabel.setAccessibilityIdentifier("compress.advancedSummary")
        advancedOptionsSummaryLabel.usesSingleLineMode = true
        advancedOptionsSummaryLabel.lineBreakMode = .byTruncatingTail
        advancedOptionsSummaryLabel.cell?.wraps = false
        advancedOptionsSummaryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        advancedOptionsSummaryLabel.setContentCompressionResistancePriority(.init(49), for: .horizontal)
        return DialogLayout.hStack([button, advancedOptionsSummaryLabel], spacing: 8)
    }
}
