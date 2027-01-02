import AppKit

/// App-modal panels don't drain main-actor tasks while their nested run loop is active.
func szAfterModalEvent(_ body: @escaping @MainActor @Sendable () -> Void) {
    RunLoop.main.perform(inModes: [.default, .modalPanel, .eventTracking]) {
        MainActor.assumeIsolated { body() }
    }
}

@MainActor
func szAvailableDialogHost(_ window: NSWindow?) -> NSWindow? {
    guard let window, window.isVisible, window.attachedSheet == nil else { return nil }
    if let modal = window.windowController as? SZModalDialogController, modal.isClosingOrCompleted {
        return nil
    }
    if let parent = window.sheetParent, parent.attachedSheet !== window {
        return nil
    }
    return window
}

@MainActor
func szSheetParentWindow(_ window: NSWindow?) -> NSWindow? {
    SZSettings.preferStandaloneDialogWindows ? nil : szAvailableDialogHost(window)
}

private func szErrorDetails(for error: NSError, includeTitle: Bool, includeReason: Bool) -> String {
    let title = error.localizedDescription
    var parts: [String] = includeTitle ? [title] : []
    if includeReason {
        var reason = error.localizedFailureReason
        if reason?.isEmpty ?? true, let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            reason = underlying.localizedFailureReason ?? underlying.localizedDescription
        }
        if let reason, !reason.isEmpty, !title.contains(reason) {
            parts.append(reason)
        }
    }
    if let suggestion = error.localizedRecoverySuggestion, !suggestion.isEmpty,
       !title.contains(suggestion), !parts.contains(suggestion)
    {
        parts.append(suggestion)
    }
    return parts.joined(separator: "\n\n")
}

@MainActor
func szMakeErrorDialogController(for error: Error) -> SZModalDialogController {
    let nsError = error as NSError
    let metrics = SZDialogStyle.critical.metrics
    let description = nsError.localizedDescription
    let titleProbe = DialogLayout.makeWrappingLabel(description, maxWidth: metrics.maxColumnWidth,
                                                    size: metrics.titleFontSize, weight: .bold)
    let moveDescription = titleProbe.fittingSize.height > 110
    let title = moveDescription || description.isEmpty ? SZL10n.string("column.error") : description
    let ok = SZDialogAction(title: SZL10n.string("common.ok"), roles: [.default, .cancel])
    let info = nsError.userInfo
    let path = (info[NSFilePathErrorKey] as? String) ?? (info[NSURLErrorKey] as? URL)?.path
    let issueSection: NSView?
    let pathView: NSView?
    if let issues = info[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue], !issues.isEmpty {
        pathView = if let path, !path.isEmpty {
            DialogLayout.makeWrappingLabel(path, maxWidth: DialogLayout.issueListWidth, size: 11.5,
                                           color: .secondaryLabelColor, monospaced: true, selectable: true)
        } else {
            nil
        }
        pathView?.setAccessibilityIdentifier("errorDialog.subtitlePath")
        issueSection = DialogLayout.makeIssueListSection(
            issues: issues,
            totalIssueCount: (info[SZArchiveErrorTotalIssueCountKey] as? UInt64) ?? UInt64(issues.count),
            issuesTruncated: (info[SZArchiveErrorIssuesTruncatedKey] as? Bool) ?? false,
            severity: .error,
        )
    } else {
        issueSection = nil
        pathView = if let path, !path.isEmpty {
            SZDetailsWellView(rows: [SZDetailRow(
                label: nsError.domain == SZArchiveErrorDomain ? SZL10n.string("compress.archive") : SZL10n.colonLabel("column.path"),
                value: path, monospaced: true,
            )], maxWidth: 460)
        } else {
            nil
        }
    }

    // A structured issue list replaces the generic failure reason, not recovery advice.
    let details = szErrorDetails(for: nsError, includeTitle: moveDescription, includeReason: issueSection == nil)
    return SZModalDialogController(style: .critical, title: title, message: details,
                                   detailsView: pathView, actions: [ok], accessoryView: issueSection)
}

@MainActor
func szPresentError(_ error: Error, for window: NSWindow?) {
    guard !szIsUserCancellation(error) else { return }
    szMakeErrorDialogController(for: error).presentOnHostWindow(window)
}

@MainActor
func szPresentMessage(title: String,
                      message: String = "",
                      style: SZDialogStyle = .informational,
                      for window: NSWindow?)
{
    let ok = SZL10n.string("common.ok")
    let controller = SZModalDialogController(
        style: style,
        title: title.isEmpty ? ok : title,
        message: message,
        actions: [SZDialogAction(title: ok, roles: [.default, .cancel])],
    )
    controller.presentOnHostWindow(window)
}

@MainActor
extension SZModalDialogController {
    private static func messageHost(for window: NSWindow?) -> NSWindow? {
        guard let window else { return nil }
        if let modal = window.windowController as? SZModalDialogController, modal.isClosingOrCompleted {
            return messageHost(for: modal.presentationParent)
        }
        if let parent = window.sheetParent, parent.attachedSheet !== window {
            return messageHost(for: parent)
        }
        guard window.isVisible else { return nil }
        // Only an in-flight validation may redirect a document's message to its sheet.
        // Otherwise beginSheet queues it behind the current sheet on that document.
        if let sheet = window.attachedSheet, sheet.isVisible,
           let form = sheet.windowController as? SZModalDialogController,
           form.isValidating, !form.isClosingOrCompleted
        {
            return sheet
        }
        return window
    }

    fileprivate func presentOnHostWindow(_ window: NSWindow?) {
        if !SZSettings.preferStandaloneDialogWindows, let host = Self.messageHost(for: window) {
            beginSheetModal(for: host) { _ in }
            return
        }
        _ = runModal()
    }

    func szBeginSheetOrRunModal(for window: NSWindow?,
                                completionHandler: @escaping Completion)
    {
        guard let sheetParent = szSheetParentWindow(window) else {
            completionHandler(runModal())
            return
        }

        beginSheetModal(for: sheetParent, completionHandler: completionHandler)
    }

    func szBeginSheetOrOrderFront(for window: NSWindow?, completionHandler: @escaping Completion = { _ in }) {
        if let sheetParent = szSheetParentWindow(window) {
            beginSheetModal(for: sheetParent, completionHandler: completionHandler)
        } else {
            presentStandaloneWindow(completionHandler: completionHandler)
        }
    }

    func modalResult(for window: NSWindow?) async -> Int {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    cancelModalPresentation()
                    continuation.resume(returning: cancelButtonIndex)
                    return
                }
                szBeginSheetOrRunModal(for: window) { buttonIndex in
                    continuation.resume(returning: buttonIndex)
                }
            }
        } onCancel: { [weak self] in
            szAfterModalEvent { [weak self] in self?.cancelModalPresentation() }
        }
    }
}

@MainActor
extension NSSavePanel {
    func szBeginSheetOrRunModal(for window: NSWindow?,
                                completionHandler: @escaping @MainActor @Sendable (NSApplication.ModalResponse) -> Void)
    {
        if SZSharedUserDefaults.isTesting { isRestorable = false }
        guard let sheetParent = szSheetParentWindow(window) else {
            completionHandler(runModal())
            return
        }

        beginSheetModal(for: sheetParent) { response in
            // The panel may still be attached until AppKit returns from this callback.
            szAfterModalEvent { completionHandler(response) }
        }
    }
}

@MainActor
func szBeginConfirmation(on window: NSWindow,
                         title: String,
                         message: String,
                         confirmTitle: String,
                         style: SZDialogStyle = .warning,
                         isDestructive: Bool = false,
                         detailRows: [SZDetailRow] = [],
                         completion: @escaping @MainActor @Sendable (Bool) -> Void)
{
    let detailsView: NSView? = detailRows.isEmpty
        ? nil
        : SZDetailsWellView(rows: detailRows, maxWidth: 460)
    let cancelRoles: SZDialogActionRole = isDestructive ? [.default, .cancel] : .cancel
    let confirmRoles: SZDialogActionRole = isDestructive ? .destructive : .default
    let controller = SZModalDialogController(
        style: style,
        title: title,
        message: message,
        detailsView: detailsView,
        actions: [
            SZDialogAction(title: SZL10n.string("common.cancel"), roles: cancelRoles),
            SZDialogAction(title: confirmTitle, roles: confirmRoles),
        ],
    )
    controller.szBeginSheetOrRunModal(for: window) { buttonIndex in
        completion(buttonIndex == 1)
    }
}

/// Single-line prompt field that protects its initial stem selection from one-shot post-menu
/// `selectText(nil)` overrides while preserving subsequent Select All (`⌘A`), Tab, and editing.
@MainActor
final class SZPromptTextField: NSTextField {
    private var protectedInitialSelection: NSRange?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cell?.wraps = false
        cell?.isScrollable = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func armInitialSelectionProtection(_ range: NSRange) {
        protectedInitialSelection = range.length < stringValue.utf16.count ? range : nil
    }

    override func selectText(_ sender: Any?) {
        let pending = protectedInitialSelection
        protectedInitialSelection = nil
        if sender == nil, let pending, let editor = currentEditor() as? NSTextView,
           !editor.hasMarkedText(), editor.selectedRange == pending
        {
            // The field editor is already active and has the requested selection.
            return
        }
        super.selectText(sender)
    }

    override func textDidChange(_ notification: Notification) {
        protectedInitialSelection = nil
        super.textDidChange(notification)
    }

    override func textDidEndEditing(_ notification: Notification) {
        protectedInitialSelection = nil
        super.textDidEndEditing(notification)
    }
}

/// Computes the editable basename selection range for renaming a file, preserving compound
/// archive suffixes (e.g. `.tar.zst`, `.tar.gz`, `.tar.xz`) while selecting dotfiles in full.
private let szCompoundArchiveSuffixes = [
    ".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.zstd",
    ".tar.lz4", ".tar.lz5", ".tar.lz", ".tar.lzma", ".tar.br",
    ".tar.lizard", ".tar.liz", ".tar.z",
]

private func szHasASCIICaseInsensitiveSuffix(_ utf16: String.UTF16View, suffix: String) -> Bool {
    let suffixUTF16 = suffix.utf16
    guard utf16.count >= suffixUTF16.count else { return false }
    return zip(utf16.suffix(suffixUTF16.count), suffixUTF16).allSatisfy { unit, expected in
        let lowered = (unit >= 0x41 && unit <= 0x5A) ? (unit + 0x20) : unit
        return lowered == expected
    }
}

func szFilenameStemSelectionRange(for fileName: String) -> NSRange {
    let utf16 = fileName.utf16
    guard !utf16.isEmpty else { return NSRange(location: 0, length: 0) }

    for suffix in szCompoundArchiveSuffixes where szHasASCIICaseInsensitiveSuffix(utf16, suffix: suffix) {
        let stemLength = utf16.count - suffix.utf16.count
        if stemLength > 0, !(stemLength == 1 && utf16.first == 0x2E) {
            return NSRange(location: 0, length: stemLength)
        }
    }

    if let dotIndex = utf16.lastIndex(of: 0x2E) {
        let stemLength = utf16.distance(from: utf16.startIndex, to: dotIndex)
        if stemLength > 0, stemLength < utf16.count - 1 {
            return NSRange(location: 0, length: stemLength)
        }
    }

    return NSRange(location: 0, length: utf16.count)
}

@MainActor
private final class TextInputValidationCoordinator: NSObject, NSTextFieldDelegate {
    private let initialValue: String
    private let requiresModification: Bool
    weak var dialogController: SZModalDialogController?

    init(initialValue: String, requiresModification: Bool) {
        self.initialValue = initialValue
        self.requiresModification = requiresModification
    }

    func isValid(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if requiresModification {
            return text != initialValue
        }
        return true
    }

    func applyState(for text: String) {
        dialogController?.setButtonEnabled(isValid(text), at: 1)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        applyState(for: field.stringValue)
    }
}

@MainActor
func szBeginTextInput(on window: NSWindow,
                      title: String,
                      message: String? = nil,
                      initialValue: String = "",
                      placeholder: String? = nil,
                      confirmTitle: String,
                      style: SZDialogStyle = .prompt,
                      requiresModification: Bool = false,
                      selectStemOnly: Bool = false,
                      onCommit: (@MainActor (String) throws -> Void)? = nil,
                      completion: @escaping @MainActor @Sendable (String?) -> Void)
{
    let inputField = SZPromptTextField(frame: .zero)
    inputField.stringValue = initialValue
    inputField.translatesAutoresizingMaskIntoConstraints = false
    inputField.font = .systemFont(ofSize: 13)
    inputField.placeholderString = placeholder
    inputField.setAccessibilityIdentifier("textInputPrompt.field")
    inputField.setContentCompressionResistancePriority(.init(49), for: .horizontal)
    inputField.setContentCompressionResistancePriority(.required, for: .vertical)
    inputField.setContentHuggingPriority(.required, for: .vertical)
    NSLayoutConstraint.activate([
        inputField.widthAnchor.constraint(greaterThanOrEqualToConstant: 356),
        inputField.heightAnchor.constraint(equalToConstant: 24),
    ])

    let validator = TextInputValidationCoordinator(initialValue: initialValue,
                                                   requiresModification: requiresModification)
    inputField.delegate = validator

    let controller = SZModalDialogController(
        style: style,
        title: title,
        message: message,
        actions: [
            SZDialogAction(title: SZL10n.string("common.cancel"), roles: .cancel),
            SZDialogAction(title: confirmTitle, roles: .default),
        ],
        accessoryView: inputField,
        preferredFirstResponder: inputField,
        initialSelectionRange: selectStemOnly ? szFilenameStemSelectionRange(for: initialValue) : nil,
    )
    validator.dialogController = controller
    validator.applyState(for: initialValue)

    var committedValue: String?
    controller.shouldFinishHandler = { buttonIndex in
        guard buttonIndex == 1 else { return true }
        let candidate = inputField.currentEditor()?.string ?? inputField.stringValue
        guard validator.isValid(candidate) else { return false }
        do {
            try onCommit?(candidate)
            committedValue = candidate
            return true
        } catch {
            if szIsUserCancellation(error) { return true }
            szPresentError(error, for: inputField.window)
            return false
        }
    }

    controller.szBeginSheetOrRunModal(for: window) { buttonIndex in
        completion(buttonIndex == 1 ? committedValue : nil)
    }
}
