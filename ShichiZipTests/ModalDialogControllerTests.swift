import AppKit
import Security
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class ModalDialogControllerTests: XCTestCase {
    func testHistoryEditsSurviveCancelAndOpenReturnsOnlyTheSelectedURL() throws {
        let entries = ["alpha", "bravo", "charlie"].map { FileManager.default.temporaryDirectory.appending(path: $0) }
        let parent = makeSheetParent()
        defer { parent.close() }

        func present(_ urls: [URL], action: (NSTableView, NSTextField, NSView) throws -> Void) throws -> FoldersHistoryWindowController.Result {
            let history = FoldersHistoryWindowController(entries: urls)
            defer { withExtendedLifetime(history) {} }
            var result: FoldersHistoryWindowController.Result?
            history.beginSheetModal(for: parent) { result = $0 }
            let sheet = try XCTUnwrap(parent.attachedSheet)
            defer { (sheet.windowController as? SZModalDialogController)?.cancelModalPresentation() }
            let root = try XCTUnwrap(sheet.contentView)
            let table = try XCTUnwrap(findView(withIdentifier: "foldersHistory.tableView", in: root) as? NSTableView)
            let status = try XCTUnwrap(findView(withIdentifier: "foldersHistory.statusLabel", in: root) as? NSTextField)
            XCTAssertEqual(table.numberOfRows, urls.count)
            XCTAssertEqual(table.selectedRow, 0)
            XCTAssertTrue(status.stringValue.hasPrefix("\(urls.count) "))
            try action(table, status, root)
            XCTAssertNil(parent.attachedSheet)
            return try XCTUnwrap(result)
        }

        let edited = try present(entries) { table, status, root in
            table.selectRowIndexes([1], byExtendingSelection: false)
            try XCTUnwrap(findButton(withIdentifier: "foldersHistory.deleteButton", in: root)).performClick(nil)
            XCTAssertEqual(table.numberOfRows, 2)
            XCTAssertEqual(table.selectedRow, 1)
            XCTAssertTrue(status.stringValue.hasPrefix("2 "))
            try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root)).performClick(nil)
        }
        XCTAssertNil(edited.selectedURL)
        XCTAssertEqual(edited.updatedEntries, [entries[0], entries[2]].map(\.standardizedFileURL))

        let opened = try present(edited.updatedEntries) { table, _, root in
            table.selectRowIndexes([1], byExtendingSelection: false)
            try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: root)).performClick(nil)
        }
        XCTAssertEqual(opened.selectedURL, entries[2].standardizedFileURL)
        XCTAssertEqual(opened.updatedEntries, edited.updatedEntries)

        let cleared = try present(edited.updatedEntries) { table, status, root in
            let clear = try XCTUnwrap(findButton(withIdentifier: "foldersHistory.clearButton", in: root))
            clear.performClick(nil)
            XCTAssertEqual(table.numberOfRows, 0)
            XCTAssertEqual(table.selectedRow, -1)
            XCTAssertTrue(status.stringValue.hasPrefix("0 "))
            XCTAssertFalse(clear.isEnabled)
            XCTAssertFalse(try XCTUnwrap(findButton(withIdentifier: "foldersHistory.deleteButton", in: root)).isEnabled)
            XCTAssertFalse(try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: root)).isEnabled)
            try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root)).performClick(nil)
        }
        XCTAssertNil(cleared.selectedURL)
        XCTAssertEqual(cleared.updatedEntries, [])
    }

    func testZipUpdateEncryptionModalDefaultsFocusValidationAndPasswordVisibility() throws {
        for method in [SZEncryptionMethod.none, .zipCrypto, .AES256] {
            szAfterModalEvent {
                do {
                    let window = try XCTUnwrap(NSApp.modalWindow)
                    let dialog = try XCTUnwrap(window.windowController as? SZModalDialogController)
                    defer { dialog.cancelModalPresentation() }
                    let root = try XCTUnwrap(window.contentView)
                    let popup = try XCTUnwrap(self.findView(withIdentifier: "archiveUpdateEncryption.encryption", in: root) as? NSPopUpButton)
                    let secure = try XCTUnwrap(self.findView(withIdentifier: "archiveUpdateEncryption.password", in: root) as? NSSecureTextField)
                    let plain = try XCTUnwrap(self.findView(withIdentifier: "archiveUpdateEncryption.passwordPlain", in: root) as? NSTextField)
                    let reveal = try XCTUnwrap(self.findButton(withIdentifier: "archiveUpdateEncryption.showPassword", in: root))
                    let accept = try XCTUnwrap(self.findButton(withIdentifier: "modal.button.1", in: root))
                    @MainActor
                    func select(_ encryption: SZEncryptionMethod) {
                        XCTAssertTrue(popup.selectItem(withTag: encryption.rawValue))
                        XCTAssertTrue(popup.sendAction(popup.action, to: popup.target))
                    }
                    XCTAssertEqual(popup.selectedTag(), method.rawValue)
                    XCTAssertEqual(secure.isEnabled, method != .none)
                    XCTAssertEqual(reveal.isEnabled, method != .none)
                    XCTAssertTrue(plain.isHidden)
                    if method == .none {
                        select(.AES256)
                        XCTAssertTrue(secure.isEnabled && reveal.isEnabled)
                    }
                    XCTAssertNotNil(secure.currentEditor())
                    XCTAssertTrue(window.firstResponder === secure.currentEditor())
                    if method == .zipCrypto {
                        accept.performClick(nil)
                        let error = try XCTUnwrap(window.attachedSheet)
                        XCTAssertTrue(error.sheetParent === window)
                        try XCTUnwrap(error.windowController as? SZModalDialogController).cancelModalPresentation()
                        XCTAssertNil(window.attachedSheet)
                        XCTAssertTrue(NSApp.modalWindow === window)
                    }
                    secure.stringValue = "typed password"
                    reveal.performClick(nil)
                    XCTAssertEqual(plain.stringValue, "typed password")
                    XCTAssertEqual(secure.stringValue, "")
                    if method == .AES256 {
                        select(.none)
                        XCTAssertFalse(reveal.isEnabled || secure.isEnabled)
                        XCTAssertTrue(plain.isHidden)
                        XCTAssertEqual(plain.stringValue, "")
                    }
                    if method == .none {
                        try XCTUnwrap(self.findButton(withIdentifier: "modal.button.0", in: root)).performClick(nil)
                    } else {
                        accept.performClick(nil)
                    }
                } catch {
                    XCTFail("Missing ZIP update controls: \(error)")
                    if NSApp.modalWindow != nil { NSApp.abortModal() }
                }
            }
            let choice = ArchiveUpdateEncryptionDialog.runModal(forArchive: "fixture.zip", defaultEncryption: method)
            if method == .none {
                XCTAssertNil(choice)
            } else {
                let result = try XCTUnwrap(choice)
                XCTAssertEqual(result.encryption, method == .AES256 ? .none : .zipCrypto)
                XCTAssertEqual(result.password, method == .AES256 ? nil : "typed password")
            }
        }
    }

    func testErrorDialogShowsPOSIXReasonOnlyOnceForDirectAndWrappedErrors() throws {
        let path = "/tmp/not-a-directory"
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR), userInfo: [NSFilePathErrorKey: path])
        let reason = posix.localizedFailureReason ?? posix.localizedDescription
        let direct = szMakeErrorDialogController(for: posix)
        defer { direct.window?.close() }
        let root = try XCTUnwrap(direct.window?.contentView)
        let title = try XCTUnwrap(findView(withIdentifier: "modal.title", in: root) as? NSTextField)
        XCTAssertTrue(title.stringValue.contains(reason))
        XCTAssertNil(findView(withIdentifier: "modal.message", in: root))
        let pathLabel = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: root) as? NSTextField)
        XCTAssertEqual(pathLabel.stringValue, path)

        for outerReason: String? in [nil, ""] {
            var info: [String: Any] = [NSFilePathErrorKey: path, NSUnderlyingErrorKey: posix]
            info[NSLocalizedFailureReasonErrorKey] = outerReason
            let wrapped = CocoaError(.fileWriteUnknown, userInfo: info)
            let controller = szMakeErrorDialogController(for: wrapped)
            defer { controller.window?.close() }
            let content = try XCTUnwrap(controller.window?.contentView)
            let message = try XCTUnwrap(findView(withIdentifier: "modal.message", in: content) as? NSTextField)
            XCTAssertEqual(message.stringValue, reason)
        }
    }

    func testErrorDialogOmitsSuggestionAlreadyInTitle() throws {
        let error = NSError(domain: "test", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "E1 / S1",
            NSLocalizedRecoverySuggestionErrorKey: "S1",
        ])
        let controller = szMakeErrorDialogController(for: error)
        defer { controller.window?.close() }
        let root = try XCTUnwrap(controller.window?.contentView)
        XCTAssertNil(findView(withIdentifier: "modal.message", in: root))
    }

    func testStructuredErrorsBoundTheIssueListAndKeepItsLastRowReachable() throws {
        let path = "/tmp/archives/failed.zip"
        let issues = (0 ..< 30).map { index in
            SZArchiveUpdateIssue(stage: .extract, path: "folder/\(index).txt", errorCode: 1, message: "E\(index)")
        }
        let error = NSError(domain: SZArchiveErrorDomain, code: SZArchiveError.Code.partialFailure.rawValue, userInfo: [
            NSFilePathErrorKey: path,
            SZArchiveErrorIssuesKey: issues,
            SZArchiveErrorTotalIssueCountKey: NSNumber(value: UInt64(36)),
            SZArchiveErrorIssuesTruncatedKey: true,
            NSLocalizedFailureReasonErrorKey: "old reason",
            NSLocalizedRecoverySuggestionErrorKey: "Retry after making more space.",
        ])
        let controller = szMakeErrorDialogController(for: error)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let pathLabel = try XCTUnwrap(findView(withIdentifier: "errorDialog.subtitlePath", in: root) as? NSTextField)
        XCTAssertEqual(pathLabel.stringValue, path)
        XCTAssertTrue(pathLabel.isSelectable)
        let suggestion = try XCTUnwrap(findView(withIdentifier: "modal.message", in: root) as? NSTextField)
        XCTAssertEqual(suggestion.stringValue, "Retry after making more space.")
        XCTAssertTrue(suggestion.isSelectable)
        let count = try XCTUnwrap(findView(withIdentifier: "issueList.summary", in: root) as? NSTextField)
        XCTAssertEqual(count.textColor, .systemRed)
        XCTAssertTrue(count.stringValue.hasSuffix("36"))
        let footer = try XCTUnwrap(findView(withIdentifier: "issueList.truncated", in: root) as? NSTextField)
        XCTAssertTrue(footer.stringValue.hasSuffix("30 / 36"))
        let scroll = try XCTUnwrap(findView(withIdentifier: "operationProgress.issues", in: root) as? NSScrollView)
        let well = try XCTUnwrap(scroll.superview as? SZDetailsWellView)
        XCTAssertTrue(well.isBordered)
        XCTAssertFalse(suggestion.isDescendant(of: well))
        XCTAssertEqual(well.frame.width, 420, accuracy: 0.5)
        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertEqual(scroll.frame.height, 230, accuracy: 0.5)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.frame.height, scroll.contentSize.height)
        let first = try XCTUnwrap(findView(withIdentifier: "operationProgress.issue.0", in: document))
        let last = try XCTUnwrap(findView(withIdentifier: "operationProgress.issue.29", in: document))
        XCTAssertFalse(first.visibleRect.isEmpty)
        let fields = collectTextFields(in: last)
        XCTAssertEqual(fields.map(\.stringValue), ["folder/29.txt", "E29"])
        XCTAssertTrue(fields.allSatisfy { $0.isSelectable && $0.lineBreakMode == .byWordWrapping })
        last.scrollToVisible(last.bounds)
        XCTAssertFalse(last.visibleRect.isEmpty)
        let ok = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
        XCTAssertTrue(window.defaultButtonCell === ok.cell)
        XCTAssertFalse(ok.isDescendant(of: scroll))
    }

    func testCorruptArchiveOpenSeparatesFilenamePathAndReason() throws {
        let url = try makeArchive(named: "corrupt")
        try Data(contentsOf: url).dropLast().write(to: url)
        do {
            try SZArchive().open(atPath: url.path, session: nil)
            XCTFail("A truncated 7z header must fail to open")
        } catch {
            let error = error as NSError
            XCTAssertEqual(error.domain, SZArchiveErrorDomain)
            XCTAssertEqual(error.code, SZArchiveError.Code.invalidArchive.rawValue)
            XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, url.path)
            let controller = szMakeErrorDialogController(for: error)
            let window = try XCTUnwrap(controller.window)
            defer { window.close() }
            let root = try XCTUnwrap(window.contentView)
            let title = try XCTUnwrap(findView(withIdentifier: "modal.title", in: root) as? NSTextField)
            XCTAssertTrue(title.stringValue.contains(url.lastPathComponent))
            XCTAssertFalse(title.stringValue.contains(url.deletingLastPathComponent().path))
            let path = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: root) as? NSTextField)
            XCTAssertEqual(path.stringValue, url.path)
            XCTAssertTrue(path.isSelectable)
            let reason = try XCTUnwrap(error.localizedFailureReason)
            let message = try XCTUnwrap(findView(withIdentifier: "modal.message", in: root) as? NSTextField)
            XCTAssertTrue(message.stringValue.contains(reason))
            XCTAssertTrue(message.isSelectable)
            XCTAssertNil(findView(withIdentifier: "errorDialog.subtitlePath", in: root))
        }
    }

    func testAlertsAndPromptsKeepTheirFullSizeContentWithoutACloseButton() throws {
        for style: SZDialogStyle in [.informational, .warning, .critical, .password, .prompt] {
            let dialog = SZModalDialogController(style: style, title: "Message",
                                                 actions: [SZDialogAction(title: "OK", roles: [.default, .cancel])])
            let window = try XCTUnwrap(dialog.window)
            defer { window.close() }
            XCTAssertTrue(window.styleMask.contains([.titled, .fullSizeContentView]))
            XCTAssertFalse(window.styleMask.contains(.closable))
            XCTAssertNil(window.standardWindowButton(.closeButton))
            XCTAssertEqual(window.titleVisibility, .hidden)
            XCTAssertTrue(window.titlebarAppearsTransparent)
        }
    }

    func testStandaloneFormClosesThroughItsCancelAction() throws {
        try checkStandaloneClose {
            SZModalDialogController(style: .form, title: "Add to Archive", actions: [
                SZDialogAction(title: "Add", roles: .default),
                SZDialogAction(title: "Cancel", roles: .cancel),
            ])
        }
    }

    private func checkStandaloneClose(_ makeDialog: () -> SZModalDialogController) throws {
        for useShortcut in [false, true] {
            let dialog = makeDialog()
            let window = try XCTUnwrap(dialog.window)
            defer { window.close() }
            let commandW = try keyEvent("w", code: 13, modifiers: .command, in: window)
            var validated: [Int] = []
            dialog.shouldFinishHandler = { index in
                validated.append(index)
                return true
            }
            szAfterModalEvent {
                defer { dialog.cancelModalPresentation() }
                XCTAssertTrue(NSApp.modalWindow === window)
                XCTAssertNil(window.sheetParent)
                self.checkStandaloneTitlebar(window)
                if useShortcut {
                    XCTAssertTrue(window.performKeyEquivalent(with: commandW))
                } else {
                    window.performClose(nil)
                }
                XCTAssertFalse(window.isVisible)
            }
            XCTAssertEqual(dialog.runModal(), dialog.cancelButtonIndex)
            XCTAssertEqual(validated, [dialog.cancelButtonIndex])
        }
    }

    private func checkStandaloneTitlebar(_ window: NSWindow) {
        XCTAssertTrue(window.styleMask.contains([.titled, .closable]))
        XCTAssertFalse(window.styleMask.contains(.fullSizeContentView))
        XCTAssertEqual(window.titleVisibility, .visible)
        XCTAssertFalse(window.titlebarAppearsTransparent)
        guard let content = window.contentView, let close = window.standardWindowButton(.closeButton) else {
            return XCTFail("Missing content or close button")
        }
        let closeFrame = close.convert(close.bounds, to: nil)
        XCTAssertFalse(closeFrame.isEmpty)
        XCTAssertFalse(closeFrame.intersects(content.convert(content.bounds, to: nil)))
    }

    func testTitlesUseTheirNaturalWidthUpToEachStylesMaximum() throws {
        for style: SZDialogStyle in [.prompt, .critical, .form] {
            let metrics = style.metrics
            var medium = "Cannot open the selected archive"
            while DialogLayout.measureLabelWidth(medium, size: metrics.titleFontSize, weight: .bold) <= metrics.baseColumnWidth {
                medium += " file"
            }
            let singleLine = DialogLayout.makeLabel(medium, size: metrics.titleFontSize, weight: .bold).fittingSize.height
            for title in ["Cannot open the selected archive", medium, medium + medium] {
                let dialog = SZModalDialogController(style: style, title: title,
                                                     actions: [SZDialogAction(title: "OK", roles: [.default, .cancel])])
                defer { dialog.window?.close() }
                let root = try XCTUnwrap(dialog.window?.contentView)
                root.layoutSubtreeIfNeeded()
                let label = try XCTUnwrap(findView(withIdentifier: "modal.title", in: root) as? NSTextField)
                let natural = DialogLayout.measureLabelWidth(title, size: metrics.titleFontSize, weight: .bold)
                let width = label.alignmentRect(forFrame: label.frame).width
                XCTAssertLessThanOrEqual(width, metrics.maxColumnWidth + 0.5)
                if natural <= metrics.maxColumnWidth {
                    XCTAssertEqual(label.frame.height, singleLine, accuracy: 1, title)
                    if natural <= metrics.baseColumnWidth {
                        XCTAssertEqual(root.frame.width, metrics.minWidth, accuracy: 1)
                    } else {
                        XCTAssertGreaterThan(width, metrics.baseColumnWidth)
                    }
                } else {
                    XCTAssertGreaterThan(label.frame.height, singleLine, title)
                }
            }
        }
    }

    func testErrorProseAlwaysUsesAnUnboxedMessageAndOnlyLongTextScrolls() throws {
        let reason = "The operation could not be completed because there is not enough space on the destination volume."
        let retry = "Choose a different destination or make more space available on this volume, and then try again."
        for hasPath in [false, true] {
            for lines in [1, 100] {
                let explanation = Array(repeating: reason, count: lines).joined(separator: "\n")
                var info: [String: Any] = [NSLocalizedDescriptionKey: "Cannot save the file",
                                           NSLocalizedFailureReasonErrorKey: explanation,
                                           NSLocalizedRecoverySuggestionErrorKey: retry]
                if hasPath { info[NSFilePathErrorKey] = "/tmp/target.txt" }
                let controller = szMakeErrorDialogController(for: NSError(domain: "test", code: 1, userInfo: info))
                defer { controller.window?.close() }
                let root = try XCTUnwrap(controller.window?.contentView)
                let message = try XCTUnwrap(findView(withIdentifier: "modal.message", in: root) as? NSTextField)
                XCTAssertEqual(message.stringValue, explanation + "\n\n" + retry)
                XCTAssertTrue(message.isSelectable)
                XCTAssertFalse(message.drawsBackground || message.isBordered || message.isBezeled)
                let wells = detailWells(in: root)
                XCTAssertEqual(wells.count, hasPath ? 1 : 0)
                XCTAssertFalse(wells.contains { message.isDescendant(of: $0) })
                if lines == 1 {
                    XCTAssertGreaterThan(message.frame.height, 72)
                    XCTAssertLessThanOrEqual(message.frame.height, 240)
                    XCTAssertNil(message.enclosingScrollView)
                } else {
                    let scroll = try XCTUnwrap(message.enclosingScrollView)
                    XCTAssertEqual(scroll.frame.height, 240, accuracy: 0.5)
                    XCTAssertFalse(scroll.drawsBackground)
                    XCTAssertEqual(scroll.borderType, .noBorder)
                    XCTAssertGreaterThan(message.frame.height, scroll.contentSize.height)
                    XCTAssertFalse(wells.contains { $0.isDescendant(of: scroll) })
                }
            }
        }
    }

    func testMultilineDiagnosticsScrollWithoutMovingTheAction() throws {
        let diagnostics = (1 ... 100).map { "E\($0)" }.joined(separator: "\n")
        let error = NSError(domain: "test", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "A",
            NSLocalizedFailureReasonErrorKey: diagnostics,
        ])
        let controller = szMakeErrorDialogController(for: error)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(findScrollView(in: root))
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.frame.height, scroll.contentSize.height)
        let details = try XCTUnwrap(collectTextFields(in: document).first { $0.stringValue == diagnostics })
        XCTAssertTrue(details.isSelectable)
        let action = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
        XCTAssertFalse(action.isDescendant(of: scroll))
        XCTAssertTrue(root.bounds.contains(action.convert(action.bounds, to: root)))
    }

    func testLongSingleParagraphErrorWithPathKeepsPathVisibleAndBoundsDetailsViewport() throws {
        let longReason = String(repeating: "Diagnostic detail token ", count: 180)
        let path = "/tmp/corrupted-archive.zip"
        let error = NSError(domain: SZArchiveErrorDomain, code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Cannot open archive",
            NSLocalizedFailureReasonErrorKey: longReason,
            NSFilePathErrorKey: path,
        ])
        let controller = szMakeErrorDialogController(for: error)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()

        let scroll = try XCTUnwrap(findScrollView(in: root))
        scroll.scrollerStyle = .legacy
        root.layoutSubtreeIfNeeded()

        XCTAssertFalse(scroll.drawsBackground)
        XCTAssertEqual(scroll.borderType, .noBorder)
        XCTAssertEqual(scroll.frame.height, 240, accuracy: 1.0)
        let pathValue = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: root) as? NSTextField)
        XCTAssertEqual(pathValue.stringValue, path)
        XCTAssertGreaterThan(pathValue.frame.height, 12, "Path well must never collapse to 0pt")
        XCTAssertFalse(pathValue.visibleRect.isEmpty)
        XCTAssertFalse(pathValue.isDescendant(of: scroll))

        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.frame.height, scroll.contentSize.height)
        XCTAssertEqual(document.frame.width, scroll.contentSize.width, accuracy: 1)
        let reasonField = try XCTUnwrap(collectTextFields(in: document).first { $0.stringValue == longReason })
        XCTAssertTrue(reasonField.isSelectable)
        let width = reasonField.alignmentRect(forFrame: reasonField.frame).width
        XCTAssertEqual(reasonField.preferredMaxLayoutWidth, width, accuracy: 1)
        let expected = DialogLayout.makeWrappingLabel(longReason, maxWidth: width, size: SZDialogStyle.critical.metrics.messageFontSize, selectable: true)
        XCTAssertGreaterThanOrEqual(reasonField.frame.height, expected.fittingSize.height - 1)
        XCTAssertLessThan(width, scroll.frame.width)
        XCTAssertGreaterThanOrEqual(document.frame.height, reasonField.alignmentRect(forFrame: reasonField.frame).height - 1)
        let ok = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
        XCTAssertFalse(ok.isDescendant(of: scroll))
        XCTAssertTrue(root.bounds.contains(ok.convert(ok.bounds, to: root)))
    }

    func testOversizedErrorTitleAndDuplicateRecoveryArePreservedOnceInSelectableDetails() throws {
        let description = String(repeating: "Could not open this archive. ", count: 180)
        let message = "Try a different file."
        let error = NSError(domain: "test", code: 1, userInfo: [
            NSLocalizedDescriptionKey: description,
            NSLocalizedFailureReasonErrorKey: message,
            NSLocalizedRecoverySuggestionErrorKey: message,
        ])
        let controller = szMakeErrorDialogController(for: error)
        defer { controller.window?.close() }
        let root = try XCTUnwrap(controller.window?.contentView)
        let title = try XCTUnwrap(findView(withIdentifier: "modal.title", in: root) as? NSTextField)
        XCTAssertEqual(title.stringValue, SZL10n.string("column.error"))
        let scroll = try XCTUnwrap(findView(withIdentifier: "modal.messageScroll", in: root) as? NSScrollView)
        let body = try XCTUnwrap(findView(withIdentifier: "modal.message", in: scroll) as? NSTextField)
        XCTAssertTrue(detailWells(in: root).isEmpty)
        XCTAssertTrue(body.isSelectable)
        XCTAssertEqual(body.stringValue, description + "\n\n" + message)
        XCTAssertEqual(scroll.frame.height, 240, accuracy: 0.5)
    }

    func testDetailsOnlyScrollWhenTheirMeasuredHeightExceedsTheViewport() throws {
        for height: CGFloat in [239, 240, 241] {
            let details = NSView()
            details.heightAnchor.constraint(equalToConstant: height).isActive = true
            let controller = SZModalDialogController(style: .warning, title: "Details", detailsView: details,
                                                     actions: [SZDialogAction(title: "OK", roles: [.default, .cancel])])
            defer { controller.window?.close() }
            let root = try XCTUnwrap(controller.window?.contentView)
            let scroll = findScrollView(in: root)
            XCTAssertEqual(scroll != nil, height > 240)
            XCTAssertEqual(details.frame.height, height, accuracy: 0.5)
            if let scroll { XCTAssertEqual(scroll.frame.height, 240, accuracy: 0.5) }
        }
    }

    func testUpdatedDetailUsesTheWholeColumnRatherThanTheInitialShortValueWidth() throws {
        let well = SZDetailsWellView(rows: [SZDetailRow(label: "Size", value: "…", monospaced: true)], maxWidth: 440)
        well.widthAnchor.constraint(equalToConstant: 440).isActive = true
        let controller = SZModalDialogController(style: .informational, title: "Extract", detailsView: well,
                                                 actions: [SZDialogAction(title: "OK", roles: [.default, .cancel])])
        defer { controller.window?.close() }
        let root = try XCTUnwrap(controller.window?.contentView)
        let field = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: well) as? NSTextField)
        let singleLineHeight = field.frame.height
        well.setValue("123,456,789 bytes", forRowAt: 0)
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.frame.height, singleLineHeight, accuracy: 0.5)
        XCTAssertEqual(field.preferredMaxLayoutWidth, field.alignmentRect(forFrame: field.frame).width, accuracy: 1)
    }

    func testFormAndTallFooterKeepTheirFittingHeightsOnASmallParent() throws {
        let parent = makeSheetParent()
        defer { parent.close() }
        parent.setContentSize(NSSize(width: 480, height: 220))
        let controls = NSView()
        let footer = NSView()
        NSLayoutConstraint.activate([
            controls.heightAnchor.constraint(equalToConstant: 520),
            footer.widthAnchor.constraint(equalToConstant: 120),
            footer.heightAnchor.constraint(equalToConstant: 66),
        ])
        let controller = SZModalDialogController(style: .form, title: "Form",
                                                 actions: [SZDialogAction(title: "OK", roles: [.default, .cancel])],
                                                 accessoryView: controls, footerAccessoryView: footer)
        let window = try XCTUnwrap(controller.window)
        let root = try XCTUnwrap(window.contentView)
        let size = root.frame.size
        controller.beginSheetModal(for: parent) { _ in }
        defer { controller.cancelModalPresentation() }
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(root.frame.size, size)
        XCTAssertGreaterThan(size.height, parent.frame.height)
        XCTAssertNil(findScrollView(in: root))
        XCTAssertEqual(controls.frame.height, 520, accuracy: 0.5)
        XCTAssertEqual(footer.superview?.frame.height ?? 0, 66, accuracy: 0.5)
        XCTAssertTrue(root.bounds.contains(footer.convert(footer.bounds, to: root)))
        let button = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
        XCTAssertEqual(footer.convert(footer.bounds, to: root).midY, button.convert(button.bounds, to: root).midY, accuracy: 2)
    }

    func testSimpleValidationErrorStaysCompact() throws {
        let controller = szMakeErrorDialogController(for: CompressDialogValidationError(message: "V1"))
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        XCTAssertNil(findScrollView(in: root))
        XCTAssertNil(findView(withIdentifier: "detailsWell.value.0", in: root))
        XCTAssertNil(findView(withIdentifier: "errorDialog.subtitlePath", in: root))
        XCTAssertNotNil(findView(withIdentifier: "modal.title", in: root))
    }

    func testFormModalDialogAndCapacityBarExposeStructuredPrimitives() throws {
        let subtitle = NSTextField(labelWithString: "/tmp/archive")
        let details = SZDetailsWellView(rows: [
            SZDetailRow(label: "Archive:", value: "bundle.7z", monospaced: true),
        ], maxWidth: 420)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 80))
        accessory.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            accessory.widthAnchor.constraint(equalToConstant: 420),
            accessory.heightAnchor.constraint(equalToConstant: 80),
        ])
        let footer = NSButton(title: "Advanced Options…", target: nil, action: nil)

        let controller = SZModalDialogController(
            style: .form,
            title: "Add to Archive",
            message: nil,
            subtitleView: subtitle,
            detailsView: details,
            actions: [
                SZDialogAction(title: "Cancel", roles: .cancel),
                SZDialogAction(title: "Compress", roles: .default),
            ],
            accessoryView: accessory,
            footerAccessoryView: footer,
            preferredFirstResponder: nil,
        )
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let rootView = try XCTUnwrap(window.contentView)

        XCTAssertTrue(subtitle.isDescendant(of: rootView))
        XCTAssertTrue(details.isDescendant(of: rootView))
        XCTAssertTrue(footer.isDescendant(of: rootView))
        XCTAssertTrue(containsFooterSeparatorBox(in: rootView))

        let compressButton = try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: rootView))
        XCTAssertTrue(compressButton.isEnabled)
        controller.setButtonEnabled(false, at: 1)
        XCTAssertFalse(compressButton.isEnabled)

        let capacityBar = SZCapacityBarView(frame: .zero)
        capacityBar.configure(withUsedBytes: 2 << 30, limitBytes: 8 << 30, totalBytes: 16 << 30)
        XCTAssertEqual(capacityBar.usedFraction, 0.125, accuracy: 0.001)
        XCTAssertEqual(capacityBar.limitFraction, 0.5, accuracy: 0.001)
        XCTAssertFalse(capacityBar.isExceedingLimit)
        XCTAssertFalse(capacityBar.isInsufficientCapacity)

        capacityBar.configure(withUsedBytes: 12 << 30, limitBytes: 8 << 30, totalBytes: 16 << 30)
        XCTAssertTrue(capacityBar.isExceedingLimit)
        XCTAssertFalse(capacityBar.isInsufficientCapacity)

        capacityBar.configure(withUsedBytes: 20 << 30, limitBytes: 8 << 30, totalBytes: 16 << 30)
        XCTAssertTrue(capacityBar.isExceedingLimit)
        XCTAssertTrue(capacityBar.isInsufficientCapacity)

        capacityBar.configure(withUsedBytes: 1000, limitBytes: 2000, totalBytes: 10000)
        capacityBar.configure(withUsedBytes: 1001, limitBytes: 2001, totalBytes: 10000)
        XCTAssertEqual(capacityBar.usedFraction, 0.1001)
        XCTAssertEqual(capacityBar.limitFraction, 0.2001)
    }

    func testPasswordStyleAndSplitActionOrderingPreserveButtonTagsAndKeyboardRoles() throws {
        let controller = SZModalDialogController(
            style: .password,
            title: "Confirm File Replace",
            message: "Destination already contains a file with the same name.",
            subtitleView: nil,
            detailsView: nil,
            actions: [
                SZDialogAction(title: "Yes", roles: .default, order: 4),
                SZDialogAction(title: "Yes to All", roles: [], order: 3),
                SZDialogAction(title: "No", roles: [], order: 2),
                SZDialogAction(title: "No to All", roles: [], order: 1),
                SZDialogAction(title: "Auto Rename", roles: [], placement: .leading),
                SZDialogAction(title: "Cancel", roles: .cancel, order: 0),
            ],
            accessoryView: nil,
            footerAccessoryView: nil,
            preferredFirstResponder: nil,
        )
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let rootView = try XCTUnwrap(window.contentView)
        rootView.layoutSubtreeIfNeeded()

        let yesButton = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: rootView))
        let autoRenameButton = try XCTUnwrap(findButton(withIdentifier: "modal.button.4", in: rootView))
        let cancelButton = try XCTUnwrap(findButton(withIdentifier: "modal.button.5", in: rootView))

        XCTAssertTrue(window.defaultButtonCell === yesButton.cell)

        let autoRenameX = autoRenameButton.convert(autoRenameButton.bounds, to: rootView).minX
        let cancelX = cancelButton.convert(cancelButton.bounds, to: rootView).minX
        let yesX = yesButton.convert(yesButton.bounds, to: rootView).minX
        XCTAssertLessThan(autoRenameX, cancelX)
        XCTAssertLessThan(cancelX, yesX)

        var selectedIndices: [Int] = []
        controller.shouldFinishHandler = { index in
            selectedIndices.append(index)
            return false
        }
        XCTAssertTrue(try window.performKeyEquivalent(with: keyEvent("\r", code: 36, in: window)))
        XCTAssertTrue(try window.performKeyEquivalent(with: keyEvent("\u{1b}", code: 53, modifiers: .capsLock, in: window)))
        XCTAssertTrue(try window.performKeyEquivalent(with: keyEvent(".", code: 47, modifiers: .command, in: window)))
        window.cancelOperation(nil)
        XCTAssertEqual(selectedIndices, [0, 5, 5, 5])
    }

    private func keyEvent(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       characters: characters, charactersIgnoringModifiers: characters,
                                       isARepeat: false, keyCode: code))
    }

    func testPermanentDeleteUsesCancelAsDefaultAndPreservesExplicitConfirmResult() throws {
        let parent = makeSheetParent()
        defer { parent.close() }
        for destructive in [true, false] {
            var result: Bool?
            szBeginConfirmation(on: parent, title: "Delete", message: "Delete the selection?",
                                confirmTitle: "Delete", isDestructive: destructive) { result = $0 }
            let sheet = try XCTUnwrap(parent.attachedSheet)
            let root = try XCTUnwrap(sheet.contentView)
            let cancel = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
            let confirm = try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: root))
            defer { (sheet.windowController as? SZModalDialogController)?.cancelModalPresentation() }
            XCTAssertFalse(cancel.hasDestructiveAction)
            XCTAssertEqual(confirm.hasDestructiveAction, destructive)
            let defaultButton = try XCTUnwrap(sheet.defaultButtonCell?.controlView as? NSButton)
            XCTAssertTrue(defaultButton === (destructive ? cancel : confirm))
            defaultButton.performClick(nil)
            XCTAssertEqual(result, !destructive)
            XCTAssertNil(parent.attachedSheet)
        }
        var confirmed = false
        szBeginConfirmation(on: parent, title: "Delete", message: "Delete the selection?", confirmTitle: "Delete",
                            isDestructive: true) { confirmed = $0 }
        let root = try XCTUnwrap(parent.attachedSheet?.contentView)
        try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: root)).performClick(nil)
        XCTAssertTrue(confirmed)
    }

    func testTemporaryFileSortKeepsTheLatestSelectionAndPartialDeleteReloadsRemainingFiles() async throws {
        let directory = try makeTemporaryDirectory(named: "temp-files-window").resolvingSymlinksInPath()
        let other = try makeTemporaryDirectory(named: "outside-temp-files-window")
        let link = directory.appending(component: "outside")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        XCTAssertFalse(FileManagerTemporaryDirectorySupport.isInsideRoot(link, root: directory))
        let files = ["7zE00000001", "7zE00000002", "7zE00000003"].map { directory.appending(component: $0) }
        let unmanaged = directory.appending(component: "unmanaged.txt")
        for url in files + [unmanaged] { try Data(url.lastPathComponent.utf8).write(to: url) }
        let controller = DeleteTemporaryFilesWindowController(fileManager: TemporaryFilesFixtureManager(directory: directory))
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        let table = try XCTUnwrap(findView(withIdentifier: "deleteTempFiles.tableView", in: root) as? NSTableView)
        let delete = try XCTUnwrap(findButton(withIdentifier: "deleteTempFiles.deleteButton", in: root))
        func name(at row: Int) -> String? {
            guard (0 ..< table.numberOfRows).contains(row) else { return nil }
            let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
            return cell?.textField?.stringValue
        }

        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        controller.showWindow(nil)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "numberOfRows == 3"), object: table)
        await fulfillment(of: [loaded], timeout: 3)
        XCTAssertEqual((0 ..< table.numberOfRows).compactMap(name), files.map(\.lastPathComponent))
        table.selectRowIndexes([0], byExtendingSelection: false)
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: false)]
        // Change selection before the worker can publish to the main actor.
        table.selectRowIndexes([2], byExtendingSelection: false)
        let sorted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selectedRow == 0"), object: table)
        await fulfillment(of: [sorted], timeout: 3)
        XCTAssertEqual(name(at: table.selectedRow), files[2].lastPathComponent)
        XCTAssertEqual(table.selectedRowIndexes, [0])

        let path = try XCTUnwrap(findView(withIdentifier: "deleteTempFiles.pathField", in: root) as? NSTextField)
        guard path.stringValue == directory.path,
              (0 ..< table.numberOfRows).compactMap(name) == files.reversed().map(\.lastPathComponent)
        else { return XCTFail("Only confirm deletion in the isolated fixture") }
        table.selectAll(nil)
        delete.performClick(nil)
        let sheet = try XCTUnwrap(window.attachedSheet)
        let confirmation = try XCTUnwrap(sheet.windowController as? SZModalDialogController)
        let cancel = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: XCTUnwrap(sheet.contentView)))
        XCTAssertTrue(sheet.defaultButtonCell?.controlView === cancel)
        // The second selected item disappears before the user confirms the ordered batch.
        try FileManager.default.removeItem(at: files[1])
        confirmation.finish(withButtonIndex: 1)
        let failed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "attachedSheet != nil"), object: window)
        let reloaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "numberOfRows == 1"), object: table)
        await fulfillment(of: [failed, reloaded], timeout: 3)
        let error = try XCTUnwrap(window.attachedSheet?.windowController as? SZModalDialogController)
        let errorView = try XCTUnwrap(error.window?.contentView)
        let failedPath = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: errorView) as? NSTextField)
        XCTAssertEqual(failedPath.stringValue, files[1].path)
        error.finish(withButtonIndex: 0)
        XCTAssertEqual(name(at: 0), files[0].lastPathComponent)
        XCTAssertEqual(table.selectedRowIndexes, [0])
        XCTAssertTrue(delete.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[2].path))
        XCTAssertEqual(try Data(contentsOf: files[0]), Data(files[0].lastPathComponent.utf8))
        XCTAssertEqual(try Data(contentsOf: unmanaged), Data(unmanaged.lastPathComponent.utf8))
    }

    func testSheetRejectsReentrantFinishAndCompletesOnceWithFirstAcceptedAction() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: .titled, backing: .buffered, defer: false)
        parent.isRestorable = false
        parent.isReleasedWhenClosed = false
        parent.makeKeyAndOrderFront(nil)
        defer { parent.close() }
        let controller = SZModalDialogController(style: .form, title: "archive.7z", actions: [
            SZDialogAction(title: "A", roles: .default),
            SZDialogAction(title: "B", roles: .cancel),
        ])
        let window = try XCTUnwrap(controller.window)
        var validated: [Int] = []
        controller.shouldFinishHandler = { [weak controller] index in
            validated.append(index)
            if index == 0 { controller?.finish(withButtonIndex: 1) }
            return index == 0
        }
        let completed = expectation(description: "completion")
        completed.assertForOverFulfill = true
        controller.beginSheetModal(for: parent) { [weak controller] index in
            XCTAssertEqual(index, 0)
            controller?.finish(withButtonIndex: 1)
            completed.fulfill()
        }
        _ = try window.performKeyEquivalent(with: keyEvent("w", code: 13, modifiers: .command, in: window))
        XCTAssertTrue(validated.isEmpty)
        XCTAssertFalse(controller.windowShouldClose(window))
        XCTAssertTrue(parent.attachedSheet === window)
        controller.finish(withButtonIndex: 0)
        controller.finish(withButtonIndex: 1)
        wait(for: [completed], timeout: 3)
        XCTAssertEqual(validated, [1, 0])
    }

    func testValidationErrorAttachesToActiveFormWithoutDismissingIt() throws {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 360),
                              styleMask: .titled, backing: .buffered, defer: false)
        parent.isRestorable = false
        parent.isReleasedWhenClosed = false
        parent.makeKeyAndOrderFront(nil)
        defer { parent.close() }
        let path = String(repeating: "a\n", count: 32)
        let details = SZDetailsWellView(rows: [SZDetailRow(label: "K", value: path, monospaced: true)], maxWidth: 420)
        let controller = SZModalDialogController(style: .form, title: "archive.7z", detailsView: details, actions: [
            SZDialogAction(title: "A", roles: .default),
            SZDialogAction(title: "B", roles: .cancel),
        ])
        let form = try XCTUnwrap(controller.window)
        let completed = expectation(description: "cancel")
        controller.beginSheetModal(for: parent) { index in
            XCTAssertEqual(index, 1)
            completed.fulfill()
        }
        let detailsScroll = try XCTUnwrap(details.enclosingScrollView)
        XCTAssertEqual(detailsScroll.frame.height, 240, accuracy: 1.0)
        controller.shouldFinishHandler = { index in
            guard index == 0 else { return true }
            szPresentError(CocoaError(.fileNoSuchFile), for: form)
            return false
        }
        controller.finish(withButtonIndex: 0)
        let errorSheet = try XCTUnwrap(form.attachedSheet)
        XCTAssertTrue(parent.attachedSheet === form)
        form.endSheet(errorSheet)
        XCTAssertFalse(controller.windowShouldClose(form))
        wait(for: [completed], timeout: 3)
    }

    func testValidationErrorOnApplicationModalFormKeepsTheSameModalSession() throws {
        let controller = SZModalDialogController(style: .form, title: "archive.7z", actions: [
            SZDialogAction(title: "A", roles: [.default, .cancel]),
        ])
        let window = try XCTUnwrap(controller.window)
        let session = NSApp.beginModalSession(for: window)
        defer {
            NSApp.endModalSession(session)
            window.close()
        }
        XCTAssertEqual(NSApp.runModalSession(session), .continue)
        XCTAssertTrue(NSApp.modalWindow === window)
        szPresentError(CocoaError(.fileNoSuchFile), for: window)
        let validationSheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertTrue(validationSheet.sheetParent === window)
        XCTAssertTrue(NSApp.modalWindow === window)
        window.endSheet(validationSheet)
        XCTAssertEqual(NSApp.runModalSession(session), .continue)
    }

    func testStandalonePreferenceRunsPromptAndNestedErrorModally() throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        SZSettings.preferStandaloneDialogWindows = true
        defer { SZSettings.preferStandaloneDialogWindows = false }
        let parent = makeSheetParent()
        defer { parent.close() }
        let prompt = makePrompt()
        let window = try XCTUnwrap(prompt.window)
        var sawError = false
        szAfterModalEvent {
            defer { prompt.cancelModalPresentation() }
            XCTAssertTrue(NSApp.modalWindow === window)
            XCTAssertNil(window.sheetParent)
            XCTAssertNil(parent.attachedSheet)
            szAfterModalEvent {
                guard let error = NSApp.modalWindow, error !== window else {
                    return XCTFail("Expected a nested modal error")
                }
                sawError = true
                XCTAssertNil(window.attachedSheet)
                XCTAssertNil(error.sheetParent)
                error.cancelOperation(nil)
            }
            szPresentError(CocoaError(.fileReadNoPermission), for: window)
            XCTAssertTrue(sawError)
            XCTAssertTrue(NSApp.modalWindow === window)
            prompt.finish(withButtonIndex: 1)
        }
        var results: [Int] = []
        prompt.szBeginSheetOrRunModal(for: parent) { results.append($0) }
        XCTAssertEqual(results, [1])
        XCTAssertNil(parent.attachedSheet)
        XCTAssertNil(NSApp.modalWindow)
    }

    func testSavePanelUsesSheetByDefaultAndRunModalWhenStandaloneIsPreferred() {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        let parent = makeSheetParent()
        defer { parent.close() }
        let panel = RecordingSavePanel()
        let completion = expectation(description: "Deferred sheet result")
        var result: NSApplication.ModalResponse?
        panel.szBeginSheetOrRunModal(for: parent) { response in
            result = response
            completion.fulfill()
        }
        XCTAssertTrue(panel.sheetHost === parent)
        XCTAssertNil(result)
        wait(for: [completion], timeout: 2)
        XCTAssertEqual(result, .cancel)

        SZSettings.preferStandaloneDialogWindows = true
        defer { SZSettings.preferStandaloneDialogWindows = false }
        panel.sheetHost = nil
        result = nil
        panel.szBeginSheetOrRunModal(for: parent) { result = $0 }
        XCTAssertEqual(result, .OK)
        XCTAssertNil(panel.sheetHost)
        XCTAssertNil(parent.attachedSheet)
    }

    func testSheetCompletionRunsAfterDetachSoSubsequentErrorAttachesToParent() throws {
        let parent = makeSheetParent()
        defer { parent.close() }

        let prompt = makePrompt()
        let promptWindow = try XCTUnwrap(prompt.window)
        var completionSawDetachedParent = false
        prompt.beginSheetModal(for: parent) { _ in
            completionSawDetachedParent = (parent.attachedSheet == nil && !promptWindow.isVisible)
            szPresentError(CocoaError(.fileWriteFileExists), for: parent)
        }

        prompt.finish(withButtonIndex: 1)
        XCTAssertTrue(completionSawDetachedParent)
        let errorSheet = try XCTUnwrap(parent.attachedSheet)
        XCTAssertFalse(errorSheet === promptWindow)
        XCTAssertTrue(errorSheet.isVisible)
        XCTAssertTrue(errorSheet.sheetParent === parent)
        XCTAssertNil(promptWindow.attachedSheet)
        parent.endSheet(errorSheet)
    }

    func testDocumentMessagesQueueBehindAnUnrelatedSheetEvenDuringAnotherModalSession() throws {
        let document = makeSheetParent()
        let unrelated = makeSheetParent()
        let session = NSApp.beginModalSession(for: unrelated)
        defer {
            NSApp.endModalSession(session)
            unrelated.close()
            document.close()
        }
        XCTAssertEqual(NSApp.runModalSession(session), .continue)
        let form = makePrompt()
        let window = try XCTUnwrap(form.window)
        form.beginSheetModal(for: document) { _ in }
        szPresentMessage(title: "Background result", for: document)
        XCTAssertTrue(document.attachedSheet === window)
        XCTAssertNil(window.attachedSheet)
        XCTAssertNil(unrelated.attachedSheet)
        XCTAssertEqual(document.sheets.count, 2)

        form.shouldFinishHandler = { _ in
            szPresentError(CocoaError(.fileWriteFileExists), for: document)
            return false
        }
        form.finish(withButtonIndex: 1)
        XCTAssertNotNil(window.attachedSheet)
        form.cancelModalPresentation()
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(document.sheets.count, 1)
        XCTAssertFalse(document.sheets.contains(window))
        XCTAssertNil(unrelated.attachedSheet)
    }

    func testExternalSheetDismissalUnwindsChildrenAndDeliversCancellationOnce() throws {
        for action in ["close", "orderOut", "endSheet", "closeParent"] {
            let parent = makeSheetParent()
            defer { parent.close() }
            let form = makePrompt()
            let formWindow = try XCTUnwrap(form.window)
            let child = makePrompt()
            let childWindow = try XCTUnwrap(child.window)
            var results: [String] = []
            let done = expectation(description: action)
            done.assertForOverFulfill = true
            form.didCloseHandler = { results.append("didClose") }
            form.beginSheetModal(for: parent) { index in
                XCTAssertNil(parent.attachedSheet)
                XCTAssertFalse(formWindow.isVisible)
                results.append("form \(index)")
                done.fulfill()
            }
            child.beginSheetModal(for: formWindow) { index in
                XCTAssertNil(formWindow.attachedSheet)
                XCTAssertFalse(childWindow.isVisible)
                results.append("child \(index)")
            }
            form.shouldFinishHandler = { _ in false }
            switch action {
            case "close": formWindow.close()
            case "orderOut": formWindow.orderOut(nil)
            case "endSheet": parent.endSheet(formWindow)
            default: parent.close()
            }
            wait(for: [done], timeout: 2)
            form.cancelModalPresentation()
            XCTAssertEqual(results, ["child 0", "didClose", "form 0"], action)
        }
    }

    func testExclusiveRenameFallbackPreservesNativeDestinationConflictsAndRelativePaths() throws {
        let directory = try makeTemporaryDirectory(named: "rename-fallback")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("sub"), withIntermediateDirectories: false)
        let existing = directory.appendingPathComponent("sub/existing.txt")
        try Data("original".utf8).write(to: existing)
        for code in [EXDEV, ENOTSUP] {
            let source = directory.appendingPathComponent("source-\(code).txt")
            let destination = directory.appendingPathComponent("sub/item-\(code).txt")
            try Data("content".utf8).write(to: source)
            let engine = FileSystemTransferEngine(renameItem: { _, _ in code })
            XCTAssertThrowsError(try engine.renameWithoutReplacing(from: source, to: existing)) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
                XCTAssertEqual((error as NSError).userInfo[NSFilePathErrorKey] as? String, existing.path)
                XCTAssertEqual((error as NSError).userInfo[NSURLErrorKey] as? URL, existing)
            }
            try engine.renameWithoutReplacing(from: source, to: destination)
            XCTAssertEqual(try Data(contentsOf: destination), Data("content".utf8))
        }
        XCTAssertEqual(try Data(contentsOf: existing), Data("original".utf8))
    }

    func testTextInputCommitFailurePresentsChildErrorWithoutLosingTypedInput() throws {
        let tempDir = try makeTemporaryDirectory(named: "rename-prompt")
        let sourceURL = tempDir.appending(path: "source.txt", directoryHint: .notDirectory)
        let existingURL = tempDir.appending(path: "existing name.txt", directoryHint: .notDirectory)
        try Data("source".utf8).write(to: sourceURL)
        try Data("existing".utf8).write(to: existingURL)

        let parent = makeSheetParent()
        defer { parent.close() }

        var commitAttempts = 0
        var completedValues: [String?] = []
        szBeginTextInput(on: parent,
                         title: "Rename",
                         initialValue: "source.txt",
                         confirmTitle: "Rename",
                         requiresModification: true,
                         selectStemOnly: true,
                         onCommit: { candidate in
                             commitAttempts += 1
                             try FileSystemTransferEngine().renameWithoutReplacing(from: sourceURL, to: tempDir.appendingPathComponent(candidate))
                         }) { committed in
            completedValues.append(committed)
        }

        let renameSheet = try XCTUnwrap(parent.attachedSheet)
        let renameController = try XCTUnwrap(renameSheet.windowController as? SZModalDialogController)
        let root = try XCTUnwrap(renameSheet.contentView)
        let field = try XCTUnwrap(findView(withIdentifier: "textInputPrompt.field", in: root) as? NSTextField)
        let editor = try XCTUnwrap(field.currentEditor())
        editor.string = "existing name.txt"
        field.stringValue = "existing name.txt"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))

        renameController.finish(withButtonIndex: 1)
        XCTAssertEqual(commitAttempts, 1)
        XCTAssertTrue(parent.attachedSheet === renameSheet, "Rename sheet must remain open on commit error")
        XCTAssertTrue(renameSheet.isVisible)
        let errorSheet = try XCTUnwrap(renameSheet.attachedSheet, "Error sheet must attach to the open Rename sheet")
        XCTAssertTrue(errorSheet.isVisible)
        XCTAssertTrue(completedValues.isEmpty)
        let errorView = try XCTUnwrap(errorSheet.contentView)
        let path = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: errorView) as? NSTextField)
        XCTAssertEqual(path.stringValue, existingURL.path)
        let title = try XCTUnwrap(findView(withIdentifier: "modal.title", in: errorView) as? NSTextField)
        XCTAssertTrue(title.stringValue.contains(existingURL.lastPathComponent))
        let text = collectTextFields(in: errorView).map(\.stringValue)
        let conflict = CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: existingURL.path, NSURLErrorKey: existingURL])
        let reason = try XCTUnwrap((conflict as NSError).localizedFailureReason)
        XCTAssertTrue(text.contains { $0.contains(reason) })
        XCTAssertFalse(text.contains { $0.contains(sourceURL.lastPathComponent) })

        let errorController = try XCTUnwrap(errorSheet.windowController as? SZModalDialogController)
        errorController.finish(withButtonIndex: 0)
        XCTAssertNil(renameSheet.attachedSheet)
        XCTAssertEqual(field.stringValue, "existing name.txt", "Typed filename must remain intact for editing")

        editor.string = "renamed with space.txt"
        field.stringValue = "renamed with space.txt"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        renameController.finish(withButtonIndex: 1)

        XCTAssertEqual(commitAttempts, 2)
        XCTAssertEqual(completedValues, ["renamed with space.txt"])
        XCTAssertNil(parent.attachedSheet)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("renamed with space.txt").path))
    }

    func testCreatePromptsRespectNavigationGenerationAndNativePathSemantics() throws {
        try skipIfAffectedByIsolatedDeinitTaskLocalRuntimeBug()
        let original = try makeTemporaryDirectory(named: "create-original")
        let other = try makeTemporaryDirectory(named: "create-other")
        let pane = FileManagerPaneController()
        let parent = makeSheetParent()
        parent.contentView = pane.view
        defer { parent.close() }
        XCTAssertTrue(pane.loadDirectory(original))

        func submit(_ name: String) throws {
            let prompt = try XCTUnwrap(parent.attachedSheet)
            let root = try XCTUnwrap(prompt.contentView)
            let field = try XCTUnwrap(findView(withIdentifier: "textInputPrompt.field", in: root) as? NSTextField)
            field.stringValue = name
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            let controller = try XCTUnwrap(prompt.windowController as? SZModalDialogController)
            controller.finish(withButtonIndex: 1)
            XCTAssertNil(parent.attachedSheet)
        }

        FileManagerPaneMutationCommandSupport.beginCreateFile(in: pane, on: parent)
        XCTAssertTrue(pane.loadDirectory(other))
        XCTAssertTrue(pane.loadDirectory(original))
        try submit("stale.txt")
        for directory in [original, other] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("stale.txt").path))
        }

        FileManagerPaneMutationCommandSupport.beginCreateFolder(in: pane, on: parent)
        try submit("nested")
        FileManagerPaneMutationCommandSupport.beginCreateFile(in: pane, on: parent)
        try submit("nested/item.txt")
        XCTAssertEqual(try Data(contentsOf: original.appendingPathComponent("nested/item.txt")), Data())
    }

    func testFiveFileDeleteScrollsItsLongPreviewWithoutMovingTheButtons() throws {
        try skipIfAffectedByIsolatedDeinitTaskLocalRuntimeBug()
        let folder = try makeTemporaryDirectory(named: "delete-preview")
        let names = ["a.txt"] + (1 ... 4).map { "item-\($0)-" + String(repeating: "x", count: 235) + ".txt" }
        for name in names { try Data(name.utf8).write(to: folder.appending(component: name)) }
        let pane = FileManagerPaneController()
        let parent = makeSheetParent()
        defer { parent.close() }
        parent.contentView = pane.view
        XCTAssertTrue(pane.loadDirectory(folder))
        pane.selectAllItems()
        XCTAssertEqual(pane.selectedFileSystemItems().map(\.name).sorted(), names)
        pane.deleteSelection()
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let root = try XCTUnwrap(sheet.contentView)
        root.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(findView(withIdentifier: "modal.details", in: root) as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let value = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: document) as? NSTextField)
        for name in names { XCTAssertTrue(value.stringValue.contains(name)) }
        let cancel = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
        let remove = try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: root))
        let controls = [cancel, remove]
        let frames = controls.map { $0.convert($0.bounds, to: root) }
        let preview = scroll.convert(scroll.bounds, to: root)
        XCTAssertEqual(preview.height, 240, accuracy: 1)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentSize.height)
        for (button, frame) in zip(controls, frames) {
            XCTAssertTrue(button.isEnabled)
            XCTAssertFalse(button.isDescendant(of: scroll))
            XCTAssertFalse(preview.intersects(frame))
        }
        let end = NSRect(x: 0, y: document.isFlipped ? document.bounds.maxY - 1 : 0, width: 1, height: 1)
        let before = document.visibleRect
        document.scrollToVisible(end)
        root.layoutSubtreeIfNeeded()
        XCTAssertNotEqual(document.visibleRect, before)
        XCTAssertTrue(document.visibleRect.intersects(end))
        XCTAssertEqual(controls.map { $0.convert($0.bounds, to: root) }, frames)
        cancel.performClick(nil)
        XCTAssertNil(parent.attachedSheet)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), names)
        for name in names { XCTAssertEqual(try Data(contentsOf: folder.appending(component: name)), Data(name.utf8)) }
    }

    private func makeSheetParent() -> NSWindow {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
                              styleMask: .titled, backing: .buffered, defer: false)
        parent.isRestorable = false
        parent.isReleasedWhenClosed = false
        parent.makeKeyAndOrderFront(nil)
        return parent
    }

    private func makePrompt() -> SZModalDialogController {
        SZModalDialogController(style: .prompt, title: "Prompt", actions: [
            SZDialogAction(title: "Cancel", roles: .cancel),
            SZDialogAction(title: "OK", roles: .default),
        ])
    }

    func testExternalParentCloseAndTaskCancellationCompleteModalResultOnce() async {
        for closeParent in [true, false] {
            let parent = makeSheetParent()
            defer { parent.close() }
            weak var weakController: SZModalDialogController?
            var closeCount = 0
            do {
                let controller = makePrompt()
                controller.didCloseHandler = { closeCount += 1 }
                weakController = controller
                let resultTask = Task { @MainActor in
                    await controller.modalResult(for: parent)
                }
                let attached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "attachedSheet != nil"), object: parent)
                await fulfillment(of: [attached], timeout: 2)
                if closeParent {
                    parent.close()
                } else {
                    resultTask.cancel()
                }
                let result = await resultTask.value
                XCTAssertEqual(result, 0)
            }
            await Task.yield()
            XCTAssertEqual(closeCount, 1)
            XCTAssertNil(parent.attachedSheet)
            XCTAssertNil(weakController)
        }
    }

    func testSelectionDetailsReportsByteSizeOnlyForRegularFileSelections() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "selection-summary-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = root.appending(path: "alpha.bin", directoryHint: .notDirectory)
        let fileB = root.appending(path: "beta.bin", directoryHint: .notDirectory)
        let folder = root.appending(path: "nested", directoryHint: .isDirectory)
        let missing = root.appending(path: "missing.bin", directoryHint: .notDirectory)
        try Data(repeating: 0x41, count: 4096).write(to: fileA)
        try Data(repeating: 0x42, count: 8192).write(to: fileB)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let filesOnlyDetails = await Task.detached { DialogLayout.selectionDetails(for: [fileA, fileB]) }.value
        XCTAssertEqual(filesOnlyDetails?.fileCount, 2)
        XCTAssertEqual(filesOnlyDetails?.folderCount, 0)
        XCTAssertEqual(filesOnlyDetails?.totalFileBytes, 4096 + 8192)

        let mixedDetails = await Task.detached { DialogLayout.selectionDetails(for: [folder, fileA]) }.value
        XCTAssertEqual(mixedDetails?.fileCount, 1)
        XCTAssertEqual(mixedDetails?.folderCount, 1)
        XCTAssertNil(mixedDetails?.totalFileBytes)

        let unknownDetails = await Task.detached { DialogLayout.selectionDetails(for: [fileA, missing]) }.value
        XCTAssertNil(unknownDetails)
    }

    func testExistingAncestorDirectoryIncludesFileSystemRoot() {
        let directory = DialogLayout.existingAncestorDirectoryURL(for: "/new-archive.7z",
                                                                  relativeTo: FileManager.default.temporaryDirectory)
        XCTAssertEqual(directory.path, "/")
    }

    func testFilenameStemSelectionPreservesCompoundArchiveExtensionsAndDotfiles() {
        XCTAssertEqual(szFilenameStemSelectionRange(for: "backup-2026.tar.zst"), NSRange(location: 0, length: 11))
        XCTAssertEqual(szFilenameStemSelectionRange(for: "archive.tar.liz"), NSRange(location: 0, length: 7))
        XCTAssertEqual(szFilenameStemSelectionRange(for: "release.TAR.GZ"), NSRange(location: 0, length: 7))
        XCTAssertEqual(szFilenameStemSelectionRange(for: "report.final.pdf"), NSRange(location: 0, length: 12))
        XCTAssertEqual(szFilenameStemSelectionRange(for: ".gitignore"), NSRange(location: 0, length: 10))
        XCTAssertEqual(szFilenameStemSelectionRange(for: ".env.local"), NSRange(location: 0, length: 4))
        XCTAssertEqual(szFilenameStemSelectionRange(for: "Makefile"), NSRange(location: 0, length: 8))
        XCTAssertEqual(szFilenameStemSelectionRange(for: ""), NSRange(location: 0, length: 0))
    }

    func testRenameSheetActivatesEditorWithOnlyCompoundArchiveStemSelected() throws {
        let parent = makeSheetParent()
        defer { parent.close() }

        szBeginTextInput(on: parent,
                         title: "archive.tar.zst",
                         initialValue: "archive.tar.zst",
                         confirmTitle: SZL10n.string("common.ok"),
                         requiresModification: true,
                         selectStemOnly: true) { _ in }
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let root = try XCTUnwrap(sheet.contentView)
        let field = try XCTUnwrap(findView(withIdentifier: "textInputPrompt.field", in: root) as? NSTextField)
        let editor = try XCTUnwrap(field.currentEditor())
        XCTAssertTrue(sheet.firstResponder === editor)
        XCTAssertTrue(sheet.initialFirstResponder === field)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 7))

        // One-shot post-menu selectText(nil) keeps stem selection, while subsequent Select All works normally.
        field.selectText(nil)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 7))
        editor.selectAll(nil)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 15))
        editor.selectedRange = NSRange(location: 3, length: 0)
        field.selectText(nil)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 15))
    }

    func testLongRenameAndMarkedTextStayInTheLiveEditorUntilExplicitAcceptance() throws {
        let parent = makeSheetParent()
        defer { parent.close() }
        let stem = String(repeating: "語", count: 150)
        let name = stem + ".tar.liz"
        var result: String?
        szBeginTextInput(on: parent, title: "Rename", initialValue: name,
                         confirmTitle: "Rename", selectStemOnly: true) { result = $0 }
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let root = try XCTUnwrap(sheet.contentView)
        let field = try XCTUnwrap(findView(withIdentifier: "textInputPrompt.field", in: root) as? NSTextField)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: stem.utf16.count))
        XCTAssertFalse(try XCTUnwrap(field.cell).wraps)
        XCTAssertTrue(try XCTUnwrap(field.cell).isScrollable)
        XCTAssertLessThanOrEqual(editor.frame.height, field.frame.height)
        XCTAssertGreaterThan(editor.visibleRect.minX, 0)
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.selectedRange)
        let keys: [(String, UInt16, NSEvent.ModifierFlags)] = [("\u{1b}", 53, []), ("\r", 36, []), ("\u{3}", 76, .numericPad)]
        for (characters, code, modifiers) in keys {
            XCTAssertFalse(try sheet.performKeyEquivalent(with: keyEvent(characters, code: code, modifiers: modifiers, in: sheet)))
            XCTAssertTrue(parent.attachedSheet === sheet)
            XCTAssertTrue(editor.hasMarkedText())
        }
        XCTAssertNil(result)
        try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: root)).performClick(nil)
        XCTAssertEqual(result, "ni.tar.liz")
        XCTAssertNil(parent.attachedSheet)
        XCTAssertNil(field.currentEditor())
    }

    func testCommandPeriodCancelsMarkedInputWithoutCommittingIt() throws {
        let parent = makeSheetParent()
        defer { parent.close() }
        var values: [String?] = []
        szBeginTextInput(on: parent, title: "Create", initialValue: "entry", confirmTitle: "Create",
                         onCommit: { _ in XCTFail("Cancelled input must not be committed") }) { values.append($0) }
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let editor = try XCTUnwrap(sheet.firstResponder as? NSTextView)
        editor.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: editor.selectedRange)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertTrue(try sheet.performKeyEquivalent(with: keyEvent(".", code: 47, modifiers: .command, in: sheet)))
        XCTAssertNil(parent.attachedSheet)
        XCTAssertEqual(values, [nil])
    }

    func testPromptStyleAndCustomIconAdaptCleanlyWithoutFooterSeparator() throws {
        let field = NSTextField(string: "example.tar.zst")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 356).isActive = true

        let longTitle = String(repeating: "very_long_archive_segment_", count: 6) + ".tar.zst"
        let promptController = SZModalDialogController(
            style: .prompt,
            title: longTitle,
            message: "Enter a new item name:",
            actions: [
                SZDialogAction(title: "Cancel", roles: .cancel),
                SZDialogAction(title: "Rename", roles: .default),
            ],
            accessoryView: field,
            preferredFirstResponder: field,
        )
        let promptWindow = try XCTUnwrap(promptController.window)
        defer { promptWindow.close() }
        let promptRoot = try XCTUnwrap(promptWindow.contentView)
        promptRoot.layoutSubtreeIfNeeded()

        XCTAssertFalse(containsSeparatorBox(in: promptRoot))
        XCTAssertGreaterThanOrEqual(promptWindow.frame.width, 400)
        XCTAssertLessThanOrEqual(promptWindow.frame.width, 640)
        XCTAssertEqual(field.frame.width, promptWindow.frame.width - 44, accuracy: 1.0)

        let customIcon = NSImage(size: NSSize(width: 44, height: 44))
        let infoController = SZModalDialogController(
            style: .informational,
            title: "About ShichiZip",
            message: "Version 1.0",
            customIcon: customIcon,
            subtitleView: nil,
            detailsView: nil,
            actions: [
                SZDialogAction(title: "OK", roles: [.default, .cancel]),
            ],
            accessoryView: nil,
            footerAccessoryView: nil,
            preferredFirstResponder: nil,
        )
        let infoWindow = try XCTUnwrap(infoController.window)
        defer { infoWindow.close() }
        let infoRoot = try XCTUnwrap(infoWindow.contentView)
        infoRoot.layoutSubtreeIfNeeded()
        let iconView = try XCTUnwrap(findImageView(in: infoRoot))
        XCTAssertEqual(iconView.frame.width, 44, accuracy: 0.5)
        XCTAssertEqual(iconView.frame.height, 44, accuracy: 0.5)
    }

    func testIdleBenchmarkWindowPresentsInitialControlsWithoutStartingWork() throws {
        let controller = BenchmarkWindowController()
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isRestorable)
        let root = try XCTUnwrap(window.contentView)
        for name in ["dictionary", "threads", "passes"] {
            let popup = try XCTUnwrap(findView(withIdentifier: "benchmark.\(name)", in: root) as? NSPopUpButton)
            XCTAssertGreaterThan(popup.numberOfItems, 0)
            XCTAssertFalse(try XCTUnwrap(popup.titleOfSelectedItem).isEmpty)
            if name == "passes" { XCTAssertEqual(popup.titleOfSelectedItem, "1") }
        }
        let memory = try XCTUnwrap(findView(withIdentifier: "benchmark.memoryLabel", in: root) as? NSTextField)
        XCTAssertNotNil(memory.stringValue.range(of: #"^\d+ MB / \d+ MB$"#, options: .regularExpression))
        let elapsed = try XCTUnwrap(findView(withIdentifier: "benchmark.elapsedLabel", in: root) as? NSTextField)
        XCTAssertEqual(elapsed.stringValue, "0 s")
        XCTAssertTrue(try XCTUnwrap(findButton(withIdentifier: "benchmark.restartButton", in: root)).isEnabled)
        XCTAssertFalse(try XCTUnwrap(findButton(withIdentifier: "benchmark.stopButton", in: root)).isEnabled)
    }

    func testStandaloneAboutWindowClosesThroughItsCancelAction() throws {
        try checkStandaloneClose {
            szMakeAboutDialogController(metadata: AppBuildInfo.aboutMetadata(), licenseText: "License")
        }
    }

    func testPropertiesAndAboutUseNonModalWindowsWhenStandaloneIsPreferred() async throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        let parent = makeSheetParent()
        defer { parent.close() }
        let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        let rows = [SZDetailRow(label: "CRC-32", value: "E982ED18", monospaced: true)]
        szShowPropertiesDialog(title: "hashme.txt", rows: rows, copyText: "E982ED18", for: parent)
        let sheet = try XCTUnwrap(parent.attachedSheet)
        XCTAssertTrue(sheet.sheetParent === parent)
        XCTAssertNil(szAvailableDialogHost(parent))
        sheet.cancelOperation(nil)
        XCTAssertNil(parent.attachedSheet)

        SZSettings.preferStandaloneDialogWindows = true
        defer { SZSettings.preferStandaloneDialogWindows = false }
        for about in [false, true] {
            weak var controller: SZModalDialogController?
            parent.makeKeyAndOrderFront(nil)
            if about {
                delegate.showAbout(nil)
            } else {
                szShowPropertiesDialog(title: "hashme.txt", rows: rows, copyText: "E982ED18", for: parent)
            }
            let window = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.windowController is SZModalDialogController })
            controller = window.windowController as? SZModalDialogController
            XCTAssertNil(window.sheetParent)
            XCTAssertNil(parent.attachedSheet)
            XCTAssertNil(NSApp.modalWindow)
            checkStandaloneTitlebar(window)
            window.performClose(nil)
            XCTAssertFalse(window.isVisible)
            await Task.yield()
            XCTAssertNil(controller)
        }
    }

    func testParentlessInspectorReleasesAfterEveryClosePathAndCompletesOnce() async throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        for action in ["ok", "escape", "commandPeriod", "commandW", "performClose", "close", "orderOut"] {
            weak var retained: SZModalDialogController?
            var results: [Int] = []
            var closes = 0
            try autoreleasepool {
                let window = try autoreleasepool {
                    let dialog = szMakeAboutDialogController(metadata: AppBuildInfo.aboutMetadata(), licenseText: "License")
                    retained = dialog
                    dialog.didCloseHandler = { closes += 1 }
                    dialog.szBeginSheetOrOrderFront(for: nil) { results.append($0) }
                    return try XCTUnwrap(dialog.window)
                }
                XCTAssertNotNil(retained)
                XCTAssertTrue(window.isVisible)
                XCTAssertNil(window.sheetParent)
                XCTAssertNil(NSApp.modalWindow)
                switch action {
                case "ok": try XCTUnwrap(window.defaultButtonCell?.controlView as? NSButton).performClick(nil)
                case "escape": XCTAssertTrue(try window.performKeyEquivalent(with: keyEvent("\u{1b}", code: 53, in: window)))
                case "commandPeriod": XCTAssertTrue(try window.performKeyEquivalent(with: keyEvent(".", code: 47, modifiers: .command, in: window)))
                case "commandW": XCTAssertTrue(try window.performKeyEquivalent(with: keyEvent("w", code: 13, modifiers: .command, in: window)))
                case "performClose": window.performClose(nil)
                case "close": window.close()
                default: window.orderOut(nil)
                }
                XCTAssertFalse(window.isVisible, action)
                window.orderOut(nil)
            }
            await Task.yield()
            XCTAssertEqual(results, [0], action)
            XCTAssertEqual(closes, 1, action)
            XCTAssertNil(retained, action)
        }
    }

    func testPropertiesAndDetailsDialogsAdaptWidthAndHeightAccuratelyAcrossPayloads() throws {
        // 1. Short 1-row CRC-32 checksum table stays compact horizontally and vertically.
        let crcDialog = szMakePropertiesDialogController(
            title: "hashme.txt",
            subtitle: "/tmp/hashme.txt",
            icon: nil,
            rows: [SZDetailRow(label: "CRC-32", value: "E982ED18", monospaced: true)],
            copyText: "CRC-32: E982ED18",
        )
        let crcWindow = try XCTUnwrap(crcDialog.window)
        defer { crcWindow.close() }
        let crcRoot = try XCTUnwrap(crcWindow.contentView)
        crcRoot.layoutSubtreeIfNeeded()
        let crcValue = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: crcRoot) as? NSTextField)
        XCTAssertLessThanOrEqual(crcWindow.frame.width, 460)
        XCTAssertLessThanOrEqual(crcValue.frame.height, 22)

        // 2. 64-hex-char SHA-256 checksum expands width so the hash stays on a single unbroken line.
        let sha256Hex = String(repeating: "e3b0c442", count: 8)
        let sha256Dialog = szMakePropertiesDialogController(
            title: "release.tar.zst",
            subtitle: "/tmp/release.tar.zst",
            icon: nil,
            rows: [SZDetailRow(label: "SHA-256", value: sha256Hex, monospaced: true)],
            copyText: "SHA-256: \(sha256Hex)",
        )
        let sha256Window = try XCTUnwrap(sha256Dialog.window)
        defer { sha256Window.close() }
        let sha256Root = try XCTUnwrap(sha256Window.contentView)
        sha256Root.layoutSubtreeIfNeeded()
        let sha256Value = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: sha256Root) as? NSTextField)
        XCTAssertGreaterThan(sha256Window.frame.width, crcWindow.frame.width + 120)
        XCTAssertLessThanOrEqual(sha256Value.frame.height, 22)

        // 3. 128-hex-char SHA-512 hits the width ceiling and wraps cleanly onto multiple aligned lines.
        let sha512Hex = String(repeating: "cf83e135", count: 16)
        let sha512Dialog = szMakePropertiesDialogController(
            title: "release.tar.zst",
            subtitle: "/tmp/release.tar.zst",
            icon: nil,
            rows: [SZDetailRow(label: "SHA-512", value: sha512Hex, monospaced: true)],
            copyText: "SHA-512: \(sha512Hex)",
        )
        let sha512Window = try XCTUnwrap(sha512Dialog.window)
        defer { sha512Window.close() }
        let sha512Root = try XCTUnwrap(sha512Window.contentView)
        sha512Root.layoutSubtreeIfNeeded()
        let sha512Value = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: sha512Root) as? NSTextField)
        XCTAssertLessThanOrEqual(sha512Window.frame.width, 680)
        XCTAssertGreaterThan(sha512Value.frame.height, sha256Value.frame.height * 1.8)

        // 4. Multi-line About license scroll view preserves full 300pt viewport height.
        let licenseText = (1 ... 80)
            .map { "Line \($0): GNU LGPL license notice for bundled 7-Zip archive core." }
            .joined(separator: "\n")
        let aboutModal = szMakeAboutDialogController(
            metadata: AppBuildInfo.AboutMetadata(
                appName: "ShichiZip",
                version: "1.0",
                bundleIdentifier: "ee.dawn.ShichiZip",
                coreVersion: "7-Zip 26.00",
                copyright: "ShichiZip",
            ),
            licenseText: licenseText,
            detailsHeight: 300,
            customIcon: NSImage(size: NSSize(width: 44, height: 44)),
        )
        let aboutWindow = try XCTUnwrap(aboutModal.window)
        defer { aboutWindow.close() }
        let aboutRoot = try XCTUnwrap(aboutWindow.contentView)
        aboutRoot.layoutSubtreeIfNeeded()
        let scrollView = try XCTUnwrap(findScrollView(in: aboutRoot))
        let textView = try XCTUnwrap(scrollView.documentView as? NSTextView)
        XCTAssertEqual(scrollView.frame.height, 300, accuracy: 1.0)
        XCTAssertGreaterThan(textView.frame.height, 800)
        XCTAssertEqual(textView.frame.width, scrollView.contentSize.width, accuracy: 2.0)

        let oversizedAbout = szMakeAboutDialogController(metadata: AppBuildInfo.aboutMetadata(),
                                                         licenseText: licenseText, detailsHeight: 1200)
        let oversizedWindow = try XCTUnwrap(oversizedAbout.window)
        defer { oversizedWindow.close() }
        let oversizedRoot = try XCTUnwrap(oversizedWindow.contentView)
        let viewport = try XCTUnwrap(findScrollView(in: oversizedRoot))
        XCTAssertEqual(viewport.frame.height, 360, accuracy: 1.0)
        XCTAssertEqual((viewport.documentView as? NSTextView)?.string, licenseText)
    }

    func testManyPropertiesScrollWithoutHidingCopyOrClippingLastValue() throws {
        let rows = (0 ..< 40).map { index in
            SZDetailRow(label: index == 0 ? String(repeating: "W", count: 40) : "K\(index)",
                        value: "V\(index)", monospaced: true)
        }
        let controller = szMakePropertiesDialogController(title: "archive.7z", rows: rows, copyText: "V39", maxVisibleHeight: 200)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(findScrollView(in: root))
        let document = try XCTUnwrap(scroll.documentView)
        let key = try XCTUnwrap(findView(withIdentifier: "detailsWell.key.0", in: document))
        let first = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: document))
        let last = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.39", in: document) as? NSTextField)
        let copy = try XCTUnwrap(findButton(withIdentifier: "propertiesDialog.copy", in: root))
        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertEqual(scroll.frame.height, 200, accuracy: 1)
        XCTAssertGreaterThan(document.frame.height, scroll.contentSize.height)
        XCTAssertEqual(key.alignmentRect(forFrame: key.frame).width, 140, accuracy: 0.5)
        XCTAssertEqual(first.convert(first.bounds, to: document).minX, last.convert(last.bounds, to: document).minX, accuracy: 1)
        XCTAssertEqual(last.stringValue, rows.last?.value)
        XCTAssertTrue(last.isSelectable)
        last.scrollToVisible(last.bounds)
        XCTAssertFalse(last.visibleRect.isEmpty)
        XCTAssertFalse(copy.isDescendant(of: scroll))
        XCTAssertTrue(copy.target === copy)
        XCTAssertFalse(containsFooterSeparatorBox(in: root))
    }

    func testLongPasswordEntryScrollsWithoutMovingInputAndActionsOffscreen() throws {
        for path in [String(repeating: "a", count: 4000), String(repeating: "a\n", count: 100)] {
            let request = SZOperationPasswordRequest(title: "archive.7z", message: nil, archivePath: "/tmp/archive.7z",
                                                     entryPath: path, initialValue: nil, retryAfterFailure: false)
            let controller = szMakePasswordDialogController(for: request)
            let window = try XCTUnwrap(controller.window)
            defer { window.close() }
            let root = try XCTUnwrap(window.contentView)
            root.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(findScrollView(in: root))
            let document = try XCTUnwrap(scroll.documentView)
            let entry = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.1", in: document) as? NSTextField)
            XCTAssertEqual(scroll.frame.height, 240, accuracy: 1.0)
            XCTAssertGreaterThan(document.frame.height, scroll.contentSize.height)
            XCTAssertEqual(scroll.borderType, .noBorder)
            XCTAssertTrue(scroll.hasVerticalScroller)
            XCTAssertEqual(entry.stringValue, path)
            XCTAssertTrue(entry.isSelectable)
            for id in ["passwordPrompt.password", "passwordPrompt.showPassword", "modal.button.0", "modal.button.1"] {
                let control = try XCTUnwrap(findView(withIdentifier: id, in: root))
                XCTAssertFalse(control.isDescendant(of: scroll))
                XCTAssertTrue(root.bounds.contains(control.convert(control.bounds, to: root)))
            }
        }
    }

    func testFileComparisonScrollsOnlyTheTwoLongSelectablePaths() throws {
        let path = String(repeating: "a/", count: 2000)
        let request = SZOperationChoiceRequest(style: .warning, title: "archive.7z", message: nil,
                                               buttonTitles: ["A", "B", "C", "D", "E", "F"],
                                               defaultButtonIndex: 0, cancelButtonIndex: 5,
                                               existingItem: SZFileComparisonItem(path: path, sizeText: nil, modifiedText: nil),
                                               replacementItem: SZFileComparisonItem(path: path, sizeText: nil, modifiedText: nil))
        let controller = szMakeChoiceDialogController(for: request)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(findScrollView(in: root))
        let paths = collectTextFields(in: scroll).filter { $0.stringValue == path }
        XCTAssertEqual(paths.count, 2)
        XCTAssertTrue(paths.allSatisfy(\.isSelectable))
        XCTAssertEqual(scroll.frame.height, 240, accuracy: 1.0)
        let confirm = try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: root))
        XCTAssertFalse(confirm.isDescendant(of: scroll))
        XCTAssertTrue(root.bounds.contains(confirm.convert(confirm.bounds, to: root)))
    }

    func testMemoryLimitUsesRawBytesAndCommitsOnlyValidEdits() throws {
        XCTAssertEqual(szRoundUpByteCountToGB(0), 1)
        XCTAssertEqual(szRoundUpByteCountToGB(1 << 30), 1)
        XCTAssertEqual(szRoundUpByteCountToGB((1 << 30) + 1), 2)
        XCTAssertEqual(szRoundUpByteCountToGB(.max), .max)
        let view = MemoryLimitAccessoryView(requiredBytes: (4 << 30) + 2, currentLimitBytes: 2 << 30,
                                            archivePath: nil, filePath: nil, showRemember: true,
                                            physicalMemoryBytes: (4 << 30) + 1)
        XCTAssertTrue(view.installedRAMIsInsufficient)
        XCTAssertTrue(view.skipArchive)
        let controller = SZModalDialogController(style: .critical, title: "archive.7z", detailsView: view.telemetryWell,
                                                 actions: [SZDialogAction(title: "A", roles: [.cancel, .default])],
                                                 accessoryView: view)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let save = try XCTUnwrap(findButton(withIdentifier: "memoryLimit.saveLimit", in: view))
        let field = try XCTUnwrap(findView(withIdentifier: "memoryLimit.limitField", in: view) as? NSTextField)
        save.performClick(nil)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.string = "16385"
        XCTAssertFalse(view.commitLimit())
        XCTAssertEqual(view.limitGB, 2)
        editor.string = "16384"
        XCTAssertTrue(view.commitLimit())
        XCTAssertEqual(view.limitGB, 16384)
    }

    func testPasswordDialogRendersStructuredArchiveAndEntryDetailsWithoutConcatenatedMessage() throws {
        let initialRequest = SZOperationPasswordRequest(
            title: "Enter password",
            message: nil,
            archivePath: "/tmp/encrypted-bundle.zip",
            entryPath: "docs/confidential.pdf",
            initialValue: nil,
            retryAfterFailure: false,
        )
        let initialController = szMakePasswordDialogController(for: initialRequest)
        let initialWindow = try XCTUnwrap(initialController.window)
        defer { initialWindow.close() }
        let initialRoot = try XCTUnwrap(initialWindow.contentView)
        initialRoot.layoutSubtreeIfNeeded()

        let retryRequest = SZOperationPasswordRequest(
            title: "Enter password",
            message: nil,
            archivePath: "/tmp/encrypted-bundle.zip",
            entryPath: "docs/confidential.pdf",
            initialValue: nil,
            retryAfterFailure: true,
        )
        let controller = szMakePasswordDialogController(for: retryRequest)
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let rootView = try XCTUnwrap(window.contentView)
        rootView.layoutSubtreeIfNeeded()

        let archiveValue = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.0", in: rootView) as? NSTextField)
        let entryValue = try XCTUnwrap(findView(withIdentifier: "detailsWell.value.1", in: rootView) as? NSTextField)
        let passwordField = try XCTUnwrap(findView(withIdentifier: "passwordPrompt.password", in: rootView))
        let showPassword = try XCTUnwrap(findView(withIdentifier: "passwordPrompt.showPassword", in: rootView))
        let errorBadge = try XCTUnwrap(findView(withIdentifier: "passwordPrompt.error", in: rootView))

        XCTAssertEqual(archiveValue.stringValue, "/tmp/encrypted-bundle.zip")
        XCTAssertEqual(entryValue.stringValue, "docs/confidential.pdf")
        XCTAssertNil(findView(withIdentifier: "modal.message", in: rootView))
        XCTAssertNil(findScrollView(in: rootView))

        // Wrong-password badge sits right-aligned on the same row as "Show password", keeping height invariant.
        XCTAssertEqual(window.frame.height, initialWindow.frame.height, accuracy: 0.5)
        let showRect = showPassword.convert(showPassword.bounds, to: rootView)
        let errorRect = errorBadge.convert(errorBadge.bounds, to: rootView)
        let fieldRect = passwordField.convert(passwordField.bounds, to: rootView)
        XCTAssertGreaterThan(errorRect.minX, showRect.maxX)
        XCTAssertEqual(errorRect.maxX, fieldRect.maxX, accuracy: 1.5)
        XCTAssertEqual(errorRect.midY, showRect.midY, accuracy: 2.0)
    }

    func testOperationSourceWellAlignsSummaryGridAndIndentedSingleLineItemTree() throws {
        let longName = String(repeating: "very-long-archive-member-name-", count: 6) + ".tar.zst"
        let sourceInfo = FileManagerOperationSourceInfo(
            summaryRows: [
                FileManagerCopyDialogSummaryRow(label: "Folders", value: "2  (0 bytes)"),
                FileManagerCopyDialogSummaryRow(label: "Files", value: "6  (42 KB)"),
            ],
            location: "/tmp/fixtures/bundle.7z/docs",
            isArchiveLocation: true,
            previewItems: ["guides/", longName],
            totalItemCount: 8,
        )
        let well = DialogLayout.makeOperationSourceWell(sourceInfo, minWidth: 440)
        let controller = SZModalDialogController(
            style: .form,
            title: "Copy",
            message: nil,
            subtitleView: nil,
            detailsView: well,
            actions: [
                SZDialogAction(title: "Cancel", roles: .cancel),
                SZDialogAction(title: "Copy", roles: .default),
            ],
            accessoryView: nil,
            footerAccessoryView: nil,
            preferredFirstResponder: nil,
        )
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let rootView = try XCTUnwrap(window.contentView)
        rootView.layoutSubtreeIfNeeded()

        let summaryVal0 = try XCTUnwrap(findView(withIdentifier: "sourceInfo.summary.value.0", in: rootView) as? NSTextField)
        let summaryVal1 = try XCTUnwrap(findView(withIdentifier: "sourceInfo.summary.value.1", in: rootView) as? NSTextField)
        let locationLabel = try XCTUnwrap(findView(withIdentifier: "sourceInfo.location", in: rootView) as? NSTextField)
        let firstItemLabel = try XCTUnwrap(findView(withIdentifier: "sourceInfo.item.0", in: rootView) as? NSTextField)
        let longItemLabel = try XCTUnwrap(findView(withIdentifier: "sourceInfo.item.1", in: rootView) as? NSTextField)
        let moreLabel = try XCTUnwrap(findView(withIdentifier: "sourceInfo.more", in: rootView) as? NSTextField)

        XCTAssertEqual(summaryVal0.stringValue, "2  (0 bytes)")
        XCTAssertEqual(summaryVal1.stringValue, "6  (42 KB)")
        XCTAssertEqual(firstItemLabel.stringValue, "guides/")
        XCTAssertEqual(moreLabel.stringValue, "…")

        // Indented preview items align directly beneath the location text, and long names stay single-line without blowing out sheet width.
        let locRect = locationLabel.convert(locationLabel.bounds, to: rootView)
        let itemRect = firstItemLabel.convert(firstItemLabel.bounds, to: rootView)
        XCTAssertEqual(itemRect.minX, locRect.minX, accuracy: 1.0)
        XCTAssertLessThan(longItemLabel.frame.height, 22.0)
        XCTAssertLessThanOrEqual(window.frame.width, 620.0)
        XCTAssertFalse(containsFooterSeparatorBox(in: rootView))
    }

    func testConfirmFileReplaceAlignsColumnsAndAboutDialogUsesBorderlessGrid() throws {
        let replaceReq = SZOperationChoiceRequest(
            style: .warning,
            title: SZL10n.string("replace.confirmTitle"),
            message: nil,
            buttonTitles: ["Yes", "Yes to All", "No", "No to All", "Auto Rename", "Cancel"],
            defaultButtonIndex: 0,
            cancelButtonIndex: 5,
            existingItem: SZFileComparisonItem(
                path: "/Users/example/Desktop/Output/VeryLongExistingLibraryFileNameForAlignmentTest.dylib",
                sizeText: "4.82 MB",
                modifiedText: "2026-12-26 19:14:08",
            ),
            replacementItem: SZFileComparisonItem(
                path: "short.dylib",
                sizeText: "512 B",
                modifiedText: "2026-12-28 00:42:51",
            ),
        )
        let replaceModal = szMakeChoiceDialogController(for: replaceReq)
        let replaceWindow = try XCTUnwrap(replaceModal.window)
        defer { replaceWindow.close() }
        let replaceRoot = try XCTUnwrap(replaceWindow.contentView)
        replaceRoot.layoutSubtreeIfNeeded()

        let modifiedTitle = SZL10n.colonLabel("column.modified")
        let modifiedLabels = collectTextFields(in: replaceRoot).filter { $0.stringValue == modifiedTitle }
        XCTAssertEqual(modifiedLabels.count, 2)
        let topModMinX = modifiedLabels[0].convert(modifiedLabels[0].bounds, to: replaceRoot).minX
        let bottomModMinX = modifiedLabels[1].convert(modifiedLabels[1].bounds, to: replaceRoot).minX
        XCTAssertEqual(topModMinX, bottomModMinX, accuracy: 1.0)
        XCTAssertFalse(containsFooterSeparatorBox(in: replaceRoot))

        let metadata = AppBuildInfo.AboutMetadata(
            appName: "ShichiZip",
            version: "0.4.0 (540, 125cbbf)",
            bundleIdentifier: "ee.dawn.ShichiZip",
            signing: "Ad-hoc (d3c870da)",
            buildTimestamp: "2027-01-02 14:49 UTC",
            coreVersion: "7-Zip 26.00",
            buildSummary: "Debug (arm64)",
            sdkSummary: "macOS 27.3 (min 14.0)",
            xcodeSummary: "27.3 (27C47)",
            copyright: "GitHub: idawnlight/ShichiZip, 7-Zip based.",
        )
        let aboutModal = szMakeAboutDialogController(
            metadata: metadata,
            licenseText: AppBuildInfo.bundled7ZipLicense() ?? "7-Zip license",
            detailsHeight: 240,
            customIcon: NSImage(size: NSSize(width: 44, height: 44)),
        )
        let aboutWindow = try XCTUnwrap(aboutModal.window)
        defer { aboutWindow.close() }
        let aboutRoot = try XCTUnwrap(aboutWindow.contentView)
        aboutRoot.layoutSubtreeIfNeeded()

        XCTAssertFalse(containsSeparatorBox(in: aboutRoot))
        let fieldValues = Set(collectTextFields(in: aboutRoot).map(\.stringValue))
        XCTAssertTrue(fieldValues.contains("0.4.0 (540, 125cbbf)"))
        XCTAssertTrue(fieldValues.contains("ee.dawn.ShichiZip"))
        XCTAssertTrue(fieldValues.contains("Ad-hoc (d3c870da)"))
        XCTAssertTrue(fieldValues.contains("2027-01-02 14:49 UTC"))
        XCTAssertTrue(fieldValues.contains("7-Zip 26.00"))
        XCTAssertTrue(fieldValues.contains("Debug (arm64)"))
        XCTAssertTrue(fieldValues.contains("macOS 27.3 (min 14.0)"))
        XCTAssertTrue(fieldValues.contains("27.3 (27C47)"))
        XCTAssertEqual(AppBuildInfo.formattedXcodeVersion(from: "2730"), "27.3")
        XCTAssertEqual(AppBuildInfo.formattedXcodeVersion(from: "1621"), "16.2.1")
        XCTAssertEqual(AppBuildInfo.formattedXcodeVersion(from: "0941"), "9.4.1")
        XCTAssertEqual(AppBuildInfo.signingSummary(identifier: nil, signatureFlags: 0, teamIdentifier: nil, uniqueHash: nil),
                       "Unsigned")
        XCTAssertEqual(AppBuildInfo.signingSummary(identifier: "ee.dawn.ShichiZip",
                                                   signatureFlags: SecCodeSignatureFlags.adhoc.rawValue,
                                                   teamIdentifier: nil,
                                                   uniqueHash: Data([0xD3, 0xC8, 0x70, 0xDA, 0x09])),
                       "Ad-hoc (d3c870da)")
        XCTAssertEqual(AppBuildInfo.signingSummary(identifier: "ee.dawn.ShichiZip",
                                                   signatureFlags: 0,
                                                   teamIdentifier: "VNM753Y3JX",
                                                   uniqueHash: nil),
                       "Signed (VNM753Y3JX)")
    }

    func testStandaloneDestinationPromptValidatesAndReturnsItsTargetWithAVisibleParent() async throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        let defaults = SZSharedUserDefaults.defaults
        let historyKey = "FileManager.CopyMoveDestinationHistory"
        let revealKey = SZSettingsKey.revealAfterTransfer.rawValue
        let history = defaults.object(forKey: historyKey)
        let reveal = defaults.object(forKey: revealKey)
        SZSettings.preferStandaloneDialogWindows = true
        defer {
            SZSettings.preferStandaloneDialogWindows = false
            defaults.set(history, forKey: historyKey)
            defaults.set(reveal, forKey: revealKey)
        }
        let base = try makeTemporaryDirectory(named: "standalone-destination")
        let parent = makeSheetParent()
        defer { parent.close() }
        let info = FileManagerOperationSourceInfo(summaryRows: [], location: base.path, isArchiveLocation: false,
                                                  previewItems: ["payload.txt"], totalItemCount: 1)
        let prompt = FileOperationDestinationPrompt(move: false, baseDirectoryURL: base, defaultPath: base.path, sourceInfo: info)
        let timeout = Timer(fire: Date(timeIntervalSinceNow: 5), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                XCTFail("Destination validation did not complete in the modal loop")
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        defer { timeout.invalidate() }
        szAfterModalEvent {
            guard let window = NSApp.modalWindow, let dialog = window.windowController as? SZModalDialogController else {
                parent.attachedSheet?.cancelOperation(nil)
                return XCTFail("Expected an application-modal destination form")
            }
            XCTAssertNil(parent.attachedSheet)
            XCTAssertNil(window.sheetParent)
            dialog.finish(withButtonIndex: 1)
        }
        let destination = await prompt.run(for: parent)
        XCTAssertEqual(destination?.displayPath, szNormalizedDestinationDisplayPath(base.path))
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertNil(parent.attachedSheet)

        parent.orderOut(nil)
        let hiddenResult = await prompt.run(for: parent)
        XCTAssertNil(hiddenResult)
    }

    func testCopyMoveAndArchiveDestinationsCancelWithoutWritesOrHistory() async throws {
        let base = try makeTemporaryDirectory(named: "destination-prompts")
        let parent = makeSheetParent()
        defer { parent.close() }
        let history = FileOperationDestinationHistory.entries()
        let split = ExtractDestinationFolder.preferredIsEnabled
        let reveal = SZSettings.revealAfterTransfer
        let cases: [(move: Bool, name: String?)] = [(false, nil), (true, nil), (false, "docs"), (false, "docs"), (false, "docs")]
        for (index, item) in cases.enumerated() {
            let info = FileManagerOperationSourceInfo(summaryRows: [], location: base.path, isArchiveLocation: item.name != nil,
                                                      previewItems: ["payload.txt"], totalItemCount: 1)
            let prompt = FileOperationDestinationPrompt(move: item.move, baseDirectoryURL: base, defaultPath: base.path,
                                                        sourceInfo: info, suggestedExtractFolderName: item.name)
            let task = Task { @MainActor in await prompt.run(for: parent) }
            defer { task.cancel() }
            let attached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "attachedSheet != nil"), object: parent)
            await fulfillment(of: [attached], timeout: 2)
            let sheet = try XCTUnwrap(parent.attachedSheet)
            let view = try XCTUnwrap(sheet.contentView)
            let path = try XCTUnwrap(findView(withIdentifier: "fileOperation.destinationPath", in: view) as? NSComboBox)
            XCTAssertNotNil(findButton(withIdentifier: "fileOperation.browseButton", in: view))
            XCTAssertNil(findView(withIdentifier: "extract.pathMode", in: view))
            XCTAssertNil(findView(withIdentifier: "extract.moveToTrash", in: view))
            let submit = try XCTUnwrap(findButton(withIdentifier: "modal.button.1", in: view))
            XCTAssertEqual(submit.title, SZL10n.string(item.move ? "toolbar.move" : "toolbar.copy"))
            let toggle = findButton(withIdentifier: "fileOperation.splitDestination", in: view)
            let field = findView(withIdentifier: "fileOperation.splitName", in: view) as? NSTextField
            XCTAssertEqual(field?.stringValue, item.name)
            XCTAssertEqual(toggle?.state, item.name == nil ? nil : (split ? .on : .off))
            path.stringValue = base.appending(component: "cancelled-\(index)").path
            toggle?.performClick(nil)
            let show = try XCTUnwrap(findButton(withIdentifier: "fileOperation.revealInFinder", in: view))
            show.state = reveal ? .off : .on
            try XCTUnwrap(findButton(withIdentifier: "modal.button.0", in: view)).performClick(nil)
            let result = await task.value
            XCTAssertNil(result)
            XCTAssertNil(parent.attachedSheet)
            XCTAssertEqual(FileOperationDestinationHistory.entries(), history)
            XCTAssertEqual(ExtractDestinationFolder.preferredIsEnabled, split)
            XCTAssertEqual(SZSettings.revealAfterTransfer, reveal)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.path), [])
        }
    }

    func testArchiveTransferConfirmationWrapsCleanlyWithoutOrphanedPunctuation() throws {
        let confirmation = FileOperationArchiveTransferConfirmation(
            sourceURLs: [URL(fileURLWithPath: "/Users/example/Projects/ShichiZip/CHANGELOG.md")],
            archiveName: "SDK-2026-Release.7z",
            targetSubdir: "docs",
            operation: .copy,
        )
        let detailsWell = SZDetailsWellView(rows: confirmation.detailRows, maxWidth: 460)
        let modal = SZModalDialogController(
            style: .warning,
            title: confirmation.title,
            message: confirmation.warningMessage,
            subtitleView: nil,
            detailsView: detailsWell,
            actions: [
                SZDialogAction(title: SZL10n.string("common.cancel"), roles: .cancel),
                SZDialogAction(title: SZL10n.string("toolbar.add"), roles: .default),
            ],
            accessoryView: nil,
            footerAccessoryView: nil,
            preferredFirstResponder: nil,
        )
        let window = try XCTUnwrap(modal.window)
        defer { window.close() }
        let rootView = try XCTUnwrap(window.contentView)
        rootView.layoutSubtreeIfNeeded()

        let messageLabel = try XCTUnwrap(findView(withIdentifier: "modal.message", in: rootView) as? NSTextField)
        XCTAssertEqual(messageLabel.lineBreakMode, .byWordWrapping)
        XCTAssertGreaterThan(messageLabel.preferredMaxLayoutWidth, 250)
        XCTAssertFalse(containsFooterSeparatorBox(in: rootView))
    }

    private func detailWells(in view: NSView) -> [SZDetailsWellView] {
        var wells = [SZDetailsWellView]()
        if let well = view as? SZDetailsWellView { wells.append(well) }
        for child in view.subviews { wells.append(contentsOf: detailWells(in: child)) }
        return wells
    }

    private func findScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView {
            return scrollView
        }
        for subview in view.subviews {
            if let match = findScrollView(in: subview) {
                return match
            }
        }
        return nil
    }

    private func containsSeparatorBox(in view: NSView) -> Bool {
        if let box = view as? NSBox, box.boxType == .separator {
            return true
        }
        return view.subviews.contains(where: containsSeparatorBox(in:))
    }

    private func containsFooterSeparatorBox(in rootView: NSView) -> Bool {
        for subview in rootView.subviews {
            if let stack = subview as? NSStackView {
                for arranged in stack.arrangedSubviews {
                    if let box = arranged as? NSBox, box.boxType == .separator {
                        return true
                    }
                }
            }
        }
        return false
    }

    private func collectTextFields(in view: NSView) -> [NSTextField] {
        var results: [NSTextField] = []
        if let field = view as? NSTextField {
            results.append(field)
        }
        for subview in view.subviews {
            results.append(contentsOf: collectTextFields(in: subview))
        }
        return results
    }

    private func findImageView(in view: NSView) -> NSImageView? {
        if let imageView = view as? NSImageView {
            return imageView
        }
        for subview in view.subviews {
            if let match = findImageView(in: subview) {
                return match
            }
        }
        return nil
    }

    private func findButton(withIdentifier identifier: String, in view: NSView) -> NSButton? {
        findView(withIdentifier: identifier, in: view) as? NSButton
    }

    private func findView(withIdentifier identifier: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == identifier {
            return view
        }
        for subview in view.subviews {
            if let match = findView(withIdentifier: identifier, in: subview) {
                return match
            }
        }
        return nil
    }
}

private final class RecordingSavePanel: NSSavePanel {
    weak var sheetHost: NSWindow?

    override func runModal() -> NSApplication.ModalResponse { .OK }

    override func beginSheetModal(for window: NSWindow, completionHandler handler: @escaping (NSApplication.ModalResponse) -> Void) {
        sheetHost = window
        handler(.cancel)
    }
}

private final class TemporaryFilesFixtureManager: FileManager {
    private let directory: URL

    init(directory: URL) {
        self.directory = directory
        super.init()
    }

    override var temporaryDirectory: URL { directory }
}
