import AppKit
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class FileManagerPaneListViewCoordinatorTests: XCTestCase {
    func testUpdateForCurrentLocationUsesLatestLocationProvider() throws {
        try setTestEnvironment("SHICHIZIP_DISABLE_LIST_VIEW_INFO_PERSISTENCE", to: "1")
        let tableView = NSTableView()
        var location = FileManagerPaneListViewLocation(columns: FileManagerColumn.fileSystemColumns,
                                                       folderTypeID: uniqueFolderTypeID())
        let coordinator = FileManagerPaneListViewCoordinator(tableView: tableView,
                                                             currentLocation: { location })

        coordinator.updateForCurrentLocation()
        XCTAssertEqual(tableView.tableColumns.map(\.identifier.rawValue), ["name", "size", "modified", "created"])

        location = FileManagerPaneListViewLocation(columns: FileManagerColumn.archiveColumns(availablePropertyKeys: ["method", "crc"]),
                                                   folderTypeID: uniqueFolderTypeID())
        coordinator.updateForCurrentLocation()

        XCTAssertEqual(tableView.tableColumns.map(\.identifier.rawValue), ["name", "method", "crc"])
    }

    func testSortCommandSortsAndReloadsThroughCoordinator() throws {
        try setTestEnvironment("SHICHIZIP_DISABLE_LIST_VIEW_INFO_PERSISTENCE", to: "1")
        let tableView = NSTableView()
        let folderTypeID = uniqueFolderTypeID()
        var sortedDescriptors: [NSSortDescriptor] = []
        var reloadCount = 0
        let coordinator = FileManagerPaneListViewCoordinator(
            tableView: tableView,
            currentLocation: {
                FileManagerPaneListViewLocation(columns: FileManagerColumn.fileSystemColumns,
                                                folderTypeID: folderTypeID)
            },
            sortItems: { sortedDescriptors = $0 },
            reloadTableData: { reloadCount += 1 },
        )
        coordinator.updateForCurrentLocation()

        coordinator.applySortDescriptor(columnIdentifier: "size",
                                        key: "size",
                                        ascending: false)

        XCTAssertEqual(sortedDescriptors.first?.key, "size")
        XCTAssertEqual(sortedDescriptors.first?.ascending, false)
        XCTAssertEqual(tableView.highlightedTableColumn?.identifier.rawValue, "size")
        XCTAssertEqual(reloadCount, 1)
    }

    func testToggleColumnVisibilityUsesCurrentLocationAndRefreshesPresentation() throws {
        try setTestEnvironment("SHICHIZIP_DISABLE_LIST_VIEW_INFO_PERSISTENCE", to: "1")
        let tableView = NSTableView()
        let folderTypeID = uniqueFolderTypeID()
        var sortedDescriptors: [NSSortDescriptor] = []
        var reloadCount = 0
        let coordinator = FileManagerPaneListViewCoordinator(
            tableView: tableView,
            currentLocation: {
                FileManagerPaneListViewLocation(columns: FileManagerColumn.fileSystemColumns,
                                                folderTypeID: folderTypeID)
            },
            sortItems: { sortedDescriptors = $0 },
            reloadTableData: { reloadCount += 1 },
        )
        coordinator.updateForCurrentLocation()
        coordinator.applySortDescriptor(columnIdentifier: "size",
                                        key: "size",
                                        ascending: false)

        let didHideSize = coordinator.toggleColumnVisibility(.size)

        XCTAssertTrue(didHideSize)
        XCTAssertFalse(tableView.tableColumns.contains { $0.identifier.rawValue == "size" })
        XCTAssertEqual(sortedDescriptors.first?.key, "name")
        XCTAssertEqual(tableView.highlightedTableColumn?.identifier.rawValue, "name")
        XCTAssertEqual(reloadCount, 2)
    }

    func testSavedXMLLayoutsApplyToRenderedNameCellsAndFileOrder() throws {
        let preferences = SZSharedUserDefaults.defaults
        guard preferences.inMemory else { return XCTFail("List fixtures must not touch disk preferences") }
        let directory = try makeTemporaryDirectory(named: "list-geometry")
        let small = directory.appending(component: "alpha-small.bin")
        let large = directory.appending(component: "zulu-large.bin")
        try Data(count: 1).write(to: small)
        try Data(count: 4096).write(to: large)
        for showSize in [true, false] {
            let folderTypeID = uniqueFolderTypeID()
            let key = FileManagerViewPreferences.listViewInfoDefaultsKey(forFolderTypeID: folderTypeID)
            let layout: [String: Any] = [
                "version": 1, "sortKey": showSize ? "size" : "name", "ascending": !showSize,
                "columns": [
                    ["id": "size", "isVisible": showSize, "width": 280.0],
                    ["id": "name", "isVisible": true, "width": 360.0],
                    ["id": "modified", "isVisible": true, "width": 140.0],
                    ["id": "created", "isVisible": true, "width": 140.0],
                ],
            ]
            let xml = try PropertyListSerialization.data(fromPropertyList: layout, format: .xml, options: 0)
            preferences.set(xml, forKey: key)
            defer { preferences.removeObject(forKey: key) }
            let pane = FileManagerPaneView(currentDirectory: directory, addressBarIconSize: 16, listRowHeight: 22)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 480), styleMask: .titled,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            defer { window.close() }
            window.contentView = pane
            let table = pane.tableView
            XCTAssertTrue(table.enclosingScrollView === pane.scrollView)
            let rows = RenderedRows(items: [FileSystemItem(url: small), FileSystemItem(url: large)])
            let location = FileManagerPaneListViewLocation(columns: FileManagerColumn.fileSystemColumns, folderTypeID: folderTypeID)
            let coordinator = FileManagerPaneListViewCoordinator(tableView: table, currentLocation: { location },
                                                                 sortItems: { FileManagerItemSorting.sort(&rows.items, by: $0) })
            coordinator.updateForCurrentLocation()
            coordinator.sortItemsUsingCurrentDescriptors()
            table.dataSource = rows
            table.delegate = rows
            table.reloadData()
            pane.layoutSubtreeIfNeeded()
            let nameColumn = table.column(withIdentifier: .init("name"))
            let sizeColumn = table.column(withIdentifier: .init("size"))
            XCTAssertEqual(nameColumn, showSize ? 1 : 0)
            XCTAssertEqual(sizeColumn, showSize ? 0 : -1)
            XCTAssertEqual(table.tableColumns[nameColumn].width, 360, accuracy: 1)
            if showSize { XCTAssertEqual(table.tableColumns[sizeColumn].width, 280, accuracy: 1) }
            let labels = try (0 ..< 2).map { row in
                let cell = try XCTUnwrap(table.view(atColumn: nameColumn, row: row, makeIfNecessary: true) as? NSTableCellView)
                cell.layoutSubtreeIfNeeded()
                return try XCTUnwrap(cell.textField)
            }
            let order = [small.lastPathComponent, large.lastPathComponent]
            XCTAssertEqual(labels.map(\.stringValue), showSize ? Array(order.reversed()) : order)
            let frame = labels[0].convert(labels[0].bounds, to: table)
            XCTAssertGreaterThan(frame.width, 300)
            if showSize {
                XCTAssertGreaterThan(frame.minX, 300)
                XCTAssertLessThan(frame.minX, 360)
            } else {
                XCTAssertLessThan(frame.minX, 120)
            }
            withExtendedLifetime(rows) {}
        }
    }

    private func uniqueFolderTypeID() -> String {
        "FileManagerPaneListViewCoordinatorTests.\(UUID().uuidString)"
    }
}

@MainActor
private final class RenderedRows: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var items: [FileSystemItem]

    init(items: [FileSystemItem]) {
        self.items = items
    }

    func numberOfRows(in _: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn else { return nil }
        return FileManagerPaneTableCellRenderer.view(in: tableView, for: .filesystem(items[row]), tableColumn: tableColumn,
                                                     columns: FileManagerColumn.fileSystemColumns, fallbackColumns: [],
                                                     dateFormatter: FileManagerViewPreferences.makeListDateFormatter(),
                                                     owner: self, iconSize: NSSize(width: 16, height: 16), showsRealFileIcons: false)
        { _, _, _ in nil }
    }
}
