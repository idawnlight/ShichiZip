import Foundation

struct FileManagerItemStatusSummary: Equatable {
    let fileCount: Int
    let folderCount: Int
    let fileSize: UInt64?
    let folderSize: UInt64?

    var itemCount: Int {
        fileCount + folderCount
    }

    var copyDialogTotalSize: UInt64? {
        guard let fileSize, let folderSize else { return nil }
        let (total, overflow) = fileSize.addingReportingOverflow(folderSize)
        return overflow ? .max : total
    }

    var isEmpty: Bool {
        itemCount == 0
    }
}

enum FileManagerStatusBarLocation: Equatable {
    case fileSystem
    case archive(uncompressedSize: UInt64?)
}

struct FileManagerStatusBarContent: Equatable {
    let summary: String
    let detail: String?
}

struct FileManagerItemDetailField: Equatable, Sendable {
    let label: String
    let value: String
    let isMonospaced: Bool
}

struct FileManagerItemDetails: Equatable, Sendable {
    let title: String
    let subtitle: String?
    let fields: [FileManagerItemDetailField]
    let details: String
}

struct FileManagerCopyDialogSummaryRow: Equatable, Sendable {
    let label: String
    let value: String
}

struct FileManagerOperationSourceInfo: Equatable, Sendable {
    let summaryRows: [FileManagerCopyDialogSummaryRow]
    let location: String
    let isArchiveLocation: Bool
    let previewItems: [String]
    let totalItemCount: Int

    var hasHiddenPreviewItems: Bool {
        totalItemCount > previewItems.count
    }
}

enum FileManagerItemPresentation {
    static func summary(for fileSystemItems: some Sequence<FileSystemItem>) -> FileManagerItemStatusSummary {
        var fileCount = 0
        var folderCount = 0
        var fileSize: UInt64? = 0
        var folderSize: UInt64? = 0
        for item in fileSystemItems {
            if item.isDirectory {
                folderCount += 1
                folderSize = nil
            } else {
                fileCount += 1
                fileSize = addingClamped(fileSize, item.size)
            }
        }
        return FileManagerItemStatusSummary(fileCount: fileCount,
                                            folderCount: folderCount,
                                            fileSize: fileSize,
                                            folderSize: folderSize)
    }

    static func summary(for archiveItems: some Sequence<ArchiveItem>) -> FileManagerItemStatusSummary {
        var fileCount = 0
        var folderCount = 0
        var fileSize: UInt64? = 0
        var folderSize: UInt64? = 0
        for item in archiveItems {
            let size: UInt64? = item.isAnti ? 0 : item.size
            if item.isDirectory {
                folderCount += 1
                folderSize = addingClamped(folderSize, size)
            } else {
                fileCount += 1
                fileSize = addingClamped(fileSize, size)
            }
        }
        return FileManagerItemStatusSummary(fileCount: fileCount,
                                            folderCount: folderCount,
                                            fileSize: fileSize,
                                            folderSize: folderSize)
    }

    static func statusBarContent(displayed: FileManagerItemStatusSummary,
                                 selected: FileManagerItemStatusSummary?,
                                 location: FileManagerStatusBarLocation) -> FileManagerStatusBarContent
    {
        guard let selected, !selected.isEmpty else {
            let detail: String? = switch location {
            case .fileSystem:
                if displayed.fileCount > 0, let fileSize = displayed.fileSize {
                    SZL10n.string("app.fileManager.statusShownFilesSize",
                                  fileSizeString(fileSize))
                } else {
                    nil
                }
            case let .archive(uncompressedSize):
                uncompressedSize.map {
                    SZL10n.string("app.fileManager.statusArchiveUncompressedSize",
                                  fileSizeString($0))
                }
            }
            return FileManagerStatusBarContent(summary: countSummaryText(displayed),
                                               detail: detail)
        }

        return FileManagerStatusBarContent(
            summary: SZL10n.string("app.fileManager.statusSelection",
                                   selected.itemCount,
                                   displayed.itemCount),
            detail: selectedSummaryText(selected),
        )
    }

    static func copyDialogSummaryLines(for summary: FileManagerItemStatusSummary) -> [String] {
        var lines: [String] = []
        if summary.folderCount > 0 {
            lines.append(copyDialogValuePairLine(title: SZL10n.string("column.folders"),
                                                 count: summary.folderCount,
                                                 size: summary.folderSize))
        }
        if summary.fileCount > 0 {
            lines.append(copyDialogValuePairLine(title: SZL10n.string("column.files"),
                                                 count: summary.fileCount,
                                                 size: summary.fileSize))
        }
        if let folderSize = summary.folderSize,
           let fileSize = summary.fileSize,
           let totalSize = summary.copyDialogTotalSize,
           folderSize > 0,
           fileSize > 0
        {
            lines.append("\(SZL10n.string("column.size")): \(fileSizeString(totalSize))")
        }
        return lines
    }

    static func itemPreviewLines(names: [String], totalCount: Int) -> [String] {
        var lines = names.map { "  \($0)" }
        if totalCount > names.count {
            lines.append("  ...")
        }
        return lines
    }

    static func fileSystemItemsInfoText(location: String,
                                        items: [FileSystemItem],
                                        previewItemLimit: Int) -> String
    {
        var lines = [location]
        let names = displayNames(for: items, limit: previewItemLimit)
        lines.append(contentsOf: itemPreviewLines(names: names, totalCount: items.count))
        return lines.joined(separator: "\n")
    }

    static func archiveItemsInfoText(location: String,
                                     items: [ArchiveItem],
                                     previewItemLimit: Int,
                                     includeSummary: Bool) -> String
    {
        var lines: [String] = []
        if includeSummary {
            lines = copyDialogSummaryLines(for: summary(for: items))
            if !lines.isEmpty {
                lines.append("")
            }
        }

        lines.append(location)
        let names = displayNames(for: items,
                                 limit: previewItemLimit,
                                 appendingDirectorySeparators: true)
        lines.append(contentsOf: itemPreviewLines(names: names, totalCount: items.count))
        return lines.joined(separator: "\n")
    }

    private static func copyDialogValuePairLine(title: String, count: Int, size: UInt64?) -> String {
        guard let size else { return "\(title): \(count)" }
        return "\(title): \(count)    ( \(fileSizeString(size)) )"
    }

    static func copyDialogSummaryRows(for summary: FileManagerItemStatusSummary) -> [FileManagerCopyDialogSummaryRow] {
        var rows: [FileManagerCopyDialogSummaryRow] = []
        if summary.folderCount > 0 {
            rows.append(FileManagerCopyDialogSummaryRow(
                label: SZL10n.string("column.folders"),
                value: copyDialogCountAndSizeValue(count: summary.folderCount, size: summary.folderSize),
            ))
        }
        if summary.fileCount > 0 {
            rows.append(FileManagerCopyDialogSummaryRow(
                label: SZL10n.string("column.files"),
                value: copyDialogCountAndSizeValue(count: summary.fileCount, size: summary.fileSize),
            ))
        }
        if let folderSize = summary.folderSize,
           let fileSize = summary.fileSize,
           let totalSize = summary.copyDialogTotalSize,
           folderSize > 0,
           fileSize > 0
        {
            rows.append(FileManagerCopyDialogSummaryRow(
                label: SZL10n.string("column.size"),
                value: fileSizeString(totalSize),
            ))
        }
        return rows
    }

    static func displayNames(for fileSystemItems: [FileSystemItem],
                             limit: Int? = nil,
                             appendingDirectorySeparators: Bool = false) -> [String]
    {
        fileSystemItems.prefix(limit ?? fileSystemItems.count).map { item in
            displayName(item.name,
                        isDirectory: item.isDirectory,
                        appendingDirectorySeparator: appendingDirectorySeparators)
        }
    }

    static func displayNames(for archiveItems: [ArchiveItem],
                             limit: Int? = nil,
                             appendingDirectorySeparators: Bool = false) -> [String]
    {
        archiveItems.prefix(limit ?? archiveItems.count).map { item in
            displayName(item.name,
                        isDirectory: item.isDirectory,
                        appendingDirectorySeparator: appendingDirectorySeparators)
        }
    }

    static func previewItemListValue(names: [String], totalCount: Int) -> String {
        guard !names.isEmpty else { return "" }
        var result = names.joined(separator: "\n")
        if totalCount > names.count {
            result += "\n…"
        }
        return result
    }

    static func fileSystemOperationSourceInfo(location: String,
                                              items: [FileSystemItem],
                                              previewItemLimit: Int,
                                              includeSummary: Bool = true) -> FileManagerOperationSourceInfo
    {
        let summaryRows = includeSummary ? copyDialogSummaryRows(for: summary(for: items)) : []
        let names = displayNames(for: items,
                                 limit: previewItemLimit,
                                 appendingDirectorySeparators: true)
        return FileManagerOperationSourceInfo(summaryRows: summaryRows,
                                              location: location,
                                              isArchiveLocation: false,
                                              previewItems: names,
                                              totalItemCount: items.count)
    }

    static func archiveOperationSourceInfo(location: String,
                                           items: [ArchiveItem],
                                           previewItemLimit: Int,
                                           includeSummary: Bool = true) -> FileManagerOperationSourceInfo
    {
        let summaryRows = includeSummary ? copyDialogSummaryRows(for: summary(for: items)) : []
        let names = displayNames(for: items,
                                 limit: previewItemLimit,
                                 appendingDirectorySeparators: true)
        return FileManagerOperationSourceInfo(summaryRows: summaryRows,
                                              location: location,
                                              isArchiveLocation: true,
                                              previewItems: names,
                                              totalItemCount: items.count)
    }

    static func details(for item: FileSystemItem) -> FileManagerItemDetails {
        let fields = fileSystemDetailRows(for: item)
        let parentPath = item.url.deletingLastPathComponent().path
        return FileManagerItemDetails(
            title: item.name,
            subtitle: parentPath.isEmpty ? nil : parentPath,
            fields: fields,
            details: detailLines(fields),
        )
    }

    static func details(for item: ArchiveItem,
                        entryProperties: [FileManagerArchiveEntryProperty],
                        locationPath: String? = nil) -> FileManagerItemDetails
    {
        let fields = archiveDetailRows(for: item,
                                       entryProperties: entryProperties)
        let trimmedLocation = locationPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        return FileManagerItemDetails(
            title: item.name.isEmpty ? SZL10n.string("properties.title") : item.name,
            subtitle: (trimmedLocation?.isEmpty == false) ? trimmedLocation : nil,
            fields: fields,
            details: detailLines(fields),
        )
    }

    static func parentRowListCellText(for columnID: FileManagerColumnID) -> String {
        columnID == .name ? ".." : ""
    }

    static func listCellText(for item: FileSystemItem,
                             columnID: FileManagerColumnID,
                             dateFormatter: DateFormatter) -> String
    {
        fileSystemDetailValue(for: columnID, item: item, dateFormatter: dateFormatter) ?? ""
    }

    static func listCellText(for item: ArchiveItem,
                             columnID: FileManagerColumnID,
                             dateFormatter: DateFormatter) -> String
    {
        ArchiveItemPresentation.listCellText(for: item,
                                             columnID: columnID,
                                             dateFormatter: dateFormatter)
    }

    static func formattedAttributes(_ attributes: UInt32) -> String {
        ArchiveItemPresentation.formattedAttributes(attributes)
    }

    private static func countSummaryText(_ summary: FileManagerItemStatusSummary) -> String {
        SZL10n.string("app.fileManager.statusSummaryPair",
                      itemCountText(summary.fileCount,
                                    singularKey: "app.fileManager.statusFile",
                                    pluralKey: "app.fileManager.statusFiles"),
                      itemCountText(summary.folderCount,
                                    singularKey: "app.fileManager.statusFolder",
                                    pluralKey: "app.fileManager.statusFolders"))
    }

    static func selectedSummaryText(_ summary: FileManagerItemStatusSummary) -> String {
        let filesText = itemCountText(summary.fileCount,
                                      singularKey: "app.fileManager.statusFile",
                                      pluralKey: "app.fileManager.statusFiles",
                                      size: summary.fileSize)
        let foldersText = itemCountText(summary.folderCount,
                                        singularKey: "app.fileManager.statusFolder",
                                        pluralKey: "app.fileManager.statusFolders")

        return switch (summary.fileCount, summary.folderCount) {
        case (_, 0):
            filesText
        case (0, _):
            foldersText
        default:
            SZL10n.string("app.fileManager.statusSummaryPair", filesText, foldersText)
        }
    }

    private static func itemCountText(_ count: Int,
                                      singularKey: String,
                                      pluralKey: String,
                                      size: UInt64? = nil) -> String
    {
        let itemWord = SZL10n.string(count == 1 ? singularKey : pluralKey)
        if let size {
            return SZL10n.string("app.fileManager.statusItemCountWithSize",
                                 count,
                                 itemWord,
                                 fileSizeString(size))
        }
        return SZL10n.string("app.fileManager.statusItemCount", count, itemWord)
    }

    private static func addingClamped(_ lhs: UInt64?, _ rhs: UInt64?) -> UInt64? {
        guard let lhs, let rhs else { return nil }
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }

    private static func copyDialogCountAndSizeValue(count: Int, size: UInt64?) -> String {
        guard let size else { return "\(count)" }
        return "\(count)  (\(fileSizeString(size)))"
    }

    private static func fileSizeString(_ size: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file)
    }

    private static func displayName(_ name: String,
                                    isDirectory: Bool,
                                    appendingDirectorySeparator: Bool) -> String
    {
        guard appendingDirectorySeparator, isDirectory, !name.hasSuffix("/") else { return name }
        return name + "/"
    }

    private static func fileSystemTypeText(url: URL, isDirectory: Bool) -> String {
        if isDirectory {
            return SZL10n.string("column.folder")
        }

        let fileExtension = url.pathExtension.uppercased()
        return fileExtension.isEmpty ? SZL10n.string("menu.file") : fileExtension
    }

    private static func fileSystemDetailRows(for item: FileSystemItem) -> [FileManagerItemDetailField] {
        let dateFormatter = FileManagerViewPreferences.makeDateFormatter(dateStyle: .long,
                                                                         timeStyle: .medium)
        let typeRow = FileManagerItemDetailField(
            label: SZL10n.string("column.type"),
            value: fileSystemTypeText(url: item.url, isDirectory: item.isDirectory),
            isMonospaced: false,
        )
        let columnRows = FileManagerColumn.fileSystemColumns.compactMap { column -> FileManagerItemDetailField? in
            guard let value = fileSystemDetailValue(for: column.id,
                                                    item: item,
                                                    dateFormatter: dateFormatter),
                !value.isEmpty
            else { return nil }

            return FileManagerItemDetailField(
                label: column.title,
                value: value,
                isMonospaced: column.textStyle == .fixedWidth,
            )
        }

        return [typeRow] + columnRows
    }

    private static func fileSystemDetailValue(for columnID: FileManagerColumnID,
                                              item: FileSystemItem,
                                              dateFormatter: DateFormatter) -> String?
    {
        switch columnID {
        case .name:
            item.name
        case .size:
            item.formattedSize
        case .packedSize:
            item.formattedPackedSize
        case .modified:
            item.modifiedDate.map { dateFormatter.string(from: $0) }
        case .created:
            item.createdDate.map { dateFormatter.string(from: $0) }
        case .accessed:
            item.accessedDate.map { dateFormatter.string(from: $0) }
        case .changed:
            item.changedDate.map { dateFormatter.string(from: $0) }
        case .attributes:
            formattedAttributes(item.attributes)
        case .inode:
            item.inode.map(String.init)
        case .links:
            item.links.map(String.init)
        default:
            nil
        }
    }

    private static func archiveDetailRows(for item: ArchiveItem,
                                          entryProperties: [FileManagerArchiveEntryProperty]) -> [FileManagerItemDetailField]
    {
        let rows = FileManagerColumn.archiveColumns(entryProperties: entryProperties).compactMap { column -> FileManagerItemDetailField? in
            guard let value = archiveDetailValue(for: column.id, item: item) else { return nil }
            return FileManagerItemDetailField(
                label: column.title,
                value: value,
                isMonospaced: column.textStyle == .fixedWidth,
            )
        }

        guard !rows.isEmpty else {
            return [
                FileManagerItemDetailField(
                    label: FileManagerColumn.definition(for: .name).title,
                    value: item.name,
                    isMonospaced: false,
                ),
            ]
        }

        return rows
    }

    private static func archiveDetailValue(for columnID: FileManagerColumnID,
                                           item: ArchiveItem) -> String?
    {
        if let value = item.propertyValues[columnID.rawValue], !value.isEmpty {
            return value
        }

        guard item.index < 0, columnID == .name else { return nil }
        return item.name
    }

    private static func detailLines(_ rows: [FileManagerItemDetailField]) -> String {
        rows.map { field in
            SZL10n.labelValue(label: SZL10n.colonLabel(text: field.label), value: field.value)
        }.joined(separator: "\n")
    }
}
