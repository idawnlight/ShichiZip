import AppKit

@MainActor
private final class CopyActionButton: NSButton {
    private let text: String
    private let defaultTitle = SZL10n.string("app.menu.copy")
    private var resetTask: Task<Void, Never>?

    init(text: String) {
        self.text = text
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        title = defaultTitle
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        setAccessibilityIdentifier("propertiesDialog.copy")
        target = self
        action = #selector(copyToPasteboard(_:))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        resetTask?.cancel()
    }

    override func removeFromSuperview() {
        resetTask?.cancel()
        super.removeFromSuperview()
    }

    @objc private func copyToPasteboard(_: Any?) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        resetTask?.cancel()
        guard pasteboard.setString(text, forType: .string) else {
            title = defaultTitle
            return
        }
        title = SZL10n.string("app.dialog.copied")
        resetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            title = defaultTitle
        }
    }
}

@MainActor
func szMakePropertiesDialogController(title: String,
                                      subtitle: String? = nil,
                                      icon: NSImage? = nil,
                                      rows: [SZDetailRow],
                                      copyText: String,
                                      maxVisibleHeight: CGFloat = 360) -> SZModalDialogController
{
    let maxKeyWidth = SZDetailsWellView.keyColumnWidth(for: rows)
    let maxSingleLineValueWidth = rows.reduce(CGFloat(0)) { currentMax, row in
        let measured = row.isMonospaced
            ? DialogLayout.measureTextWidth(row.value, size: 11.5, monospaced: true)
            : DialogLayout.measureTextWidth(row.value, size: 12.5, weight: .medium, monospacedDigits: true)
        return max(currentMax, measured)
    }

    // 580pt ceiling allows 64-hex-char hashes (SHA-256 / BLAKE2sp ≈ 455pt value + key + 24pt padding)
    // to render on one unbroken line while longer values (e.g. SHA-512) wrap cleanly inside the value column.
    let idealWellWidth = min(580, max(352, 24 + maxKeyWidth + 10 + maxSingleLineValueWidth + 8))
    let rawWell = SZDetailsWellView(rows: rows, maxWidth: idealWellWidth)
    let accessoryView: NSView
    if rawWell.fittingSize.height > maxVisibleHeight {
        rawWell.drawsBackground = false
        let scrollView = DialogLayout.verticalScrollView(for: rawWell, height: maxVisibleHeight)
        let outerCard = SZDetailsWellView(contentView: scrollView,
                                          insets: NSEdgeInsets(top: 2, left: 2, bottom: 2, right: 2))
        outerCard.isBordered = true
        outerCard.widthAnchor.constraint(greaterThanOrEqualToConstant: idealWellWidth).isActive = true
        accessoryView = outerCard
    } else {
        rawWell.isBordered = true
        rawWell.widthAnchor.constraint(greaterThanOrEqualToConstant: idealWellWidth).isActive = true
        accessoryView = rawWell
    }

    let subtitleView: NSView? = if let subtitle, !subtitle.isEmpty {
        DialogLayout.makeWrappingLabel(subtitle,
                                       maxWidth: max(idealWellWidth, 440),
                                       size: 11.5,
                                       color: .secondaryLabelColor,
                                       monospaced: true,
                                       selectable: true)
    } else {
        nil
    }

    return SZModalDialogController(
        style: .informational,
        title: title,
        closable: true,
        customIcon: icon,
        subtitleView: subtitleView,
        actions: [SZDialogAction(title: SZL10n.string("common.ok"), roles: [.default, .cancel])],
        accessoryView: accessoryView,
        footerAccessoryView: copyText.isEmpty ? nil : CopyActionButton(text: copyText),
    )
}

@MainActor
func szShowPropertiesDialog(title: String,
                            subtitle: String? = nil,
                            icon: NSImage? = nil,
                            rows: [SZDetailRow],
                            copyText: String,
                            maxVisibleHeight: CGFloat = 360,
                            for window: NSWindow?)
{
    let controller = szMakePropertiesDialogController(title: title,
                                                      subtitle: subtitle,
                                                      icon: icon,
                                                      rows: rows,
                                                      copyText: copyText,
                                                      maxVisibleHeight: maxVisibleHeight)
    controller.szBeginSheetOrOrderFront(for: window)
}

@MainActor
func szMakeAboutDialogController(metadata: AppBuildInfo.AboutMetadata,
                                 licenseText: String,
                                 detailsHeight: CGFloat = 260,
                                 customIcon: NSImage? = nil) -> SZModalDialogController
{
    let detailsFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
    let longestLineWidth = licenseText
        .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        .reduce(CGFloat(0)) { currentMax, line in
            max(currentMax, DialogLayout.measureTextWidth(String(line), size: 11.5, monospaced: true))
        }
    let targetWidth = min(600, max(480, longestLineWidth + 44))

    func makeMetaColumn(rows: [(String, String)]) -> NSGridView {
        let keyW = rows.reduce(CGFloat(52)) { max($0, DialogLayout.measureLabelWidth($1.0, size: 11.5, weight: .medium)) }
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 5
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .leading
        grid.column(at: 0).width = keyW
        grid.column(at: 1).xPlacement = .leading
        for (k, v) in rows {
            grid.addRow(with: [
                DialogLayout.makeLabel(k, size: 11.5, weight: .medium, color: .secondaryLabelColor),
                DialogLayout.makeLabel(v, size: 11.5, color: .labelColor, monospaced: true, selectable: true),
            ])
        }
        return grid
    }

    var leftRows: [(String, String)] = []
    if let version = metadata.version, !version.isEmpty {
        leftRows.append((SZL10n.string("column.version"), version))
    }
    if let bundleId = metadata.bundleIdentifier, !bundleId.isEmpty {
        leftRows.append((SZL10n.string("app.about.bundleIdLabel"), bundleId))
    }
    if let signing = metadata.signing, !signing.isEmpty {
        leftRows.append((SZL10n.string("app.about.signingLabel"), signing))
    }
    if let buildTimestamp = metadata.buildTimestamp, !buildTimestamp.isEmpty {
        leftRows.append((SZL10n.string("app.about.builtLabel"), buildTimestamp))
    }
    let leftMeta = makeMetaColumn(rows: leftRows)

    var rightRows: [(String, String)] = [
        (SZL10n.string("app.about.coreLabel"), metadata.coreVersion),
    ]
    if let buildSummary = metadata.buildSummary, !buildSummary.isEmpty {
        rightRows.append((SZL10n.string("app.about.buildLabel"), buildSummary))
    }
    if let sdkSummary = metadata.sdkSummary, !sdkSummary.isEmpty {
        rightRows.append((SZL10n.string("app.about.sdkLabel"), sdkSummary))
    }
    if let xcodeSummary = metadata.xcodeSummary, !xcodeSummary.isEmpty {
        rightRows.append((SZL10n.string("app.about.xcodeLabel"), xcodeSummary))
    }
    let rightMeta = makeMetaColumn(rows: rightRows)

    let metaContainer = NSView()
    metaContainer.translatesAutoresizingMaskIntoConstraints = false
    metaContainer.addSubview(leftMeta)
    metaContainer.addSubview(rightMeta)
    let halfWidth = floor((targetWidth - 48) * 0.5)
    let leftBottom = leftMeta.bottomAnchor.constraint(equalTo: metaContainer.bottomAnchor)
    leftBottom.priority = .defaultLow
    let rightBottom = rightMeta.bottomAnchor.constraint(equalTo: metaContainer.bottomAnchor)
    rightBottom.priority = .defaultLow
    NSLayoutConstraint.activate([
        leftMeta.leadingAnchor.constraint(equalTo: metaContainer.leadingAnchor),
        leftMeta.topAnchor.constraint(equalTo: metaContainer.topAnchor),
        leftMeta.bottomAnchor.constraint(lessThanOrEqualTo: metaContainer.bottomAnchor),
        leftBottom,
        leftMeta.widthAnchor.constraint(greaterThanOrEqualToConstant: halfWidth),

        rightMeta.leadingAnchor.constraint(equalTo: leftMeta.trailingAnchor, constant: 24),
        rightMeta.topAnchor.constraint(equalTo: metaContainer.topAnchor),
        rightMeta.bottomAnchor.constraint(lessThanOrEqualTo: metaContainer.bottomAnchor),
        rightBottom,
        rightMeta.trailingAnchor.constraint(lessThanOrEqualTo: metaContainer.trailingAnchor),
    ])

    let metaWell = SZDetailsWellView(contentView: metaContainer,
                                     insets: NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12))
    metaWell.widthAnchor.constraint(greaterThanOrEqualToConstant: targetWidth).isActive = true

    let subtitleView: NSView? = if let copyright = metadata.copyright, !copyright.isEmpty {
        DialogLayout.makeWrappingLabel(copyright,
                                       maxWidth: targetWidth,
                                       size: 12.5,
                                       color: .secondaryLabelColor,
                                       selectable: true)
    } else {
        nil
    }

    let scrollView = NSTextView.scrollablePlainDocumentContentTextView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.borderType = .noBorder
    let clampedDetailsHeight = max(120, min(detailsHeight, 360))
    scrollView.heightAnchor.constraint(equalToConstant: clampedDetailsHeight).isActive = true
    if let textView = scrollView.documentView as? NSTextView {
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.font = detailsFont
        textView.textColor = .labelColor
        textView.string = licenseText
    }

    let licenseWell = SZDetailsWellView(contentView: scrollView,
                                        insets: NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8))
    licenseWell.isBordered = true
    licenseWell.widthAnchor.constraint(greaterThanOrEqualToConstant: targetWidth).isActive = true

    let accessoryStack = DialogLayout.vStack([metaWell, licenseWell], spacing: 10)
    NSLayoutConstraint.activate([
        metaWell.widthAnchor.constraint(equalTo: accessoryStack.widthAnchor),
        licenseWell.widthAnchor.constraint(equalTo: accessoryStack.widthAnchor),
    ])

    return SZModalDialogController(
        style: .informational,
        title: SZL10n.string("app.menu.about", metadata.appName),
        closable: true,
        customIcon: customIcon,
        subtitleView: subtitleView,
        actions: [SZDialogAction(title: SZL10n.string("common.ok"), roles: [.default, .cancel])],
        accessoryView: accessoryStack,
    )
}
