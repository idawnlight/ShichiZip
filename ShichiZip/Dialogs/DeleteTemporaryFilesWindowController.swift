import Cocoa

@MainActor
final class DeleteTemporaryFilesWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private enum Column: String, CaseIterable {
        case name
        case modified
        case size
        case files
        case folders
        case item

        var title: String {
            switch self {
            case .name:
                SZL10n.string("column.name")
            case .modified:
                SZL10n.string("column.modified")
            case .size:
                SZL10n.string("column.size")
            case .files:
                SZL10n.string("column.files")
            case .folders:
                SZL10n.string("column.folders")
            case .item:
                SZL10n.string("app.deleteTempFiles.columnItem")
            }
        }

        var width: CGFloat {
            switch self {
            case .name:
                220
            case .modified:
                170
            case .size:
                110
            case .files, .folders:
                72
            case .item:
                160
            }
        }

        var alignment: NSTextAlignment {
            switch self {
            case .size, .files, .folders:
                .right
            case .name, .modified, .item:
                .natural
            }
        }

        var defaultAscending: Bool {
            switch self {
            case .modified, .size, .files, .folders:
                false
            case .name, .item:
                true
            }
        }
    }

    private struct Sort: Sendable {
        let column: Column
        let ascending: Bool

        var usesSummary: Bool {
            switch column {
            case .files, .folders, .size, .item: true
            case .name, .modified: false
            }
        }
    }

    private struct DirectorySummary: Sendable {
        var totalSize: Int64? = 0
        var fileCount = 0
        var folderCount = 0
        var previewName: String?
    }

    private struct BrowserItem: Sendable {
        let url: URL
        let name: String
        let type: URLFileResourceType?
        let modifiedDate: Date?
        let fileSize: Int64?
        var summary: DirectorySummary?

        var isDirectory: Bool { type == .directory }
        var size: Int64? { isDirectory ? summary?.totalSize : fileSize }
    }

    private let tempRoot: URL
    private let iconProvider = FileManagerPaneIconProvider(iconSize: NSSize(width: 16, height: 16))

    private var currentDirectory: URL
    private var items: [BrowserItem] = []
    private var loadGeneration = 0
    private var loadTask: Task<Void, Never>?
    private var isLoading = false
    private var isDeleting = false

    private var deleteButton: NSButton!
    private var refreshButton: NSButton!
    private var parentButton: NSButton!
    private var pathField: NSTextField!
    private var statusLabel: NSTextField!
    private var tableView: NSTableView!

    init(fileManager: FileManager = .default) {
        tempRoot = FileManagerTemporaryDirectorySupport.rootDirectory(fileManager: fileManager)
        currentDirectory = tempRoot

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        if SZSharedUserDefaults.isTesting { window.isRestorable = false }
        window.title = SZL10n.strippingTrailingEllipsis(SZL10n.string("tools.deleteTempFiles"))
        window.minSize = NSSize(width: 700, height: 380)
        window.center()

        super.init(window: window)

        window.delegate = self
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeFirstResponder(tableView)
        if isDeleting {
            updateControls()
        } else {
            reloadContents()
        }
    }

    func windowWillClose(_: Notification) {
        cancelLoading()
    }

    private func cancelLoading() {
        loadTask?.cancel()
        loadTask = nil
        loadGeneration &+= 1
        isLoading = false
    }

    private var isBusy: Bool {
        isLoading || isDeleting
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let rootStack = NSStackView()
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 10
        contentView.addSubview(rootStack)

        let controlsRow = NSStackView()
        controlsRow.orientation = .horizontal
        controlsRow.alignment = .centerY
        controlsRow.spacing = 8

        deleteButton = NSButton(title: SZL10n.string("toolbar.delete"), target: self, action: #selector(deleteSelection(_:)))
        refreshButton = NSButton(title: SZL10n.string("view.refresh"), target: self, action: #selector(refreshContents(_:)))
        parentButton = NSButton(title: SZL10n.string("view.upOneLevel"), target: self, action: #selector(openParentFolder(_:)))

        deleteButton.setAccessibilityIdentifier("deleteTempFiles.deleteButton")
        refreshButton.setAccessibilityIdentifier("deleteTempFiles.refreshButton")
        parentButton.setAccessibilityIdentifier("deleteTempFiles.parentButton")

        controlsRow.addArrangedSubview(deleteButton)
        controlsRow.addArrangedSubview(refreshButton)
        controlsRow.addArrangedSubview(parentButton)
        controlsRow.setContentHuggingPriority(.required, for: .horizontal)
        rootStack.addArrangedSubview(controlsRow)

        let pathRow = NSStackView()
        pathRow.orientation = .horizontal
        pathRow.alignment = .centerY
        pathRow.spacing = 8

        let pathLabel = NSTextField(labelWithString: SZL10n.colonLabel("column.folder"))
        pathLabel.font = .systemFont(ofSize: 12, weight: .medium)
        pathRow.addArrangedSubview(pathLabel)

        pathField = NSTextField(string: currentDirectory.path)
        pathField.isEditable = false
        pathField.isBezeled = true
        pathField.drawsBackground = true
        pathField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        pathField.lineBreakMode = .byTruncatingMiddle
        pathField.setAccessibilityIdentifier("deleteTempFiles.pathField")
        pathRow.addArrangedSubview(pathField)

        pathField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        rootStack.addArrangedSubview(pathRow)

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true

        tableView = NSTableView()
        tableView.delegate = self
        tableView.dataSource = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.doubleAction = #selector(doubleClickRow(_:))
        tableView.target = self
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.setAccessibilityIdentifier("deleteTempFiles.tableView")

        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.title = column.title
            tableColumn.width = column.width
            tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: column.rawValue,
                                                                   ascending: column.defaultAscending)
            tableView.addTableColumn(tableColumn)
        }
        tableView.sortDescriptors = [NSSortDescriptor(key: Column.modified.rawValue, ascending: false)]

        scrollView.documentView = tableView
        rootStack.addArrangedSubview(scrollView)

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.setAccessibilityIdentifier("deleteTempFiles.statusLabel")
        rootStack.addArrangedSubview(statusLabel)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            scrollView.widthAnchor.constraint(greaterThanOrEqualToConstant: 640),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 260),
            pathField.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
        ])

        updateControls()
    }

    private func updateControls() {
        let atRoot = currentDirectory.path == tempRoot.path
        deleteButton.isEnabled = !isBusy && !tableView.selectedRowIndexes.isEmpty
        refreshButton.isEnabled = !isBusy
        parentButton.isEnabled = !isBusy && !atRoot
        pathField.stringValue = currentDirectory.path

        if isLoading {
            statusLabel.stringValue = SZL10n.string("progress.scanning")
        } else if isDeleting {
            statusLabel.stringValue = SZL10n.string("delete.deleting")
        } else {
            let itemLabel = items.count == 1 ? SZL10n.string("app.deleteTempFiles.item") : SZL10n.string("app.deleteTempFiles.items")
            statusLabel.stringValue = "\(items.count) \(itemLabel)"
        }
    }

    private func reloadContents(existingItems: [BrowserItem]? = nil) {
        cancelLoading()
        let generation = loadGeneration
        let order = tableView.sortDescriptors.compactMap { descriptor -> Sort? in
            guard let key = descriptor.key, let column = Column(rawValue: key) else { return nil }
            return Sort(column: column, ascending: descriptor.ascending)
        }
        isLoading = existingItems == nil
        updateControls()

        loadTask = Task.detached(priority: .userInitiated) { [weak self, currentDirectory, tempRoot] in
            let fileManager = FileManager()
            let directory = FileManagerTemporaryDirectorySupport.isInsideRoot(currentDirectory, root: tempRoot)
                ? currentDirectory : tempRoot
            var rows: [BrowserItem]
            do {
                if let existingItems, directory == currentDirectory {
                    rows = existingItems
                } else {
                    rows = try Self.loadItems(in: directory, tempRoot: tempRoot, fileManager: fileManager)
                }
            } catch {
                await self?.loadFailed(error, directory: directory, generation: generation)
                return
            }
            guard !Task.isCancelled else { return }
            Self.sort(&rows, by: order)
            await self?.display(rows, directory: directory, generation: generation)

            // Sorting or navigating starts another generation, so row indexes remain stable
            // while these summaries are in flight. Publish the first one without waiting for a batch.
            let needsResort = order.contains(where: \.usesSummary)
            var batch: [Int: DirectorySummary] = [:]
            var published = false
            for index in rows.indices where rows[index].isDirectory && rows[index].summary == nil {
                guard !Task.isCancelled, self != nil else { return }
                guard let summary = Self.summarizeDirectory(at: rows[index].url, fileManager: fileManager) else { continue }
                // Mutate the worker's snapshot first so the initial array copy stays off MainActor.
                rows[index].summary = summary
                batch[index] = summary
                if !published || batch.count == 8 {
                    await self?.displaySummaries(batch, generation: generation)
                    batch.removeAll(keepingCapacity: true)
                    published = true
                }
            }
            guard !Task.isCancelled else { return }
            if needsResort, published {
                Self.sort(&rows, by: order)
                await self?.display(rows, directory: directory, generation: generation)
            } else if !batch.isEmpty {
                await self?.displaySummaries(batch, generation: generation)
            }
        }
    }

    private func display(_ rows: [BrowserItem], directory: URL, generation: Int) {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        // A user can change the selection while a sort or refresh is in flight. Match only
        // the current URLs, never row indexes or same-named children of another directory.
        let selectedURLs = Set(selectedItems().lazy.map(\.url))
        currentDirectory = directory
        isLoading = false
        items = rows
        tableView.reloadData()
        restoreSelection(urls: selectedURLs)
        updateControls()
    }

    private func displaySummaries(_ batch: [Int: DirectorySummary], generation: Int) {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        for (row, summary) in batch { items[row].summary = summary }
        let tableColumns = tableView.tableColumns
        let columns = IndexSet(tableColumns.indices.lazy.filter { index in
            let id = tableColumns[index].identifier.rawValue
            return id != Column.name.rawValue && id != Column.modified.rawValue
        })
        tableView.reloadData(forRowIndexes: IndexSet(batch.keys), columnIndexes: columns)
    }

    private func loadFailed(_ error: Error, directory: URL, generation: Int) {
        guard generation == loadGeneration, !Task.isCancelled else { return }
        if directory.path != tempRoot.path, (error as? CocoaError)?.code == .fileReadNoSuchFile {
            currentDirectory = tempRoot
            reloadContents()
            return
        }
        isLoading = false
        items.removeAll()
        tableView.reloadData()
        updateControls()
        szPresentError(error, for: window)
    }

    private func restoreSelection(urls: Set<URL>) {
        guard !urls.isEmpty else {
            tableView.deselectAll(nil)
            return
        }

        let selection = IndexSet(items.indices.lazy.filter { urls.contains(self.items[$0].url) })
        guard !selection.isEmpty else {
            tableView.deselectAll(nil)
            return
        }

        tableView.selectRowIndexes(selection, byExtendingSelection: false)
        if let firstIndex = selection.first {
            tableView.scrollRowToVisible(firstIndex)
        }
    }

    private nonisolated static func loadItems(in directory: URL,
                                              tempRoot: URL,
                                              fileManager: FileManager) throws -> [BrowserItem]
    {
        let resourceKeys: Set<URLResourceKey> = [.fileResourceTypeKey, .contentModificationDateKey, .fileSizeKey]
        let contents = try fileManager.contentsOfDirectory(at: directory,
                                                           includingPropertiesForKeys: Array(resourceKeys))
        let atRoot = directory.path == tempRoot.path
        var loaded: [BrowserItem] = []
        if !atRoot { loaded.reserveCapacity(contents.count) }
        for url in contents {
            try Task.checkCancellation()
            if atRoot, !FileManagerTemporaryDirectorySupport.isManagedRootItem(url) { continue }
            let values = try? url.resourceValues(forKeys: resourceKeys)
            // Enumeration can return /private/var for /var. Keep the displayed root spelling
            // even if this child vanishes before a refresh or a confirmed removal.
            let name = url.lastPathComponent
            let child = directory.appending(component: name, directoryHint: url.hasDirectoryPath ? .isDirectory : .notDirectory)
            loaded.append(BrowserItem(url: child,
                                      name: name,
                                      type: values?.fileResourceType,
                                      modifiedDate: values?.contentModificationDate,
                                      fileSize: values?.fileSize.map(Int64.init)))
        }
        return loaded
    }

    private nonisolated static func summarizeDirectory(at url: URL,
                                                       fileManager: FileManager) -> DirectorySummary?
    {
        let childKeys: Set<URLResourceKey> = [.fileResourceTypeKey, .fileSizeKey]
        var failed = false
        guard let enumerator = fileManager.enumerator(at: url,
                                                      includingPropertiesForKeys: Array(childKeys),
                                                      options: [.skipsPackageDescendants],
                                                      errorHandler: { _, _ in
                                                          failed = true
                                                          return false
                                                      }) else { return nil }

        var summary = DirectorySummary()
        for case let childURL as URL in enumerator {
            guard !Task.isCancelled, let values = try? childURL.resourceValues(forKeys: childKeys),
                  let type = values.fileResourceType, type != .unknown else { return nil }
            if summary.previewName == nil { summary.previewName = childURL.lastPathComponent }
            if type == .directory {
                summary.folderCount += 1
                continue
            }
            summary.fileCount += 1
            guard let size = values.fileSize, size >= 0, let total = summary.totalSize else {
                summary.totalSize = nil
                continue
            }
            let (sum, overflow) = total.addingReportingOverflow(Int64(size))
            summary.totalSize = overflow ? nil : sum
        }
        return failed ? nil : summary
    }

    private func selectedItems() -> [BrowserItem] {
        tableView.selectedRowIndexes.compactMap { index in
            guard items.indices.contains(index) else { return nil }
            return items[index]
        }
    }

    private nonisolated static func sort(_ items: inout [BrowserItem], by descriptors: [Sort]) {
        items.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }

            for descriptor in descriptors {
                let comparison = compare(lhs, rhs, by: descriptor.column)
                if comparison != .orderedSame {
                    return descriptor.ascending ? comparison == .orderedAscending : comparison == .orderedDescending
                }
            }

            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private nonisolated static func compare(_ lhs: BrowserItem, _ rhs: BrowserItem,
                                            by column: Column) -> ComparisonResult
    {
        func compare<T: Comparable>(_ a: T?, _ b: T?) -> ComparisonResult {
            switch (a, b) {
            case let (a?, b?): a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
            case (.some, .none): .orderedDescending
            case (.none, .some): .orderedAscending
            case (.none, .none): .orderedSame
            }
        }
        return switch column {
        case .modified: compare(lhs.modifiedDate, rhs.modifiedDate)
        case .size: compare(lhs.size, rhs.size)
        case .files: compare(lhs.summary?.fileCount, rhs.summary?.fileCount)
        case .folders: compare(lhs.summary?.folderCount, rhs.summary?.folderCount)
        case .item: (lhs.summary?.previewName ?? "").localizedStandardCompare(rhs.summary?.previewName ?? "")
        case .name: lhs.name.localizedStandardCompare(rhs.name)
        }
    }

    private func stringValue(for item: BrowserItem,
                             column: Column) -> String
    {
        switch column {
        case .name:
            return item.name
        case .modified:
            guard let modifiedDate = item.modifiedDate else { return "" }
            return modifiedDate.formatted(date: .abbreviated, time: .standard)
        case .size:
            guard let size = item.size, size > 0 else { return "" }
            return DialogLayout.formatFileBytes(size)
        case .files:
            guard let fileCount = item.summary?.fileCount, fileCount > 0 else { return "" }
            return "\(fileCount)"
        case .folders:
            guard let folderCount = item.summary?.folderCount, folderCount > 0 else { return "" }
            return "\(folderCount)"
        case .item:
            return item.summary?.previewName ?? ""
        }
    }

    @objc private func refreshContents(_: Any?) {
        reloadContents()
    }

    @objc private func openParentFolder(_: Any?) {
        guard currentDirectory.path != tempRoot.path else { return }
        currentDirectory.deleteLastPathComponent()
        reloadContents()
    }

    @objc private func doubleClickRow(_: Any?) {
        let row = tableView.clickedRow
        guard !isBusy, items.indices.contains(row) else { return }

        let item = items[row]
        if item.isDirectory {
            currentDirectory = item.url
            reloadContents()
            return
        }

        _ = NSWorkspace.shared.open(item.url)
    }

    @objc private func deleteSelection(_: Any?) {
        guard !isBusy else { return }
        let selectedItems = selectedItems()
        guard !selectedItems.isEmpty,
              let window else { return }

        let message: String
        let detailRows: [SZDetailRow]
        if selectedItems.count == 1, let item = selectedItems.first, item.type != nil, item.type != .unknown {
            message = item.isDirectory
                ? SZL10n.upstream("delete.askFolder", item.name)
                : SZL10n.upstream("delete.askFile", item.name)
            detailRows = []
        } else {
            message = SZL10n.upstream("delete.askMultiple", selectedItems.count)
            let names = selectedItems.prefix(5).map { item in
                item.isDirectory && !item.name.hasSuffix("/") ? "\(item.name)/" : item.name
            }
            let preview = FileManagerItemPresentation.previewItemListValue(names: names,
                                                                           totalCount: selectedItems.count)
            detailRows = [
                SZDetailRow(label: SZL10n.string("app.dialog.itemsLabel"),
                            value: preview,
                            monospaced: true),
            ]
        }

        szBeginConfirmation(on: window,
                            title: window.title,
                            message: message,
                            confirmTitle: SZL10n.string("toolbar.delete"),
                            style: .warning,
                            isDestructive: true,
                            detailRows: detailRows)
        { [weak self] confirmed in
            guard confirmed else { return }
            self?.performDelete(items: selectedItems)
        }
    }

    private func performDelete(items itemsToDelete: [BrowserItem]) {
        cancelLoading()
        isDeleting = true
        updateControls()

        let urls = itemsToDelete.map(\.url)
        // Independent of the cancellable browsing task: closing the window must
        // not abandon a deletion that has already been confirmed.
        Task.detached(priority: .userInitiated) { [weak self, tempRoot] in
            let fileManager = FileManager()
            let result = Result {
                for url in urls {
                    guard FileManagerTemporaryDirectorySupport.isInsideRoot(url, root: tempRoot) else {
                        continue
                    }
                    try fileManager.removeItem(at: url)
                }
            }
            await self?.didDelete(result)
        }
    }

    private func didDelete(_ result: Result<Void, Error>) {
        isDeleting = false
        guard window?.isVisible == true else { return }
        // A failure partway through a batch does not undo earlier removals.
        reloadContents()
        if case let .failure(error) = result {
            szPresentError(error, for: window)
        }
    }

    func numberOfRows(in _: NSTableView) -> Int {
        items.count
    }

    func tableViewSelectionDidChange(_: Notification) {
        updateControls()
    }

    func tableView(_: NSTableView,
                   sortDescriptorsDidChange _: [NSSortDescriptor])
    {
        guard !isDeleting, isLoading || !items.isEmpty else { return }
        reloadContents(existingItems: isLoading ? nil : items)
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView?
    {
        guard items.indices.contains(row),
              let tableColumn,
              let column = Column(rawValue: tableColumn.identifier.rawValue)
        else {
            return nil
        }

        let identifier = NSUserInterfaceItemIdentifier("DeleteTemporaryFiles.\(column.rawValue)")
        let item = items[row]
        let cell = makeCellView(for: column,
                                identifier: identifier,
                                tableView: tableView)
        cell.textField?.stringValue = stringValue(for: item, column: column)
        cell.textField?.alignment = column.alignment

        if column == .name {
            cell.imageView?.image = iconProvider.image(for: .filesystem(isDirectory: item.isDirectory, iconPath: item.url.path),
                                                       showsRealFileIcons: true)
        } else {
            cell.imageView?.image = nil
        }

        return cell
    }

    private func makeCellView(for column: Column,
                              identifier: NSUserInterfaceItemIdentifier,
                              tableView: NSTableView) -> NSTableCellView
    {
        if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            return existing
        }

        let cell = NSTableCellView()
        cell.identifier = identifier

        let textField = NSTextField(labelWithString: "")
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.lineBreakMode = column == .name ? .byTruncatingMiddle : .byTruncatingTail
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.textField = textField
        cell.addSubview(textField)

        if column == .name {
            let imageView = NSImageView()
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.imageScaling = .scaleProportionallyDown
            imageView.imageAlignment = .alignCenter
            cell.imageView = imageView
            cell.addSubview(imageView)

            NSLayoutConstraint.activate([
                imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                imageView.widthAnchor.constraint(equalToConstant: 16),
                imageView.heightAnchor.constraint(equalToConstant: 16),
                textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        return cell
    }
}
