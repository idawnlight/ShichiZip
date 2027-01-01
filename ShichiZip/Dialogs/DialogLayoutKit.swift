import AppKit

@MainActor
final class DirectoryDestinationPicker: NSObject {
    private weak var ownerWindow: NSWindow?
    private weak var pathField: NSComboBox?
    private let baseDirectory: URL
    private let onSelect: (() -> Void)?

    init(ownerWindow: NSWindow?,
         pathField: NSComboBox,
         baseDirectory: URL,
         onSelect: (() -> Void)? = nil)
    {
        self.ownerWindow = ownerWindow
        self.pathField = pathField
        self.baseDirectory = baseDirectory.standardizedFileURL
        self.onSelect = onSelect
    }

    @objc func browse(_: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = SZL10n.string("app.choose")
        panel.message = SZL10n.string("app.chooseDestination")
        panel.directoryURL = DialogLayout.existingAncestorDirectoryURL(
            for: pathField?.stringValue ?? "",
            relativeTo: baseDirectory,
        )

        panel.szBeginSheetOrRunModal(for: ownerWindow) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.pathField?.stringValue = url.standardizedFileURL.path
            self?.onSelect?()
        }
    }
}

@MainActor
enum DialogLayout {
    static let standardLabelFontSize: CGFloat = 12.5
    static let standardBodyFontSize: CGFloat = 13.0
    static let monoPathFontSize: CGFloat = 11.5

    private static let fileByteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private static let memoryByteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        return formatter
    }()

    static func formatFileBytes(_ bytes: Int64) -> String {
        fileByteFormatter.string(fromByteCount: max(0, bytes))
    }

    static func formatFileBytes(_ bytes: UInt64) -> String {
        fileByteFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    static func formatMemoryBytes(_ bytes: UInt64) -> String {
        memoryByteFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    static func existingAncestorDirectoryURL(for enteredPath: String,
                                             relativeTo baseDirectory: URL) -> URL
    {
        let fallback = baseDirectory.standardizedFileURL
        let trimmed = enteredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }

        var candidate = szStandardizedFileURL(fromUserPath: trimmed, relativeTo: fallback)
        let fm = FileManager.default
        while true {
            if fm.szExistingItemKind(at: candidate) == .directory {
                return candidate
            }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path {
                break
            }
            candidate = parent
        }

        return fm.szExistingItemKind(at: fallback) == .directory
            ? fallback
            : URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    static func configurePathComboRow(pathField: SZAlignedComboBox,
                                      browseButton: NSButton,
                                      initialPath: String,
                                      historyEntries: [String],
                                      fieldIdentifier: String? = nil,
                                      browseIdentifier: String? = nil,
                                      delegate: (any NSComboBoxDelegate & NSTextFieldDelegate)? = nil) -> NSStackView
    {
        pathField.isEditable = true
        pathField.usesDataSource = false
        pathField.completes = false
        pathField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        if !historyEntries.isEmpty {
            pathField.addItems(withObjectValues: historyEntries)
        }
        pathField.stringValue = initialPath
        pathField.delegate = delegate
        pathField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let fieldIdentifier {
            pathField.setAccessibilityIdentifier(fieldIdentifier)
        }

        browseButton.translatesAutoresizingMaskIntoConstraints = false
        browseButton.bezelStyle = .rounded
        browseButton.setContentHuggingPriority(.required, for: .horizontal)
        browseButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        browseButton.setContentCompressionResistancePriority(.required, for: .vertical)
        browseButton.setContentHuggingPriority(.required, for: .vertical)
        if let browseIdentifier {
            browseButton.setAccessibilityIdentifier(browseIdentifier)
        }

        let row = hStack([pathField, browseButton], spacing: 8, alignment: .centerY)
        row.setContentCompressionResistancePriority(.required, for: .vertical)
        row.heightAnchor.constraint(equalTo: pathField.heightAnchor).isActive = true
        return row
    }

    private static func font(size: CGFloat, weight: NSFont.Weight, monospaced: Bool, monospacedDigits: Bool) -> NSFont {
        if monospaced { return .monospacedSystemFont(ofSize: size, weight: weight) }
        if monospacedDigits { return .monospacedDigitSystemFont(ofSize: size, weight: weight) }
        return .systemFont(ofSize: size, weight: weight)
    }

    static func measureTextWidth(_ text: String,
                                 size: CGFloat = standardLabelFontSize,
                                 weight: NSFont.Weight = .regular,
                                 monospaced: Bool = false,
                                 monospacedDigits: Bool = false) -> CGFloat
    {
        let font = font(size: size, weight: weight, monospaced: monospaced, monospacedDigits: monospacedDigits)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Includes the two-point field cell margin on each side.
    static func measureLabelWidth(_ text: String,
                                  size: CGFloat = standardLabelFontSize,
                                  weight: NSFont.Weight = .regular,
                                  monospaced: Bool = false,
                                  monospacedDigits: Bool = false) -> CGFloat
    {
        measureTextWidth(text, size: size, weight: weight, monospaced: monospaced, monospacedDigits: monospacedDigits) + 4
    }

    static func makeLabel(_ text: String,
                          size: CGFloat = standardBodyFontSize,
                          weight: NSFont.Weight = .regular,
                          color: NSColor = .labelColor,
                          monospaced: Bool = false,
                          monospacedDigits: Bool = false,
                          selectable: Bool = false) -> NSTextField
    {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = font(size: size, weight: weight, monospaced: monospaced, monospacedDigits: monospacedDigits)
        label.textColor = color
        label.isSelectable = selectable
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }

    /// AppKit lays out nested fields after the document view. Reflow at the field's own
    /// alignment width, including when a legacy scrollbar takes space from the clip view.
    private final class WrappingLabel: NSTextField {
        override func layout() {
            super.layout()
            // A fractional single-line width rounded down can wrap its last word.
            let width = alignmentRect(forFrame: frame).width
            if width > 0, preferredMaxLayoutWidth > 0, width != preferredMaxLayoutWidth {
                preferredMaxLayoutWidth = width
            }
        }
    }

    static func makeWrappingLabel(_ text: String,
                                  maxWidth: CGFloat? = nil,
                                  size: CGFloat = standardLabelFontSize,
                                  weight: NSFont.Weight = .regular,
                                  color: NSColor = .labelColor,
                                  monospaced: Bool = false,
                                  monospacedDigits: Bool = false,
                                  selectable: Bool = false) -> NSTextField
    {
        let label = WrappingLabel(wrappingLabelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = font(size: size, weight: weight, monospaced: monospaced, monospacedDigits: monospacedDigits)
        label.textColor = color
        label.isSelectable = selectable
        label.lineBreakMode = .byWordWrapping
        label.lineBreakStrategy = .standard
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        if let maxWidth {
            label.preferredMaxLayoutWidth = maxWidth
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        return label
    }

    static func makeSectionHeading(_ title: String) -> NSTextField {
        makeLabel(title, size: 12.5, weight: .semibold, color: .secondaryLabelColor)
    }

    static func makeFormLabel(_ title: String, maxWidth: CGFloat = 148) -> NSTextField {
        let naturalWidth = measureLabelWidth(title, size: standardLabelFontSize)
        if naturalWidth <= maxWidth {
            let label = makeLabel(title, size: standardLabelFontSize)
            label.alignment = .right
            label.setContentHuggingPriority(.required, for: .horizontal)
            return label
        }

        let label = NSTextField(wrappingLabelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: standardLabelFontSize)
        label.alignment = .right
        label.lineBreakMode = .byWordWrapping
        label.lineBreakStrategy = .standard
        label.maximumNumberOfLines = 2
        label.preferredMaxLayoutWidth = maxWidth
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        return label
    }

    static func makeHorizontalSeparator(width: CGFloat? = nil) -> NSBox {
        let box = NSBox()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.boxType = .separator
        box.setContentHuggingPriority(.init(1), for: .horizontal)
        box.setContentCompressionResistancePriority(.required, for: .vertical)
        if let width {
            box.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        return box
    }

    /// Creates a 1pt vertical separator with low vertical hugging priority so it never
    /// pulls multi-column containers downward during Auto Layout fittingSize passes.
    static func makeVerticalSeparator() -> NSBox {
        let box = NSBox()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.boxType = .separator
        box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        box.setContentHuggingPriority(.init(1), for: .vertical)
        box.setContentCompressionResistancePriority(.init(1), for: .vertical)
        return box
    }

    static func makeFormGrid(labelWidth: CGFloat,
                             controlWidth: CGFloat? = nil,
                             rowSpacing: CGFloat = 8,
                             columnSpacing: CGFloat = 8) -> NSGridView
    {
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = rowSpacing
        grid.columnSpacing = columnSpacing
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = labelWidth
        grid.column(at: 1).xPlacement = .leading
        if let controlWidth {
            grid.column(at: 1).width = controlWidth
        }
        return grid
    }

    @discardableResult
    static func addLabeledRow(to grid: NSGridView,
                              label: NSTextField,
                              control: NSView,
                              accessibilityTarget: NSView? = nil) -> NSGridRow
    {
        (accessibilityTarget ?? control).setAccessibilityTitleUIElement(label)
        return grid.addRow(with: [label, control])
    }

    static func hStack(_ views: [NSView],
                       spacing: CGFloat = 8,
                       alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView
    {
        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.alignment = alignment
        return stack
    }

    static func vStack(_ views: [NSView],
                       spacing: CGFloat = 10,
                       alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView
    {
        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.spacing = spacing
        stack.alignment = alignment
        return stack
    }

    private final class FlippedDocumentView: NSView {
        override var isFlipped: Bool { true }
    }

    /// Keep the document at its full fitting height and wrap its text to the actual clip width.
    static func verticalScrollView(for content: NSView, height: CGFloat) -> NSScrollView {
        let document = FlippedDocumentView(frame: NSRect(origin: .zero, size: content.fittingSize))
        document.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: document.frame.width, height: height))
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }

    /// Never probe a volume while constructing the dialog, even for a single URL.
    static func synchronousSelectionSummary(for urls: [URL]) -> String {
        guard !urls.isEmpty else { return "" }
        let unit = SZL10n.string(urls.count == 1 ? "app.deleteTempFiles.item" : "app.deleteTempFiles.items")
        return SZL10n.string("app.fileManager.statusItemCount", urls.count, unit)
    }

    struct SelectionDetails: Sendable {
        let fileCount: Int
        let folderCount: Int
        let totalFileBytes: Int64?
    }

    /// An unknown kind leaves the item-count summary intact. An unknown size
    /// still allows an accurate file/folder breakdown, but not a byte total.
    nonisolated static func selectionDetails(for urls: [URL]) -> SelectionDetails? {
        guard !urls.isEmpty else { return nil }
        let keys: Set<URLResourceKey> = [.fileResourceTypeKey, .fileSizeKey]
        var folderCount = 0
        var totalFileBytes: Int64? = 0
        for url in urls {
            guard !Task.isCancelled, var values = try? url.resourceValues(forKeys: keys) else { return nil }
            if values.fileResourceType == .symbolicLink {
                guard let target = try? url.resolvingSymlinksInPath().resourceValues(forKeys: keys) else { return nil }
                values = target
            }
            switch values.fileResourceType {
            case .directory:
                folderCount += 1
                totalFileBytes = nil
            case .regular:
                guard let total = totalFileBytes, let size = values.fileSize, size >= 0 else {
                    totalFileBytes = nil
                    continue
                }
                let (sum, overflow) = total.addingReportingOverflow(Int64(size))
                totalFileBytes = overflow ? nil : sum
            default:
                return nil
            }
        }
        return SelectionDetails(fileCount: urls.count - folderCount, folderCount: folderCount,
                                totalFileBytes: totalFileBytes)
    }

    @discardableResult
    static func loadSelectionDetails(for urls: [URL],
                                     apply: @escaping @MainActor @Sendable (SelectionDetails?) -> Void) -> Task<Void, Never>
    {
        Task.detached(priority: .userInitiated) {
            let details = selectionDetails(for: urls)
            guard !Task.isCancelled else { return }
            // Support standalone Finder modal loops, but don't replace a menu during tracking.
            RunLoop.main.perform(inModes: [.default, .modalPanel]) {
                MainActor.assumeIsolated { apply(details) }
            }
        }
    }

    static func selectionSummary(_ details: SelectionDetails) -> String {
        let fileUnit = SZL10n.string(details.fileCount == 1 ? "app.fileManager.statusFile" : "app.fileManager.statusFiles")
        if let total = details.totalFileBytes {
            return SZL10n.string("app.fileManager.statusItemCountWithSize", details.fileCount, fileUnit, formatFileBytes(total))
        }
        let files = SZL10n.string("app.fileManager.statusItemCount", details.fileCount, fileUnit)
        guard details.folderCount > 0 else { return files }
        let folderUnit = SZL10n.string(details.folderCount == 1 ? "app.fileManager.statusFolder" : "app.fileManager.statusFolders")
        let folders = SZL10n.string("app.fileManager.statusItemCount", details.folderCount, folderUnit)
        return details.fileCount == 0 ? folders : SZL10n.string("app.fileManager.statusSummaryPair", folders, files)
    }
}
