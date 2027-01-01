import AppKit
import QuartzCore

struct SZDetailRow: Sendable {
    let label: String
    let value: String
    let isMonospaced: Bool

    init(label: String, value: String, monospaced: Bool) {
        self.label = label
        self.value = value
        isMonospaced = monospaced
    }
}

/// Recessed container for path details, properties and telemetry panels.
@MainActor
final class SZDetailsWellView: NSView {
    var isBordered = false {
        didSet { if isBordered != oldValue { needsDisplay = true } }
    }

    var drawsBackground = true {
        didSet { if drawsBackground != oldValue { needsDisplay = true } }
    }

    private var rowViews: [NSView] = []
    private var valueLabels: [NSTextField] = []

    init(contentView: NSView, insets: NSEdgeInsets) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func keyColumnWidth(for rows: [SZDetailRow]) -> CGFloat {
        min(140, rows.reduce(CGFloat(44)) { max($0, DialogLayout.measureLabelWidth($1.label, size: 12)) })
    }

    convenience init(rows: [SZDetailRow], maxWidth: CGFloat) {
        let keyWidth = Self.keyColumnWidth(for: rows)
        let columnSpacing: CGFloat = 10
        let insets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        let overhead = insets.left + keyWidth + columnSpacing + insets.right
        let valueWidth = max(180, maxWidth - overhead)
        let stack = DialogLayout.vStack([], spacing: 6)
        stack.setContentHuggingPriority(.required, for: .vertical)
        self.init(contentView: stack, insets: insets)

        for (index, row) in rows.enumerated() {
            let key = DialogLayout.makeLabel(row.label, size: 12, color: .secondaryLabelColor)
            key.setAccessibilityIdentifier("detailsWell.key.\(index)")
            key.lineBreakMode = .byTruncatingTail
            key.setContentHuggingPriority(.defaultLow, for: .horizontal)
            key.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

            let value = DialogLayout.makeWrappingLabel(row.value,
                                                       maxWidth: valueWidth,
                                                       size: row.isMonospaced ? 11.5 : 12.5,
                                                       weight: row.isMonospaced ? .regular : .medium,
                                                       monospaced: row.isMonospaced,
                                                       monospacedDigits: !row.isMonospaced,
                                                       selectable: true)
            value.setAccessibilityIdentifier("detailsWell.value.\(index)")
            value.setAccessibilityTitleUIElement(key)
            value.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            valueLabels.append(value)

            let rowView = NSView()
            rowView.translatesAutoresizingMaskIntoConstraints = false
            rowView.addSubview(key)
            rowView.addSubview(value)
            stack.addArrangedSubview(rowView)
            rowViews.append(rowView)

            let valueTop = value.topAnchor.constraint(equalTo: rowView.topAnchor)
            valueTop.priority = .defaultHigh
            let valueBottom = value.bottomAnchor.constraint(equalTo: rowView.bottomAnchor)
            valueBottom.priority = .defaultHigh
            let keyBottom = key.bottomAnchor.constraint(equalTo: rowView.bottomAnchor)
            keyBottom.priority = .defaultLow
            NSLayoutConstraint.activate([
                rowView.widthAnchor.constraint(equalTo: stack.widthAnchor),
                key.leadingAnchor.constraint(equalTo: rowView.leadingAnchor),
                key.widthAnchor.constraint(equalToConstant: keyWidth),
                value.leadingAnchor.constraint(equalTo: key.trailingAnchor, constant: columnSpacing),
                value.trailingAnchor.constraint(equalTo: rowView.trailingAnchor),
                key.firstBaselineAnchor.constraint(equalTo: value.firstBaselineAnchor),
                key.topAnchor.constraint(greaterThanOrEqualTo: rowView.topAnchor),
                value.topAnchor.constraint(greaterThanOrEqualTo: rowView.topAnchor),
                key.bottomAnchor.constraint(lessThanOrEqualTo: rowView.bottomAnchor),
                value.bottomAnchor.constraint(lessThanOrEqualTo: rowView.bottomAnchor),
                valueTop, valueBottom, keyBottom,
            ])
        }
    }

    func setValue(_ value: String, forRowAt index: Int) {
        guard valueLabels.indices.contains(index) else { return }
        valueLabels[index].stringValue = value
    }

    func setRowHidden(_ hidden: Bool, at index: Int) {
        guard rowViews.indices.contains(index) else { return }
        rowViews[index].isHidden = hidden
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.cornerCurve = .continuous
        guard drawsBackground else {
            layer.cornerRadius = 0
            layer.backgroundColor = nil
            layer.borderWidth = 0
            layer.borderColor = nil
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill: NSColor = if isBordered {
            isDark ? NSColor(white: 1, alpha: 0.04) : .controlBackgroundColor
        } else {
            isDark ? NSColor(white: 1, alpha: 0.065) : NSColor(white: 0, alpha: 0.045)
        }
        layer.cornerRadius = isBordered ? 7.5 : 8
        layer.backgroundColor = fill.cgColor
        layer.borderWidth = isBordered ? 1 : 0
        layer.borderColor = isBordered ? NSColor.separatorColor.cgColor : nil
    }
}

@MainActor
extension DialogLayout {
    static let issueListWidth: CGFloat = 420

    static func makeIssueListSection(issues: [SZArchiveUpdateIssue], totalIssueCount: UInt64,
                                     issuesTruncated: Bool, severity: OperationIssueSeverity) -> NSStackView
    {
        let color: NSColor = severity == .error ? .systemRed : .systemOrange
        let summary = makeLabel(severity.summary(totalIssueCount: totalIssueCount),
                                size: 12, weight: .semibold, color: color)
        summary.setAccessibilityIdentifier("issueList.summary")

        let rows = vStack([], spacing: 10)
        rows.edgeInsets = NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12)
        let preferredWidth = rows.widthAnchor.constraint(equalToConstant: issueListWidth)
        preferredWidth.priority = .defaultHigh
        preferredWidth.isActive = true
        for (index, issue) in issues.enumerated() {
            if index > 0 {
                let divider = makeHorizontalSeparator()
                rows.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -24).isActive = true
            }
            let row = makeIssueRow(issue, color: color)
            row.setAccessibilityIdentifier("operationProgress.issue.\(index)")
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -24).isActive = true
        }

        let height = min(max(36, ceil(rows.fittingSize.height)), 230)
        let scroll = verticalScrollView(for: rows, height: height)
        scroll.setAccessibilityIdentifier("operationProgress.issues")
        let well = SZDetailsWellView(contentView: scroll, insets: NSEdgeInsets())
        well.isBordered = true
        well.widthAnchor.constraint(equalToConstant: issueListWidth).isActive = true

        let section = vStack([summary, well], spacing: 5)
        if issuesTruncated {
            let text = SZL10n.labelValue("progress.processed", value: "\(issues.count) / \(totalIssueCount)")
            let footer = makeLabel(text, size: 11.5, color: .secondaryLabelColor, monospacedDigits: true)
            footer.setAccessibilityIdentifier("issueList.truncated")
            section.addArrangedSubview(footer)
            section.setCustomSpacing(7, after: well)
        }
        return section
    }

    private static func makeIssueRow(_ issue: SZArchiveUpdateIssue, color: NSColor) -> NSView {
        let symbolView = NSImageView()
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        let stage = OperationProgressModel.issueStageText(issue.stage)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [color]))
        symbolView.image = NSImage(systemSymbolName: issueSymbol(for: issue.stage), accessibilityDescription: stage)?
            .withSymbolConfiguration(config)
        symbolView.toolTip = stage
        NSLayoutConstraint.activate([
            symbolView.widthAnchor.constraint(equalToConstant: 17),
            symbolView.heightAnchor.constraint(equalToConstant: 17),
        ])

        let textWidth = issueListWidth - 24 - 17 - 8
        let text = vStack([], spacing: 3)
        if !issue.path.isEmpty {
            text.addArrangedSubview(makeWrappingLabel(issue.path, maxWidth: textWidth, size: 11.5, weight: .medium,
                                                      monospaced: true, selectable: true))
        }
        text.addArrangedSubview(makeWrappingLabel(OperationProgressModel.issueMessage(issue), maxWidth: textWidth,
                                                  size: 12, color: .secondaryLabelColor, selectable: true))
        return hStack([symbolView, text], spacing: 8, alignment: .top)
    }

    private static func issueSymbol(for stage: SZArchiveUpdateIssueStage) -> String {
        switch stage {
        case .scan: "magnifyingglass"
        case .open: "doc.badge.ellipsis"
        case .read: "doc.text.magnifyingglass"
        case .update: "arrow.triangle.2.circlepath"
        case .extract: "arrow.up.doc"
        case .test: "exclamationmark.shield"
        case .delete: "trash"
        @unknown default: "exclamationmark.circle"
        }
    }
}

@MainActor
final class SZCapacityBarView: NSView {
    var usedFraction: Double = 0 {
        didSet { if abs(usedFraction - oldValue) > 0.0005 { needsDisplay = true } }
    }

    var limitFraction: Double = -1 {
        didSet { if abs(limitFraction - oldValue) > 0.0005 { needsDisplay = true } }
    }

    var isExceedingLimit = false {
        didSet { if isExceedingLimit != oldValue { needsDisplay = true } }
    }

    var isInsufficientCapacity = false {
        didSet { if isInsufficientCapacity != oldValue { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 12) }

    func configure(withUsedBytes usedBytes: UInt64, limitBytes: UInt64, totalBytes: UInt64) {
        let denominator = Double(totalBytes > 0 ? totalBytes : max(usedBytes, limitBytes, 1))
        usedFraction = min(Double(usedBytes) / denominator, 1)
        limitFraction = limitBytes > 0 ? min(Double(limitBytes) / denominator, 1) : -1
        isExceedingLimit = limitBytes > 0 && usedBytes > limitBytes
        isInsufficientCapacity = totalBytes > 0 && usedBytes > totalBytes
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let width = bounds.width
        guard width > 2 else { return }
        func bar(_ width: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: NSRect(x: 0, y: 2.5, width: width, height: 7), xRadius: 3.5, yRadius: 3.5)
        }
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        bar(width).fill()

        if usedFraction > 0 {
            let usedBar = bar(min(width, max(6, width * usedFraction)))
            if isInsufficientCapacity {
                NSColor.systemRed.withAlphaComponent(0.86).setFill()
                usedBar.fill()
            } else if isExceedingLimit, limitFraction > 0 {
                NSColor.systemOrange.withAlphaComponent(0.86).setFill()
                usedBar.fill()
                let safeWidth = width * limitFraction
                if safeWidth > 1 {
                    NSGraphicsContext.saveGraphicsState()
                    usedBar.addClip()
                    NSColor.controlAccentColor.withAlphaComponent(0.78).setFill()
                    NSRect(x: 0, y: 2.5, width: safeWidth, height: 7).fill()
                    NSGraphicsContext.restoreGraphicsState()
                }
            } else {
                NSColor.controlAccentColor.withAlphaComponent(0.84).setFill()
                usedBar.fill()
            }
        }
        if limitFraction > 0, limitFraction < 1 {
            let tickX = min(max(width * limitFraction - 0.75, 0), width - 1.5)
            NSColor.labelColor.withAlphaComponent(0.68).setFill()
            NSRect(x: tickX, y: 0, width: 1.5, height: bounds.height).fill()
        }
    }
}

/// Matches the baseline of adjacent 24pt push and pop-up buttons.
@MainActor
final class SZAlignedComboBox: NSComboBox {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var firstBaselineOffsetFromTop: CGFloat { 16.75 }
    override var lastBaselineOffsetFromBottom: CGFloat { 7.25 }
}
