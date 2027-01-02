import AppKit
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
private func view(_ identifier: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == identifier { return root }
    for subview in root.subviews {
        if let match = view(identifier, in: subview) { return match }
    }
    return nil
}

@MainActor
final class CompressDialogPreferencesTests: XCTestCase {
    func testShowPasswordPreservesEitherEditorsSelectionInTheDialog() throws {
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "secret.txt")],
                                                  preferenceDefaults: PreferencesStore())
        let content = dialog.prepareContentController()
        let root = content.accessoryView
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: root.fittingSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        defer { window.close() }
        window.contentView?.addSubview(root)
        window.contentView?.layoutSubtreeIfNeeded()
        let toggle = try XCTUnwrap(view("compress.showPassword", in: root) as? NSButton)
        let password = try XCTUnwrap(view("compress.password", in: root)?.superview as? SZPasswordField)
        let confirmation = try XCTUnwrap(view("compress.confirmPassword", in: root)?.superview as? SZPasswordField)
        let selection = NSRange(location: 1, length: 3)
        for field in [password, confirmation] {
            field.stringValue = "secret"
            XCTAssertTrue(window.makeFirstResponder(field.visibleField))
            try XCTUnwrap(field.visibleField.currentEditor()).selectedRange = selection
            for shown in [true, false] {
                toggle.state = shown ? .on : .off
                dialog.showPasswordToggled(toggle)
                XCTAssertEqual(password.showsPassword, shown)
                XCTAssertEqual(confirmation.showsPassword, shown)
                let editor = try XCTUnwrap(field.visibleField.currentEditor())
                XCTAssertTrue(window.firstResponder === editor)
                XCTAssertEqual(editor.selectedRange, selection)
            }
        }
    }

    func testEncryptNamesTracksTheUsersChoiceNotTemporaryAvailability() throws {
        let defaults = PreferencesStore()
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "secret.txt")],
                                                  preferenceDefaults: defaults)
        let content = dialog.prepareContentController()
        let root = content.accessoryView
        let password = try XCTUnwrap(view("compress.password", in: root)?.superview as? SZPasswordField)
        let confirmation = try XCTUnwrap(view("compress.confirmPassword", in: root)?.superview as? SZPasswordField)
        let encrypt = try XCTUnwrap(view("compress.encryptNames", in: root) as? NSButton)
        func setPassword(_ value: String) {
            password.stringValue = value
            confirmation.stringValue = value
            password.textDidChangeHandler?(value)
        }

        XCTAssertFalse(encrypt.isEnabled)
        setPassword("secret")
        XCTAssertTrue(encrypt.isEnabled)
        encrypt.performClick(nil)
        XCTAssertTrue(try dialog.commitCurrentSelectionForTesting().settings.encryptFileNames)
        setPassword("")
        XCTAssertFalse(encrypt.isEnabled)
        XCTAssertFalse(try dialog.commitCurrentSelectionForTesting().settings.encryptFileNames)
        XCTAssertTrue(CompressDialogController.DialogPreferences.encryptNames(defaults: defaults))

        setPassword("secret")
        XCTAssertEqual(encrypt.state, .on)
        content.selectFormat(named: "zip")
        dialog.formatChanged(nil)
        XCTAssertFalse(encrypt.isEnabled)
        XCTAssertFalse(try dialog.commitCurrentSelectionForTesting().settings.encryptFileNames)
        XCTAssertTrue(CompressDialogController.DialogPreferences.encryptNames(defaults: defaults))
        content.selectFormat(named: "7z")
        dialog.formatChanged(nil)
        XCTAssertEqual(encrypt.state, .on)
        encrypt.performClick(nil)
        XCTAssertFalse(try dialog.commitCurrentSelectionForTesting().settings.encryptFileNames)
        XCTAssertFalse(CompressDialogController.DialogPreferences.encryptNames(defaults: defaults))
    }

    func testUnsupportedFormatsIgnorePasswordDraftsAndSwitchingBackRestoresThem() throws {
        let defaults = PreferencesStore()
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "secret.txt")],
                                                  singleSourceIsDirectory: false, preferenceDefaults: defaults)
        let content = dialog.prepareContentController()
        let root = content.accessoryView
        let password = try XCTUnwrap(view("compress.password", in: root)?.superview as? SZPasswordField)
        let confirmation = try XCTUnwrap(view("compress.confirmPassword", in: root)?.superview as? SZPasswordField)
        let encrypt = try XCTUnwrap(view("compress.encryptNames", in: root) as? NSButton)
        let show = try XCTUnwrap(view("compress.showPassword", in: root) as? NSButton)
        show.performClick(nil)
        password.stringValue = "draft"
        confirmation.stringValue = "mismatch"
        password.textDidChangeHandler?(password.stringValue)
        encrypt.performClick(nil)
        XCTAssertThrowsError(try dialog.commitCurrentSelectionForTesting())
        for format in ["tar", "gzip"] {
            content.selectFormat(named: format)
            dialog.formatChanged(nil)
            XCTAssertFalse(password.isEnabled || confirmation.isEnabled || show.isEnabled || encrypt.isEnabled)
            XCTAssertTrue(password.visibleField is NSSecureTextField)
            let state = content.currentState(advancedOptions: content.initialState.advancedOptions)
            XCTAssertEqual(state.formatName, format)
            XCTAssertEqual(state.encryption, .none)
            XCTAssertTrue(state.password.isEmpty && state.confirmation.isEmpty)
            XCTAssertFalse(state.encryptNames)
            let settings = try dialog.commitCurrentSelectionForTesting().settings
            XCTAssertEqual(settings.encryption, .none)
            XCTAssertNil(settings.password)
            XCTAssertFalse(settings.encryptFileNames)
            XCTAssertTrue(CompressDialogController.DialogPreferences.encryptNames(defaults: defaults))
        }
        content.selectFormat(named: "7z")
        dialog.formatChanged(nil)
        XCTAssertEqual(password.stringValue, "draft")
        XCTAssertEqual(confirmation.stringValue, "mismatch")
        XCTAssertEqual(encrypt.state, .on)
        XCTAssertThrowsError(try dialog.commitCurrentSelectionForTesting())
        confirmation.stringValue = password.stringValue
        let settings = try dialog.commitCurrentSelectionForTesting().settings
        XCTAssertEqual(settings.encryption, .AES256)
        XCTAssertEqual(settings.password, "draft")
        XCTAssertTrue(settings.encryptFileNames)
    }

    func testDuplicateMemoryLimitTitlesKeepTheirValuesAndPositions() throws {
        let options = CompressDialogController.makeMemoryUsageOptions(preferredSpec: "1025m")
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        CompressDialogController.populateMemoryUsagePopup(popup, with: options, selectedSpec: "1025MB")
        XCTAssertEqual(popup.itemArray.compactMap { $0.representedObject as? String }, options.map(\.value))
        let builtin = try XCTUnwrap(options.firstIndex { $0.value == "1g" })
        let custom = try XCTUnwrap(options.firstIndex { $0.value == "1025m" })
        XCTAssertEqual(custom, builtin + 1)
        XCTAssertEqual(popup.item(at: builtin)?.title, popup.item(at: custom)?.title)
        XCTAssertEqual(popup.indexOfSelectedItem, custom)
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, "1025m")
        popup.selectItem(at: builtin)
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, "1g")
    }

    func testLiveThreadTextOverridesTheOldChoiceAndOnlyExactAutoIsAutomatic() throws {
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "input")],
                                                  preferenceDefaults: PreferencesStore())
        let content = dialog.prepareContentController()
        let field = try XCTUnwrap(view("compress.threads", in: content.accessoryView) as? NSComboBox)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.accessoryView.fittingSize),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        defer { window.close() }
        window.contentView = content.accessoryView
        XCTAssertEqual(content.currentThreadText(), "Auto")
        XCTAssertEqual(try dialog.commitCurrentSelectionForTesting().settings.numThreads, 0)
        for previous in ["Auto", "1"] {
            content.setThreadText(previous)
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor())
            let oldSelection = field.indexOfSelectedItem
            XCTAssertGreaterThanOrEqual(oldSelection, 0)
            editor.string = "3"
            XCTAssertEqual(field.indexOfSelectedItem, oldSelection)
            XCTAssertEqual(content.currentThreadText(), "3")
            XCTAssertEqual(try dialog.commitCurrentSelectionForTesting().settings.numThreads, 3)
            for invalid in ["auto123", "automatic", "Auto: 99999", "", "0"] {
                editor.string = invalid
                XCTAssertThrowsError(try dialog.commitCurrentSelectionForTesting(), invalid)
            }
            editor.string = " aUtO "
            XCTAssertEqual(try dialog.commitCurrentSelectionForTesting().settings.numThreads, 0)
            window.endEditing(for: nil)
        }
    }

    func testMismatchedPasswordsKeepDraftFieldsAndAllowResubmission() throws {
        let source = try makeSourceFile(named: "input.txt")
        let dialog = CompressDialogController(sourceURLs: [source], preferenceDefaults: PreferencesStore())
        let content = dialog.prepareContentController()
        let root = content.accessoryView
        let password = try XCTUnwrap(view("compress.password", in: root)?.superview as? SZPasswordField)
        let confirmation = try XCTUnwrap(view("compress.confirmPassword", in: root)?.superview as? SZPasswordField)
        let target = source.deletingLastPathComponent().appendingPathComponent("target.7z")
        content.setArchivePath(target.path)
        password.stringValue = "one"
        confirmation.stringValue = "two"
        password.textDidChangeHandler?(password.stringValue)
        XCTAssertThrowsError(try dialog.commitCurrentSelectionForTesting()) { error in
            XCTAssertEqual((error as? CompressDialogValidationError)?.message, SZL10n.string("password.passwordsMismatch"))
        }
        XCTAssertTrue(dialog.contentController === content)
        XCTAssertEqual(content.archivePathField.stringValue, target.path)
        XCTAssertEqual(password.stringValue, "one")
        XCTAssertEqual(confirmation.stringValue, "two")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        confirmation.stringValue = "one"
        let accepted = try dialog.commitCurrentSelectionForTesting()
        XCTAssertEqual(accepted.archiveURL.path, target.path)
        XCTAssertEqual(accepted.settings.password, "one")
        XCTAssertEqual(accepted.settings.encryption, .AES256)
    }

    func testConsecutiveCancellationsReleaseFormsAndOnlyAcceptanceUpdatesPrivateHistory() async throws {
        let defaults = PreferencesStore()
        let source = try makeSourceFile(named: "input.txt")
        let dialog = CompressDialogController(sourceURLs: [source], selectionSummary: "1 file", preferenceDefaults: defaults)
        let previous = source.deletingLastPathComponent().appendingPathComponent("previous.7z")
        let key = "FileManager.CompressArchivePathHistory"
        defaults.set([previous.path], forKey: key)
        let shared = SZSharedUserDefaults.defaults.stringArray(forKey: key)
        for action in [0, 0, 0, 1] {
            let timeout = Timer(fire: Date(timeIntervalSinceNow: 5), interval: 0, repeats: false) { _ in
                MainActor.assumeIsolated {
                    XCTFail("Compression form did not complete")
                    NSApp.abortModal()
                }
            }
            RunLoop.main.add(timeout, forMode: .modalPanel)
            defer { timeout.invalidate() }
            RunLoop.main.perform(inModes: [.modalPanel]) {
                MainActor.assumeIsolated {
                    guard let owner = NSApp.modalWindow, let root = owner.contentView,
                          let field = view("compress.archivePath", in: root) as? NSComboBox,
                          let button = view("modal.button.\(action)", in: root) as? NSButton
                    else {
                        XCTFail("Expected a fresh compression form")
                        NSApp.abortModal()
                        return
                    }
                    XCTAssertNil(owner.attachedSheet)
                    XCTAssertEqual(field.objectValues as? [String], [previous.path])
                    button.performClick(nil)
                    XCTAssertNil(owner.attachedSheet)
                }
            }
            let result = await dialog.runModal(for: nil)
            XCTAssertNil(NSApp.modalWindow)
            XCTAssertNil(dialog.contentController)
            if action == 0 {
                XCTAssertNil(result)
                XCTAssertEqual(defaults.stringArray(forKey: key), [previous.path])
            } else {
                let accepted = try XCTUnwrap(result)
                XCTAssertEqual(defaults.stringArray(forKey: key), [accepted.archiveURL.path, previous.path])
            }
            XCTAssertEqual(SZSharedUserDefaults.defaults.stringArray(forKey: key), shared)
        }
    }

    func testAdvancedOptionsUseAChildSheetByDefaultAndNestModallyWhenStandaloneIsPreferred() async throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .titled, backing: .buffered, defer: false)
        parent.isRestorable = false
        parent.isReleasedWhenClosed = false
        parent.makeKeyAndOrderFront(nil)
        defer { parent.close() }
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "input")],
                                                  selectionSummary: "1 file", preferenceDefaults: PreferencesStore())
        let task = Task {
            let result = await dialog.runModal(for: parent)
            XCTAssertNil(result)
        }
        defer { task.cancel() }
        let attached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "attachedSheet != nil"), object: parent)
        await fulfillment(of: [attached], timeout: 2)
        let owner = try XCTUnwrap(parent.attachedSheet)
        dialog.showAdvancedOptions(nil)
        let child = try XCTUnwrap(owner.attachedSheet)
        XCTAssertTrue(child.sheetParent === owner)
        dialog.showAdvancedOptions(nil)
        XCTAssertEqual(owner.sheets.count, 1)
        child.cancelOperation(nil)
        owner.cancelOperation(nil)
        await task.value
        XCTAssertNil(parent.attachedSheet)

        SZSettings.preferStandaloneDialogWindows = true
        defer { SZSettings.preferStandaloneDialogWindows = false }
        try await checkAdvancedOptionsInModalLoop(for: parent)
    }

    func testAdvancedOptionsOpensAndCommitsInsideTheApplicationModalLoop() async throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        try await checkAdvancedOptionsInModalLoop(for: nil)
    }

    private func checkAdvancedOptionsInModalLoop(for parent: NSWindow?) async throws {
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "input.txt")],
                                                  selectionSummary: "1 file", preferenceDefaults: PreferencesStore())
        let timeout = Timer(fire: Date(timeIntervalSinceNow: 5), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                XCTFail("The application-modal dialog did not respond")
                NSApp.abortModal()
            }
        }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        defer { timeout.invalidate() }
        szAfterModalEvent {
            guard let owner = NSApp.modalWindow, let form = owner.windowController as? SZModalDialogController else {
                parent?.attachedSheet?.cancelOperation(nil)
                return XCTFail("Expected an application-modal form")
            }
            defer { form.cancelModalPresentation() }
            XCTAssertNil(parent?.attachedSheet)
            XCTAssertNil(owner.sheetParent)
            guard let root = owner.contentView, let button = view("compress.advancedOptions", in: root) as? NSButton else {
                return XCTFail("Missing advanced options button")
            }
            XCTAssertEqual(button.title, SZL10n.string("app.compress.advancedOptions"))
            for action in [1, 0, 0] {
                var opened = false
                szAfterModalEvent {
                    guard let child = NSApp.modalWindow, child !== owner,
                          let advanced = child.windowController as? SZModalDialogController
                    else {
                        return XCTFail("Expected a nested application-modal dialog")
                    }
                    defer { advanced.cancelModalPresentation() }
                    opened = true
                    XCTAssertNil(child.sheetParent)
                    XCTAssertNil(owner.attachedSheet)
                    if action == 1 {
                        let archivePath = dialog.contentController?.archivePath
                        dialog.enableSingleFileFormats()
                        XCTAssertEqual(dialog.contentController?.archivePath, archivePath)
                    }
                    do {
                        let controls = try XCTUnwrap(child.contentView)
                        let title = try XCTUnwrap(view("modal.title", in: controls) as? NSTextField)
                        XCTAssertEqual(title.stringValue, SZL10n.strippingTrailingEllipsis(button.title))
                        XCTAssertFalse(title.stringValue.hasSuffix("…") || title.stringValue.hasSuffix("..."))
                        let option = try XCTUnwrap(view("compress.advanced.preserveAccessTime", in: controls) as? NSButton)
                        XCTAssertEqual(option.state, action == 1 ? .off : .on)
                        option.performClick(nil)
                        dialog.showAdvancedOptions(nil)
                        XCTAssertTrue(NSApp.modalWindow === child)
                        let finish = try XCTUnwrap(view("modal.button.\(action)", in: controls) as? NSButton)
                        finish.performClick(nil)
                    } catch {
                        XCTFail("Could not exercise advanced options: \(error)")
                    }
                }
                button.performClick(nil)
                XCTAssertTrue(opened)
                XCTAssertNil(owner.attachedSheet)
                XCTAssertTrue(NSApp.modalWindow === owner)
            }
        }
        let result = await dialog.runModal(for: parent)
        XCTAssertNil(result)
        XCTAssertNil(dialog.contentController)
        XCTAssertNil(NSApp.modalWindow)
    }

    func testUnknownExternalItemsDoNotBecomeZeroByteFiles() async throws {
        let root = try makeTemporaryDirectory(named: "compress-summary")
        let empty = root.appending(component: "empty.bin", directoryHint: .notDirectory)
        let missing = root.appending(component: "missing.bin", directoryHint: .notDirectory)
        try Data().write(to: empty)
        let (emptyDetails, incompleteDetails) = await Task.detached {
            (DialogLayout.selectionDetails(for: [empty]), DialogLayout.selectionDetails(for: [empty, missing]))
        }.value
        XCTAssertEqual(emptyDetails?.fileCount, 1)
        XCTAssertEqual(emptyDetails?.totalFileBytes, 0)
        XCTAssertNil(incompleteDetails)
        XCTAssertEqual(DialogLayout.synchronousSelectionSummary(for: [empty]),
                       DialogLayout.synchronousSelectionSummary(for: [missing]))
    }

    func testSingleFileFormatsAndNameRequireKnownSourceKind() throws {
        let url = try makeSourceFile(named: "payload.txt")
        let defaults = PreferencesStore()
        let unknown = CompressDialogController(sourceURLs: [url], preferenceDefaults: defaults)
        let unknownContent = unknown.prepareContentController()
        XCTAssertTrue(unknownContent.archivePath.hasSuffix("/payload.txt.7z"))
        unknownContent.selectFormat(named: "gzip")
        XCTAssertEqual(unknownContent.selectedFormatOption()?.codecName, "7z")

        let file = CompressDialogController(sourceURLs: [url], singleSourceIsDirectory: false,
                                            preferenceDefaults: defaults)
        let fileContent = file.prepareContentController()
        XCTAssertTrue(fileContent.archivePath.hasSuffix("/payload.7z"))
        fileContent.selectFormat(named: "gzip")
        XCTAssertEqual(fileContent.selectedFormatOption()?.codecName, "gzip")
    }

    func testLateSingleFileMetadataAppliesDefaultsWithoutOverwritingEdits() throws {
        let url = try makeSourceFile(named: "payload.txt")
        let defaults = PreferencesStore()
        CompressDialogController.DialogPreferences.record(format: "gzip", updateMode: .add, pathMode: .relativePaths,
                                                          openSharedFiles: false, deleteAfterCompression: false,
                                                          encryptNames: false, showPassword: false, memoryUsage: "",
                                                          defaults: defaults)
        let untouched = CompressDialogController(sourceURLs: [url], preferenceDefaults: defaults)
        let initial = untouched.prepareContentController()
        untouched.enableSingleFileFormats()
        XCTAssertEqual(initial.selectedFormatOption()?.codecName, "gzip")
        XCTAssertTrue(initial.archivePath.hasSuffix("/payload.gz"))

        let edited = CompressDialogController(sourceURLs: [url], preferenceDefaults: defaults)
        let content = edited.prepareContentController()
        content.selectLevel(7)
        edited.enableSingleFileFormats()
        XCTAssertEqual(content.selectedFormatOption()?.codecName, "7z")
        XCTAssertEqual(content.selectedLevelOption()?.levelValue, 7)

        let invalid = CompressDialogController(sourceURLs: [url], preferenceDefaults: defaults)
        let retry = invalid.prepareContentController()
        retry.setArchivePath("custom.7z")
        retry.setThreadText("invalid")
        XCTAssertThrowsError(try invalid.commitCurrentSelectionForTesting())
        invalid.enableSingleFileFormats()
        XCTAssertEqual(retry.archivePath, "custom.7z")
        XCTAssertEqual(retry.currentThreadText(), "invalid")
        retry.selectFormat(named: "gzip")
        XCTAssertEqual(retry.selectedFormatOption()?.codecName, "gzip")
    }

    func testInvalidThreadCountIsNotReportedAsCancellation() throws {
        let dialog = try CompressDialogController(sourceURLs: [makeSourceFile(named: "input")],
                                                  preferenceDefaults: PreferencesStore())
        dialog.prepareContentController().setThreadText("invalid")
        XCTAssertThrowsError(try dialog.commitCurrentSelectionForTesting()) { error in
            XCTAssertFalse(szIsUserCancellation(error))
        }
    }

    func testArchiveDestinationReportsNativeParentAndDirectoryErrors() throws {
        let file = try makeSourceFile(named: "input")
        let root = file.deletingLastPathComponent()
        let directory = root.appending(component: "output.7z", directoryHint: .isDirectory)
        let missingParent = root.appending(component: "missing", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let dialog = CompressDialogController(sourceURLs: [file], preferenceDefaults: PreferencesStore())
        let content = dialog.prepareContentController()
        content.selectFormat(named: "7z")
        dialog.formatChanged(nil)
        let cases = [
            (missingParent.appending(component: "result.7z"), NSCocoaErrorDomain, NSFileNoSuchFileError, missingParent),
            (file.appending(component: "result.7z"), NSPOSIXErrorDomain, Int(ENOTDIR), file),
            (directory, NSPOSIXErrorDomain, Int(EISDIR), directory),
        ]
        for (destination, domain, code, failedURL) in cases {
            content.setArchivePath(destination.path)
            XCTAssertThrowsError(try dialog.commitCurrentSelectionForTesting()) {
                let failure = $0 as NSError
                XCTAssertEqual(failure.domain, domain)
                XCTAssertEqual(failure.code, code)
                XCTAssertEqual(failure.userInfo[NSFilePathErrorKey] as? String, failedURL.path)
                XCTAssertNil(failure.userInfo[NSLocalizedDescriptionKey])
            }
        }
    }

    func testSecondDialogPreservesSevenZipMethodAndCodecOptions() throws {
        let defaults = PreferencesStore()
        let sourceURL = try makeSourceFile(named: "sample.txt")

        #if SHICHIZIP_ZS_VARIANT
            let chosenMethodName = "FLZMA2"
        #else
            let chosenMethodName = "LZMA"
        #endif

        let firstDialog = CompressDialogController(sourceURLs: [sourceURL],
                                                   preferenceDefaults: defaults)
        let firstContent = firstDialog.prepareContentController()
        firstContent.selectFormat(named: "7z")
        firstDialog.formatChanged(nil)

        firstContent.selectMethod(named: chosenMethodName)
        firstDialog.methodChanged(nil)
        firstContent.selectLevel(7)
        firstContent.selectDictionarySize(16 << 20)
        firstContent.selectWordSize(64)
        firstContent.selectSolidMode(false)
        firstContent.setThreadText("2")
        firstContent.setParameters("  mt=on  ")
        firstDialog.compressionSettingsChanged(nil)

        let firstResult = try firstDialog.commitCurrentSelectionForTesting()
        XCTAssertEqual(firstResult.settings.format, .format7z)
        XCTAssertEqual(firstResult.settings.methodName, chosenMethodName)
        XCTAssertEqual(firstResult.settings.levelValue, 7)
        XCTAssertEqual(firstResult.settings.dictionarySize, 16 << 20)
        XCTAssertEqual(firstResult.settings.wordSize, 64)
        XCTAssertFalse(firstResult.settings.solidMode)
        XCTAssertEqual(firstResult.settings.numThreads, 2)
        XCTAssertEqual(firstResult.settings.parameters, "mt=on")

        let secondDialog = CompressDialogController(sourceURLs: [sourceURL],
                                                    preferenceDefaults: defaults)
        let secondContent = secondDialog.prepareContentController()

        XCTAssertEqual(secondContent.selectedFormatOption()?.codecName, "7z")
        XCTAssertEqual(secondContent.selectedMethodOption()?.methodName, chosenMethodName)
        XCTAssertEqual(secondContent.selectedLevelOption()?.levelValue, 7)
        XCTAssertEqual(secondContent.selectedDictionaryOption()?.value, 16 << 20)
        XCTAssertEqual(secondContent.selectedWordOption()?.value, 64)
        XCTAssertEqual(secondContent.selectedSolidOption()?.value, false)
        XCTAssertEqual(secondContent.currentThreadText(), "2")
        XCTAssertEqual(secondContent.parametersValue, "mt=on")

        let secondResult = try secondDialog.commitCurrentSelectionForTesting()
        XCTAssertEqual(secondResult.settings.methodName, chosenMethodName)
        XCTAssertEqual(secondResult.settings.levelValue, 7)
        XCTAssertEqual(secondResult.settings.dictionarySize, 16 << 20)
        XCTAssertEqual(secondResult.settings.wordSize, 64)
        XCTAssertFalse(secondResult.settings.solidMode)
        XCTAssertEqual(secondResult.settings.numThreads, 2)
        XCTAssertEqual(secondResult.settings.parameters, "mt=on")
    }

    func testPerFormatPreferencesStayIsolatedAcrossFormatSwitches() throws {
        let defaults = PreferencesStore()
        let sourceURL = try makeSourceFile(named: "report.txt")

        // 1. Save custom 7z options (PPMd + custom order/dictionary + non-solid).
        let sevenZipDialog = CompressDialogController(sourceURLs: [sourceURL],
                                                      preferenceDefaults: defaults)
        let sevenZipContent = sevenZipDialog.prepareContentController()
        sevenZipContent.selectFormat(named: "7z")
        sevenZipDialog.formatChanged(nil)
        sevenZipContent.selectMethod(named: "PPMd")
        sevenZipDialog.methodChanged(nil)
        sevenZipContent.selectLevel(9)
        sevenZipContent.selectDictionarySize(32 << 20)
        sevenZipContent.selectWordSize(16)
        sevenZipContent.selectSolidMode(false)
        sevenZipContent.setThreadText("1")
        sevenZipContent.setParameters("mem=32m")
        _ = try sevenZipDialog.commitCurrentSelectionForTesting()

        // 2. Save custom zip options (LZMA + AES-256 + level 7).
        let zipDialog = CompressDialogController(sourceURLs: [sourceURL],
                                                 preferenceDefaults: defaults)
        let zipContent = zipDialog.prepareContentController()
        zipContent.selectFormat(named: "zip")
        zipDialog.formatChanged(nil)
        zipContent.selectMethod(named: "LZMA")
        zipDialog.methodChanged(nil)
        zipContent.selectLevel(7)
        zipContent.selectDictionarySize(8 << 20)
        zipContent.selectWordSize(48)
        zipContent.selectEncryption(.AES256)
        zipContent.setThreadText("4")
        _ = try zipDialog.commitCurrentSelectionForTesting()

        // 3. Reopen dialog: starts on last-used format (zip) with zip's options.
        let reopenedDialog = CompressDialogController(sourceURLs: [sourceURL],
                                                      preferenceDefaults: defaults)
        let reopenedContent = reopenedDialog.prepareContentController()
        XCTAssertEqual(reopenedContent.selectedFormatOption()?.codecName, "zip")
        XCTAssertEqual(reopenedContent.selectedMethodOption()?.methodName, "LZMA")
        XCTAssertEqual(reopenedContent.selectedLevelOption()?.levelValue, 7)
        XCTAssertEqual(reopenedContent.selectedDictionaryOption()?.value, 8 << 20)
        XCTAssertEqual(reopenedContent.selectedWordOption()?.value, 48)
        XCTAssertEqual(reopenedContent.selectedEncryptionOption()?.value, .AES256)
        XCTAssertEqual(reopenedContent.currentThreadText(), "4")

        // Switch to 7z: restores 7z's independent saved options.
        reopenedContent.selectFormat(named: "7z")
        reopenedDialog.formatChanged(nil)
        XCTAssertEqual(reopenedContent.selectedMethodOption()?.methodName, "PPMd")
        XCTAssertEqual(reopenedContent.selectedLevelOption()?.levelValue, 9)
        XCTAssertEqual(reopenedContent.selectedDictionaryOption()?.value, 32 << 20)
        XCTAssertEqual(reopenedContent.selectedWordOption()?.value, 16)
        XCTAssertEqual(reopenedContent.selectedSolidOption()?.value, false)
        XCTAssertEqual(reopenedContent.currentThreadText(), "1")
        XCTAssertEqual(reopenedContent.parametersValue, "mem=32m")

        // Switch to tar (no saved preferences): uses tar's clean defaults.
        reopenedContent.selectFormat(named: "tar")
        reopenedDialog.formatChanged(nil)
        XCTAssertEqual(reopenedContent.selectedMethodOption()?.methodName, "GNU")
        XCTAssertEqual(reopenedContent.selectedLevelOption()?.levelValue, 0)
        XCTAssertEqual(reopenedContent.currentThreadText(), "Auto")
        XCTAssertEqual(reopenedContent.parametersValue, "")

        // Switch back to zip: still restores zip's saved options.
        reopenedContent.selectFormat(named: "zip")
        reopenedDialog.formatChanged(nil)
        XCTAssertEqual(reopenedContent.selectedMethodOption()?.methodName, "LZMA")
        XCTAssertEqual(reopenedContent.selectedLevelOption()?.levelValue, 7)
        XCTAssertEqual(reopenedContent.selectedEncryptionOption()?.value, .AES256)
        XCTAssertEqual(reopenedContent.currentThreadText(), "4")
    }

    func testSwitchingThroughNonSolidFormatRestoresDefaultSolidModeForSevenZip() throws {
        let defaults = PreferencesStore()
        let sourceURL = try makeSourceFile(named: "solid-check.txt")

        let dialog = CompressDialogController(sourceURLs: [sourceURL],
                                              preferenceDefaults: defaults)
        let content = dialog.prepareContentController()
        XCTAssertEqual(content.selectedFormatOption()?.codecName, "7z")
        XCTAssertEqual(content.selectedSolidOption()?.value, true)

        content.selectFormat(named: "zip")
        dialog.formatChanged(nil)
        XCTAssertEqual(content.selectedSolidOption()?.value, false)

        content.selectFormat(named: "7z")
        dialog.formatChanged(nil)
        XCTAssertEqual(content.selectedSolidOption()?.value, true)
    }

    func testUnsupportedStoredFormatPreferencesFallBackToValidDefaults() throws {
        let defaults = PreferencesStore()
        let sourceURL = try makeSourceFile(named: "fallback.txt")

        CompressDialogController.DialogPreferences.record(format: "7z",
                                                          updateMode: .add,
                                                          pathMode: .relativePaths,
                                                          openSharedFiles: false,
                                                          deleteAfterCompression: false,
                                                          encryptNames: false,
                                                          showPassword: false,
                                                          memoryUsage: "",
                                                          defaults: defaults)
        CompressDialogController.DialogPreferences.recordFormatPreferences(
            CompressDialogController.DialogPreferences.FormatPreferences(
                level: 999,
                methodName: "UnsupportedMethod",
                dictionarySize: 12345,
                wordSize: 777,
                solidMode: true,
                threadText: "invalid-threads",
                parameters: "",
                encryption: .zipCrypto,
            ),
            forFormatName: "7z",
            defaults: defaults,
        )

        let dialog = CompressDialogController(sourceURLs: [sourceURL],
                                              preferenceDefaults: defaults)
        let content = dialog.prepareContentController()

        XCTAssertEqual(content.selectedFormatOption()?.codecName, "7z")
        XCTAssertEqual(content.selectedMethodOption()?.methodName, "LZMA2")
        XCTAssertEqual(content.selectedLevelOption()?.levelValue, 5)
        XCTAssertEqual(content.selectedDictionaryOption()?.value, 0)
        XCTAssertEqual(content.selectedWordOption()?.value, 0)
        XCTAssertEqual(content.selectedSolidOption()?.value, true)
        XCTAssertEqual(content.currentThreadText(), "Auto")
        XCTAssertEqual(content.selectedEncryptionOption()?.value, .AES256)
    }

    func testLevelSliderAdaptsAcrossDiscreteContinuousAndSingleStopRegimes() throws {
        let defaults = PreferencesStore()
        let sourceURL = try makeSourceFile(named: "slider-sample.txt")

        let dialog = CompressDialogController(sourceURLs: [sourceURL],
                                              singleSourceIsDirectory: false,
                                              preferenceDefaults: defaults)
        let content = dialog.prepareContentController()

        content.selectFormat(named: "7z")
        dialog.formatChanged(nil)
        let dictionary = try XCTUnwrap(view("compress.dictionary", in: content.accessoryView) as? NSPopUpButton)
        let autoItem = try XCTUnwrap(dictionary.item(at: 0))
        let startingTitle = autoItem.title
        let level = try XCTUnwrap(view("compress.level", in: content.accessoryView) as? NSPopUpButton)
        XCTAssertTrue(content.levelSlider.isEnabled)
        XCTAssertEqual(content.levelSlider.numberOfTickMarks, 7)
        XCTAssertTrue(content.levelSlider.allowsTickMarkValuesOnly)
        XCTAssertEqual(content.levelSlider.maxValue, 6, accuracy: 0.001)

        content.levelSlider.doubleValue = 6
        dialog.levelSliderChanged(nil)
        XCTAssertEqual(content.selectedLevelOption()?.levelValue, 255)
        XCTAssertTrue(dictionary.item(at: 0) === autoItem)
        XCTAssertNotEqual(autoItem.title, startingTitle)

        level.selectItem(at: 1)
        dialog.compressionSettingsChanged(level)
        XCTAssertEqual(content.levelSlider.doubleValue, 1)
        XCTAssertTrue(dictionary.item(at: 0) === autoItem)

        content.levelSlider.doubleValue = 0
        dialog.levelSliderChanged(nil)
        XCTAssertEqual(content.selectedLevelOption()?.levelValue, 0)

        content.selectFormat(named: "tar")
        dialog.formatChanged(nil)
        XCTAssertFalse(content.levelSlider.isEnabled)
        XCTAssertEqual(content.levelSlider.numberOfTickMarks, 0)

        #if SHICHIZIP_ZS_VARIANT
            content.selectFormat(named: "zstd")
            dialog.formatChanged(nil)
            XCTAssertTrue(content.levelSlider.isEnabled)
            XCTAssertEqual(content.levelSlider.numberOfTickMarks, 0)
            XCTAssertFalse(content.levelSlider.allowsTickMarkValuesOnly)
            XCTAssertEqual(content.levelSlider.maxValue, 86, accuracy: 0.001)

            content.levelSlider.doubleValue = 85.6
            dialog.levelSliderChanged(nil)
            XCTAssertEqual(content.levelSlider.doubleValue, 86, accuracy: 0.001)
            XCTAssertEqual(content.selectedLevelOption()?.levelValue, 255)
        #endif
    }

    func testLongSourcePathAndAdvancedSummaryKeepDialogWidthFixedAndCheckboxesCompact() throws {
        let defaults = PreferencesStore()
        let sourceFile = try makeSourceFile(named: "payload.txt")

        func buildModal(sourcePath: String, advancedSummary: String) throws -> SZModalDialogController {
            let dialog = CompressDialogController(sourceURLs: [sourceFile], preferenceDefaults: defaults)
            let content = dialog.prepareContentController()
            let summary = try XCTUnwrap(view("compress.advancedSummary", in: content.footerAccessoryView) as? NSTextField)
            summary.stringValue = advancedSummary
            let subtitle = CompressDialogController.CompressDialogLayout.makeSubtitleRow(
                sourcePath: sourcePath,
                selectionSummary: "1 file, 12 bytes",
                width: content.preferredContentWidth,
            )
            return SZModalDialogController(
                style: .form,
                title: SZL10n.string("compress.title"),
                subtitleView: subtitle.view,
                actions: [
                    SZDialogAction(title: SZL10n.string("common.cancel"), roles: .cancel),
                    SZDialogAction(title: SZL10n.string("toolbar.add"), roles: .default),
                ],
                accessoryView: content.accessoryView,
                footerAccessoryView: content.footerAccessoryView,
            )
        }

        let short = try buildModal(sourcePath: "/tmp/short", advancedSummary: "")
        let shortWindow = try XCTUnwrap(short.window)
        defer { shortWindow.close() }
        let longPath = "/tmp/" + String(repeating: "LongDirectorySegment/", count: 15)
        let longSummary = String(repeating: "Symbolic links, Hard links, File security, ", count: 4)
        let long = try buildModal(sourcePath: longPath, advancedSummary: longSummary)
        let longWindow = try XCTUnwrap(long.window)
        defer { longWindow.close() }

        XCTAssertEqual(longWindow.frame.width, shortWindow.frame.width, accuracy: 1.0,
                       "Long source paths or advanced-option summaries must truncate in place without widening the dialog")
        XCTAssertEqual(longWindow.frame.height, shortWindow.frame.height, accuracy: 1.0)
        let root = try XCTUnwrap(longWindow.contentView)
        root.layoutSubtreeIfNeeded()
        let path = try XCTUnwrap(view("compress.sourcePath", in: root) as? NSTextField)
        XCTAssertEqual(path.stringValue, longPath)
        XCTAssertEqual(path.toolTip, longPath)
        XCTAssertTrue(path.isSelectable)
        XCTAssertTrue(path.usesSingleLineMode)
        XCTAssertEqual(path.lineBreakMode, .byTruncatingMiddle)
        let summary = try XCTUnwrap(view("compress.advancedSummary", in: root) as? NSTextField)
        XCTAssertTrue(summary.usesSingleLineMode)
        XCTAssertEqual(summary.lineBreakMode, .byTruncatingTail)
        for label in [path, summary] {
            XCTAssertLessThan(label.frame.width, label.intrinsicContentSize.width)
            XCTAssertGreaterThan(label.frame.width, 0)
            XCTAssertTrue(root.bounds.contains(label.convert(label.bounds, to: root)))
        }
        let showPassword = try XCTUnwrap(view("compress.showPassword", in: root))
        let encryptNames = try XCTUnwrap(view("compress.encryptNames", in: root))
        let showRect = root.convert(showPassword.bounds, from: showPassword)
        let encryptRect = root.convert(encryptNames.bounds, from: encryptNames)
        let verticalGap = max(showRect.minY, encryptRect.minY) - min(showRect.maxY, encryptRect.maxY)
        XCTAssertGreaterThanOrEqual(verticalGap, 0)
        XCTAssertLessThanOrEqual(verticalGap, 12.0,
                                 "Right-column encryption checkboxes must keep compact spacing without bottom-tie stretching")
        XCTAssertNil(showPassword.enclosingScrollView)
        let slider = try XCTUnwrap(view("compress.levelSlider", in: root) as? NSSlider)
        XCTAssertGreaterThan(slider.bounds.width, 0)
        XCTAssertTrue(root.bounds.contains(slider.convert(slider.bounds, to: root)))
        let browse = try XCTUnwrap(view("compress.browseButton", in: root) as? NSButton)
        XCTAssertLessThan(path.convert(path.bounds, to: root).maxX, browse.convert(browse.bounds, to: root).maxX)
    }

    private func makeSourceFile(named fileName: String) throws -> URL {
        let directory = try makeTemporaryDirectory(named: "compress-prefs")
        let fileURL = directory.appendingPathComponent(fileName)
        try Data("hello shichizip".utf8).write(to: fileURL)
        return fileURL
    }
}
