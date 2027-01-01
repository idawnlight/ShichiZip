import AppKit

/// Activity-Monitor-style rolling throughput area chart backed by OperationProgressModel.speedHistory.
@MainActor
private final class ThroughputSparklineView: NSView {
    let captionLabel = DialogLayout.makeLabel("",
                                              size: 10.5,
                                              weight: .medium,
                                              color: .secondaryLabelColor)
    let speedLabel = DialogLayout.makeLabel("—",
                                            size: 13,
                                            weight: .semibold,
                                            color: .labelColor,
                                            monospacedDigits: true)

    var samplesProvider: (() -> [Double])?
    private var lastRevision = -1
    private var cachedGradient: NSGradient?
    private var cachedGradientDark: Bool?
    private var cachedAccentCGColor: CGColor?

    func updateIfNeeded(revision: Int) {
        guard revision != lastRevision else { return }
        lastRevision = revision
        needsDisplay = true
    }

    init(width: CGFloat = 187, height: CGFloat = 78) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height),
        ])

        captionLabel.lineBreakMode = .byTruncatingTail
        speedLabel.lineBreakMode = .byTruncatingTail
        speedLabel.setAccessibilityIdentifier("operationProgress.speed")
        speedLabel.setAccessibilityTitleUIElement(captionLabel)

        let headerStack = DialogLayout.vStack([captionLabel, speedLabel], spacing: 2)
        addSubview(headerStack)
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: topAnchor),
            headerStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override var isFlipped: Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let gridColor = isDark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.06)
        gridColor.setFill()
        for frac in [0.44, 0.74] as [CGFloat] {
            NSRect(x: 0, y: (bounds.height * frac).rounded(), width: bounds.width, height: 0.5).fill()
        }

        guard let samples = samplesProvider?(), !samples.isEmpty else { return }

        let peak = max(samples.max() ?? 1, 1)
        let normalized: [CGFloat] = if samples.count == 1 {
            [CGFloat(samples[0] / peak) * 0.85, CGFloat(samples[0] / peak) * 0.85]
        } else {
            samples.map { CGFloat(min(max($0 / peak, 0.04), 1.0)) * 0.88 }
        }

        let topPad: CGFloat = 32
        let botPad: CGFloat = 4
        let plotHeight = max(12, bounds.height - topPad - botPad)
        let plotWidth = max(12, bounds.width - 5)
        let stepX = plotWidth / CGFloat(max(normalized.count - 1, 1))

        func point(at index: Int) -> NSPoint {
            NSPoint(x: CGFloat(index) * stepX,
                    y: topPad + plotHeight * (1.0 - normalized[index]))
        }

        let strokePath = NSBezierPath()
        strokePath.move(to: point(at: 0))
        for index in 1 ..< normalized.count {
            let prev = point(at: index - 1)
            let curr = point(at: index)
            let midX = (prev.x + curr.x) * 0.5
            strokePath.curve(to: curr,
                             controlPoint1: NSPoint(x: midX, y: prev.y),
                             controlPoint2: NSPoint(x: midX, y: curr.y))
        }

        let fillPath = strokePath.copy() as! NSBezierPath
        let lastPoint = point(at: normalized.count - 1)
        fillPath.line(to: NSPoint(x: lastPoint.x, y: bounds.height))
        fillPath.line(to: NSPoint(x: 0, y: bounds.height))
        fillPath.close()

        let accent = NSColor.controlAccentColor
        let accentCG = accent.cgColor
        if cachedGradient == nil || cachedGradientDark != isDark || cachedAccentCGColor != accentCG {
            cachedGradient = NSGradient(starting: accent.withAlphaComponent(isDark ? 0.30 : 0.24),
                                        ending: accent.withAlphaComponent(0.02))
            cachedGradientDark = isDark
            cachedAccentCGColor = accentCG
        }
        NSGraphicsContext.saveGraphicsState()
        fillPath.addClip()
        cachedGradient?.draw(in: bounds, angle: 90)
        NSGraphicsContext.restoreGraphicsState()

        accent.withAlphaComponent(0.88).setStroke()
        strokePath.lineWidth = 1.6
        strokePath.lineJoinStyle = .round
        strokePath.stroke()

        let haloRect = NSRect(x: lastPoint.x - 4.5, y: lastPoint.y - 4.5, width: 9, height: 9)
        accent.withAlphaComponent(0.22).setFill()
        NSBezierPath(ovalIn: haloRect).fill()

        let dotRect = NSRect(x: lastPoint.x - 2.5, y: lastPoint.y - 2.5, width: 5, height: 5)
        accent.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }
}

/// Disclosure header shared by live warnings and extract/test failures.
@MainActor
final class LiveWarningDisclosureHeaderView: NSView {
    private let chevronView = NSImageView()
    private let warningBadgeView = NSImageView()
    let titleLabel = DialogLayout.makeLabel("", size: 12, weight: .medium, color: .labelColor)
    var onToggle: (() -> Void)?

    var isError = false {
        didSet {
            if isError != oldValue { updateBadge() }
        }
    }

    var isExpanded = true {
        didSet {
            guard isExpanded != oldValue else { return }
            updateChevron()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        warningBadgeView.translatesAutoresizingMaskIntoConstraints = false

        updateBadge()
        NSLayoutConstraint.activate([
            chevronView.widthAnchor.constraint(equalToConstant: 13),
            chevronView.heightAnchor.constraint(equalToConstant: 13),
            warningBadgeView.widthAnchor.constraint(equalToConstant: 16),
            warningBadgeView.heightAnchor.constraint(equalToConstant: 16),
        ])

        let row = DialogLayout.hStack([chevronView, warningBadgeView, titleLabel],
                                      spacing: 5,
                                      alignment: .centerY)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updateChevron()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func accessibilityLabel() -> String? {
        titleLabel.stringValue
    }

    override func accessibilityPerformPress() -> Bool {
        onToggle?()
        return true
    }

    override func mouseDown(with _: NSEvent) {
        onToggle?()
    }

    private func updateBadge() {
        let style: SZDialogStyle = isError ? .critical : .warning
        warningBadgeView.image = style.symbolImage(pointSize: 12)
    }

    private func updateChevron() {
        setAccessibilityExpanded(isExpanded)
        let symbolName = isExpanded ? "chevron.down" : "chevron.right"
        if let chev = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))
            chevronView.image = chev.withSymbolConfiguration(cfg)
        }
    }
}

@MainActor
final class OperationProgressViewController: NSViewController {
    private static let contentWidth: CGFloat = 468
    private static let leftMetricsWidth: CGFloat = 232
    private static let sparklineWidth: CGFloat = contentWidth - 24 - leftMetricsWidth - 25
    private static let decimalFormat = IntegerFormatStyle<UInt64>.number

    let model: OperationProgressModel
    var onLayoutMetricsChanged: (() -> Void)?

    private var elapsedTimer: Timer?
    private var showingTerminalWarningView = false
    private var livePreviewIssues: ArraySlice<SZArchiveUpdateIssue> = []
    private var modeRootView: NSView?
    private var lastProgressTarget: Double?
    private var hasAppliedProgressState = false
    private var isAnimatingIndeterminateProgress = false
    private var cachedFilesTotal: UInt64 = 0
    private var cachedFilesTotalString = ""

    // Active Running Controls
    private let activeStatusLabel = DialogLayout.makeLabel("", size: 16, weight: .bold)
    private let percentLabel = DialogLayout.makeLabel("", size: 24, weight: .semibold, monospacedDigits: true)
    private let currentItemLabel = DialogLayout.makeLabel("",
                                                          size: 11.5,
                                                          color: .secondaryLabelColor,
                                                          monospaced: true,
                                                          selectable: true)
    private let indeterminateProgressBar = makeProgressBar(indeterminate: true)
    private let determinateProgressBar = makeProgressBar(indeterminate: false)
    private let cancelButton = NSButton(title: "", target: nil, action: nil)
    private let processedCaptionLabel = DialogLayout.makeLabel("",
                                                               size: 10.5,
                                                               weight: .medium,
                                                               color: .secondaryLabelColor)
    private let bytesLabel = DialogLayout.makeLabel("", size: 13, weight: .semibold, monospacedDigits: true)
    private let filesLabel = DialogLayout.makeLabel("", size: 10.5, color: .secondaryLabelColor, monospacedDigits: true)
    private let elapsedCaptionLabel = DialogLayout.makeLabel("",
                                                             size: 10.5,
                                                             weight: .medium,
                                                             color: .secondaryLabelColor)
    private let elapsedLabel = DialogLayout.makeLabel("00:00", size: 13, weight: .semibold, monospacedDigits: true)
    private let remainingCaptionLabel = DialogLayout.makeLabel("",
                                                               size: 10.5,
                                                               weight: .medium,
                                                               color: .secondaryLabelColor)
    private let remainingLabel = DialogLayout.makeLabel("—", size: 13, weight: .semibold, monospacedDigits: true)
    private let sparklineView = ThroughputSparklineView(width: sparklineWidth, height: 78)
    private let liveWarningHeader = LiveWarningDisclosureHeaderView(frame: .zero)
    private let liveWarningWellContainer = NSStackView()
    private var liveWarningSection: NSStackView!

    init(model: OperationProgressModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        sparklineView.samplesProvider = { [weak model] in
            model?.speedHistory ?? []
        }
        model.onUpdate = { [weak self] in
            self?.refreshFromModel()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: Self.contentWidth + 48, height: 210))
        root.translatesAutoresizingMaskIntoConstraints = false
        view = root

        installModeRootView(isTerminal: model.isTerminalWarning)
        refreshFromModel()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        startElapsedTimerIfNeeded()
        updateIndeterminateAnimation()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stopElapsedTimer()
        isAnimatingIndeterminateProgress = false
        indeterminateProgressBar.stopAnimation(nil)
    }

    override func cancelOperation(_: Any?) {
        if model.isTerminalWarning {
            model.close()
        } else {
            model.requestCancel()
        }
    }

    func preferredWindowContentSize() -> NSSize {
        view.layoutSubtreeIfNeeded()
        let fitting = view.fittingSize
        let minWidth = Self.contentWidth + 48
        return NSSize(width: max(minWidth, ceil(fitting.width)),
                      height: max(140, ceil(fitting.height)))
    }

    private func startElapsedTimerIfNeeded() {
        guard elapsedTimer == nil, !model.isTerminalWarning else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.model.expireSpeedIfStalled()
                self.refreshTelemetry()
            }
        }
        elapsedTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func installModeRootView(isTerminal: Bool) {
        modeRootView?.removeFromSuperview()
        showingTerminalWarningView = isTerminal

        let selectedView = isTerminal ? buildTerminalWarningView() : buildActiveView()
        modeRootView = selectedView
        let topInset: CGFloat = 20
        let bottomInset: CGFloat = 18
        view.addSubview(selectedView)
        NSLayoutConstraint.activate([
            selectedView.topAnchor.constraint(equalTo: view.topAnchor, constant: topInset),
            selectedView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            selectedView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            selectedView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -bottomInset),
        ])
    }

    private static func makeProgressBar(indeterminate: Bool) -> NSProgressIndicator {
        let bar = NSProgressIndicator()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.style = .bar
        bar.isIndeterminate = indeterminate
        bar.minValue = 0
        bar.maxValue = 1
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bar.setContentCompressionResistancePriority(.required, for: .vertical)
        return bar
    }

    private func buildProgressRow() -> NSView {
        // AppKit may leave its sweeping animation and mirrored layers on a bar that
        // changes mode while visible. Give each mode its own bar in the same frame.
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        for bar in [indeterminateProgressBar, determinateProgressBar] {
            host.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                bar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                bar.topAnchor.constraint(equalTo: host.topAnchor),
                bar.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }

        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.bezelStyle = .rounded
        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked(_:))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        cancelButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        cancelButton.setContentCompressionResistancePriority(.required, for: .vertical)
        cancelButton.setContentHuggingPriority(.required, for: .vertical)
        var buttonWidth: CGFloat = 72
        for key in ["common.cancel", "app.progress.cancelling", "app.progress.finalizing"] {
            cancelButton.title = SZL10n.string(key)
            buttonWidth = max(buttonWidth, ceil(cancelButton.intrinsicContentSize.width))
        }
        cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: buttonWidth).isActive = true
        cancelButton.setAccessibilityIdentifier("operationProgress.cancel")
        let row = DialogLayout.hStack([host, cancelButton], spacing: 12, alignment: .centerY)
        row.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        return row
    }

    private func buildActiveView() -> NSView {
        let width = Self.contentWidth

        // Header: Left 2-line group (16pt bold phase + 11.5pt SF Mono current file) | Right 24pt percentage
        activeStatusLabel.lineBreakMode = .byTruncatingTail
        activeStatusLabel.setAccessibilityIdentifier("operationProgress.status")
        activeStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        currentItemLabel.lineBreakMode = .byTruncatingMiddle
        currentItemLabel.cell?.wraps = false
        currentItemLabel.setAccessibilityIdentifier("operationProgress.currentItem")
        currentItemLabel.setContentCompressionResistancePriority(.init(49), for: .horizontal)
        currentItemLabel.widthAnchor.constraint(equalToConstant: width - 84).isActive = true

        let leftHead = DialogLayout.vStack([activeStatusLabel, currentItemLabel], spacing: 3)

        percentLabel.setAccessibilityIdentifier("operationProgress.percentage")
        percentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        percentLabel.setContentHuggingPriority(.required, for: .horizontal)

        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.widthAnchor.constraint(equalToConstant: width).isActive = true
        headerRow.addSubview(leftHead)
        headerRow.addSubview(percentLabel)
        NSLayoutConstraint.activate([
            leftHead.topAnchor.constraint(equalTo: headerRow.topAnchor),
            leftHead.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),
            leftHead.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            leftHead.trailingAnchor.constraint(lessThanOrEqualTo: percentLabel.leadingAnchor, constant: -14),

            percentLabel.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            percentLabel.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
        ])

        let barRow = buildProgressRow()

        // Bordered Activity-Monitor Telemetry Card
        // Left Pane: Top Processed bytes + muted file badge | Hairline | Symmetrical 2-column Elapsed & Remaining cells
        let leftWidth = Self.leftMetricsWidth
        processedCaptionLabel.stringValue = SZL10n.strippingTrailingColon(SZL10n.string("progress.processed"))
        sparklineView.captionLabel.stringValue = SZL10n.strippingTrailingColon(SZL10n.string("progress.speed"))

        bytesLabel.lineBreakMode = .byTruncatingTail
        bytesLabel.setAccessibilityIdentifier("operationProgress.bytes")
        bytesLabel.setAccessibilityTitleUIElement(processedCaptionLabel)

        filesLabel.usesSingleLineMode = true
        filesLabel.lineBreakMode = .byTruncatingTail
        filesLabel.setAccessibilityIdentifier("operationProgress.files")
        filesLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let topMetaRow = NSView()
        topMetaRow.translatesAutoresizingMaskIntoConstraints = false
        topMetaRow.widthAnchor.constraint(equalToConstant: leftWidth).isActive = true
        topMetaRow.addSubview(processedCaptionLabel)
        topMetaRow.addSubview(filesLabel)
        NSLayoutConstraint.activate([
            processedCaptionLabel.leadingAnchor.constraint(equalTo: topMetaRow.leadingAnchor),
            processedCaptionLabel.topAnchor.constraint(equalTo: topMetaRow.topAnchor),
            processedCaptionLabel.bottomAnchor.constraint(equalTo: topMetaRow.bottomAnchor),
            filesLabel.leadingAnchor.constraint(greaterThanOrEqualTo: processedCaptionLabel.trailingAnchor, constant: 8),
            filesLabel.trailingAnchor.constraint(equalTo: topMetaRow.trailingAnchor),
            filesLabel.firstBaselineAnchor.constraint(equalTo: processedCaptionLabel.firstBaselineAnchor),
        ])
        let topVolumeBlock = DialogLayout.vStack([topMetaRow, bytesLabel], spacing: 2)
        bytesLabel.widthAnchor.constraint(lessThanOrEqualToConstant: leftWidth).isActive = true

        elapsedCaptionLabel.stringValue = SZL10n.strippingTrailingColon(SZL10n.string("progress.elapsedTime"))
        remainingCaptionLabel.stringValue = SZL10n.strippingTrailingColon(SZL10n.string("progress.remainingTime"))

        elapsedLabel.lineBreakMode = .byTruncatingTail
        elapsedLabel.setAccessibilityIdentifier("operationProgress.elapsed")
        elapsedLabel.setAccessibilityTitleUIElement(elapsedCaptionLabel)

        remainingLabel.lineBreakMode = .byTruncatingTail
        remainingLabel.setAccessibilityIdentifier("operationProgress.remaining")
        remainingLabel.setAccessibilityTitleUIElement(remainingCaptionLabel)

        let cellWidth = (leftWidth - 12) * 0.5
        let elapsedCell = Self.makeTimingCell(symbolName: "clock",
                                              captionLabel: elapsedCaptionLabel,
                                              valueLabel: elapsedLabel,
                                              width: cellWidth)
        let remainingCell = Self.makeTimingCell(symbolName: "hourglass",
                                                captionLabel: remainingCaptionLabel,
                                                valueLabel: remainingLabel,
                                                width: cellWidth)
        let timingRow = DialogLayout.hStack([elapsedCell, remainingCell], spacing: 12, alignment: .top)

        let leftMetrics = DialogLayout.vStack([
            topVolumeBlock,
            DialogLayout.makeHorizontalSeparator(width: leftWidth),
            timingRow,
        ], spacing: 7)
        leftMetrics.widthAnchor.constraint(equalToConstant: leftWidth).isActive = true

        let vDivider = DialogLayout.makeVerticalSeparator()
        let dashInner = NSView()
        dashInner.translatesAutoresizingMaskIntoConstraints = false
        dashInner.widthAnchor.constraint(equalToConstant: width - 24).isActive = true
        dashInner.addSubview(leftMetrics)
        dashInner.addSubview(vDivider)
        dashInner.addSubview(sparklineView)

        NSLayoutConstraint.activate([
            leftMetrics.leadingAnchor.constraint(equalTo: dashInner.leadingAnchor),
            leftMetrics.centerYAnchor.constraint(equalTo: dashInner.centerYAnchor),
            leftMetrics.topAnchor.constraint(greaterThanOrEqualTo: dashInner.topAnchor),
            leftMetrics.bottomAnchor.constraint(lessThanOrEqualTo: dashInner.bottomAnchor),

            vDivider.leadingAnchor.constraint(equalTo: leftMetrics.trailingAnchor, constant: 12),
            vDivider.topAnchor.constraint(equalTo: dashInner.topAnchor, constant: 2),
            vDivider.bottomAnchor.constraint(equalTo: dashInner.bottomAnchor, constant: -2),

            sparklineView.leadingAnchor.constraint(equalTo: vDivider.trailingAnchor, constant: 12),
            sparklineView.trailingAnchor.constraint(equalTo: dashInner.trailingAnchor),
            sparklineView.topAnchor.constraint(equalTo: dashInner.topAnchor),
            sparklineView.bottomAnchor.constraint(equalTo: dashInner.bottomAnchor),
        ])

        let telemetryWell = SZDetailsWellView(contentView: dashInner,
                                              insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        telemetryWell.isBordered = true
        telemetryWell.widthAnchor.constraint(equalToConstant: width).isActive = true

        // Downward-Expanding Live Warning Disclosure
        liveWarningHeader.setAccessibilityIdentifier("operationProgress.liveIssues")
        liveWarningHeader.onToggle = { [weak self] in
            self?.toggleLiveWarnings()
        }

        liveWarningWellContainer.translatesAutoresizingMaskIntoConstraints = false
        liveWarningWellContainer.orientation = .vertical
        liveWarningWellContainer.alignment = .leading
        liveWarningWellContainer.spacing = 6
        liveWarningWellContainer.isHidden = !liveWarningHeader.isExpanded

        liveWarningSection = DialogLayout.vStack([liveWarningHeader, liveWarningWellContainer], spacing: 8)
        liveWarningSection.isHidden = true

        let rootStack = DialogLayout.vStack([
            headerRow,
            barRow,
            telemetryWell,
            liveWarningSection,
        ], spacing: 10)
        rootStack.setCustomSpacing(8, after: headerRow)
        rootStack.setCustomSpacing(10, after: barRow)
        rootStack.widthAnchor.constraint(equalToConstant: width).isActive = true
        return rootStack
    }

    private static func makeTimingCell(symbolName: String,
                                       captionLabel: NSTextField,
                                       valueLabel: NSTextField,
                                       width: CGFloat) -> NSView
    {
        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))
            iconView.image = symbol.withSymbolConfiguration(cfg)
        }
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),
        ])

        captionLabel.lineBreakMode = .byTruncatingTail
        valueLabel.usesSingleLineMode = true
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        valueLabel.widthAnchor.constraint(lessThanOrEqualToConstant: width).isActive = true
        let captionRow = DialogLayout.hStack([iconView, captionLabel], spacing: 4, alignment: .centerY)
        let stack = DialogLayout.vStack([captionRow, valueLabel], spacing: 2)
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        return stack
    }

    private func buildTerminalWarningView() -> NSView {
        let totalWidth = Self.contentWidth

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = SZDialogStyle.warning.symbolImage(pointSize: 30)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 34),
            iconView.heightAnchor.constraint(equalToConstant: 34),
        ])

        let title = DialogLayout.makeLabel(model.displayTitle, size: 16, weight: .bold)
        title.setAccessibilityIdentifier("operationProgress.status")
        let titleGroup = DialogLayout.vStack([
            title,
            DialogLayout.makeLabel(model.operationTitle, size: 12.5, color: .secondaryLabelColor),
        ], spacing: 3)

        let issues = DialogLayout.makeIssueListSection(issues: model.displayedIssues,
                                                       totalIssueCount: model.totalIssueCount,
                                                       issuesTruncated: model.issuesTruncated,
                                                       severity: .warning)
        let rightColumn = DialogLayout.vStack([titleGroup, issues], spacing: 8)
        rightColumn.widthAnchor.constraint(equalToConstant: DialogLayout.issueListWidth).isActive = true

        let topRow = DialogLayout.hStack([iconView, rightColumn], spacing: 14, alignment: .top)

        let closeButton = NSButton(title: SZL10n.string("common.close"),
                                   target: self,
                                   action: #selector(closeClicked(_:)))
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\r"
        closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
        closeButton.setContentCompressionResistancePriority(.required, for: .vertical)
        closeButton.setContentHuggingPriority(.required, for: .vertical)
        closeButton.setAccessibilityIdentifier("operationProgress.close")

        let footerRow = NSView()
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        footerRow.widthAnchor.constraint(equalToConstant: totalWidth).isActive = true
        footerRow.addSubview(closeButton)
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: footerRow.topAnchor),
            closeButton.bottomAnchor.constraint(equalTo: footerRow.bottomAnchor),
            closeButton.trailingAnchor.constraint(equalTo: footerRow.trailingAnchor),
        ])

        let rootStack = DialogLayout.vStack([
            topRow,
            footerRow,
        ], spacing: 14)
        rootStack.widthAnchor.constraint(equalToConstant: totalWidth).isActive = true
        return rootStack
    }

    private func refreshFromModel() {
        guard isViewLoaded else { return }

        let modeChanged = model.isTerminalWarning != showingTerminalWarningView
        if modeChanged {
            installModeRootView(isTerminal: model.isTerminalWarning)
            if model.isTerminalWarning {
                stopElapsedTimer()
                updateIndeterminateAnimation()
                indeterminateProgressBar.setAccessibilityIdentifier(nil)
                determinateProgressBar.setAccessibilityIdentifier(nil)
            } else {
                startElapsedTimerIfNeeded()
            }
        }

        let contentMetricsChanged = !model.isTerminalWarning && refreshActiveRunningUI()
        if modeChanged || contentMetricsChanged {
            onLayoutMetricsChanged?()
        }
    }

    private func updateIndeterminateAnimation() {
        let animate = !indeterminateProgressBar.isHidden && !model.isTerminalWarning && view.window?.isVisible == true
        guard animate != isAnimatingIndeterminateProgress else { return }
        isAnimatingIndeterminateProgress = animate
        if animate {
            indeterminateProgressBar.startAnimation(nil)
        } else {
            indeterminateProgressBar.stopAnimation(nil)
        }
    }

    private func updateProgressBar() {
        let target = model.progressValue
        guard !hasAppliedProgressState || target != lastProgressTarget else { return }
        if !hasAppliedProgressState || (target == nil) != (lastProgressTarget == nil) {
            let visible = target == nil ? indeterminateProgressBar : determinateProgressBar
            let hidden = target == nil ? determinateProgressBar : indeterminateProgressBar
            hidden.setAccessibilityIdentifier(nil)
            hidden.isHidden = true
            visible.isHidden = false
            visible.setAccessibilityIdentifier("operationProgress.progress")
            updateIndeterminateAnimation()
        }
        if let progress = target {
            percentLabel.stringValue = "\(Int(progress * 100))%"
            determinateProgressBar.doubleValue = progress
        } else {
            percentLabel.stringValue = ""
        }
        hasAppliedProgressState = true
        lastProgressTarget = target
    }

    private func refreshActiveRunningUI() -> Bool {
        let hadIssues = !liveWarningSection.isHidden
        activeStatusLabel.stringValue = model.displayTitle
        updateProgressBar()

        let fileName = model.snapshot.currentFileName
        currentItemLabel.stringValue = fileName.isEmpty ? " " : fileName
        currentItemLabel.toolTip = fileName

        cancelButton.title = cancelButtonTitle()
        cancelButton.isEnabled = model.isCancelEnabled

        bytesLabel.stringValue = model.byteCountsText ?? SZL10n.string("app.progress.working")

        if let formattedFiles = formattedFilesBadgeText() {
            filesLabel.stringValue = formattedFiles
            filesLabel.isHidden = false
        } else {
            filesLabel.stringValue = ""
            filesLabel.isHidden = true
        }

        refreshTelemetry()

        liveWarningSection.isHidden = model.totalIssueCount == 0
        guard !liveWarningSection.isHidden else { return hadIssues }
        liveWarningHeader.isError = model.hasErrorIssues
        liveWarningHeader.titleLabel.stringValue = model.issueSummary
        let previewChanged = liveWarningHeader.isExpanded && rebuildLiveIssuePreviewWellIfNeeded()
        return !hadIssues || previewChanged
    }

    private func formattedFilesBadgeText() -> String? {
        let completed = model.snapshot.filesCompleted
        let total = model.snapshot.filesTotal
        if total > 0 {
            let completedStr = completed.formatted(Self.decimalFormat)
            if total != cachedFilesTotal {
                cachedFilesTotal = total
                cachedFilesTotalString = total.formatted(Self.decimalFormat)
            }
            let unit = SZL10n.string(total == 1 ? "app.fileManager.statusFile" : "app.fileManager.statusFiles")
            return "\(completedStr) / \(cachedFilesTotalString) \(unit)"
        }
        guard completed > 0 else { return nil }
        let completedStr = completed.formatted(Self.decimalFormat)
        let unit = SZL10n.string(completed == 1 ? "app.fileManager.statusFile" : "app.fileManager.statusFiles")
        return "\(completedStr) \(unit)"
    }

    private func refreshTelemetry() {
        elapsedLabel.stringValue = model.elapsedClockString()
        remainingLabel.stringValue = model.remainingClockString ?? "—"
        sparklineView.speedLabel.stringValue = model.speedText ?? "—"
        sparklineView.updateIfNeeded(revision: model.speedHistoryRevision)
    }

    @discardableResult
    private func rebuildLiveIssuePreviewWellIfNeeded() -> Bool {
        let issues = model.displayedIssues.suffix(4)
        guard issues != livePreviewIssues else { return false }
        livePreviewIssues = issues
        for view in liveWarningWellContainer.arrangedSubviews {
            liveWarningWellContainer.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let rowsStack = DialogLayout.vStack([], spacing: 7)
        let rowWidth = Self.contentWidth - 24

        for (idx, issue) in issues.enumerated() {
            if idx > 0 {
                rowsStack.addArrangedSubview(DialogLayout.makeHorizontalSeparator(width: rowWidth))
            }
            rowsStack.addArrangedSubview(makeLivePreviewIssueRow(issue: issue, maxWidth: rowWidth))
        }

        let well = SZDetailsWellView(contentView: rowsStack,
                                     insets: NSEdgeInsets(top: 9, left: 12, bottom: 9, right: 12))
        well.isBordered = true
        well.setAccessibilityIdentifier("operationProgress.livePreview")
        well.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        liveWarningWellContainer.addArrangedSubview(well)
        return true
    }

    private func makeLivePreviewIssueRow(issue: SZArchiveUpdateIssue, maxWidth: CGFloat) -> NSView {
        let stageLabel = OperationProgressModel.issueStageText(issue.stage)
        let detailLabel = DialogLayout.makeLabel(
            SZL10n.labelValue(label: SZL10n.colonLabel(text: stageLabel), value: OperationProgressModel.issueMessage(issue)),
            size: 11.5,
            color: .secondaryLabelColor,
            selectable: true,
        )
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth).isActive = true

        guard !issue.path.isEmpty else {
            return detailLabel
        }

        let pathLabel = DialogLayout.makeLabel(issue.path,
                                               size: 11.5,
                                               color: .labelColor,
                                               monospaced: true,
                                               selectable: true)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth).isActive = true

        let stack = DialogLayout.vStack([pathLabel, detailLabel], spacing: 2)
        stack.widthAnchor.constraint(equalToConstant: maxWidth).isActive = true
        return stack
    }

    private func cancelButtonTitle() -> String {
        if model.snapshot.phase == .finalizing {
            return SZL10n.string("app.progress.finalizing")
        }
        if model.snapshot.isCancellationRequested || model.snapshot.phase == .cancelling {
            return SZL10n.string("app.progress.cancelling")
        }
        return SZL10n.string("common.cancel")
    }

    @objc private func cancelClicked(_: Any?) {
        model.requestCancel()
    }

    @objc private func closeClicked(_: Any?) {
        model.close()
    }

    private func toggleLiveWarnings() {
        liveWarningHeader.isExpanded.toggle()
        liveWarningWellContainer.isHidden = !liveWarningHeader.isExpanded
        if liveWarningHeader.isExpanded {
            rebuildLiveIssuePreviewWellIfNeeded()
        }
        onLayoutMetricsChanged?()
    }
}
