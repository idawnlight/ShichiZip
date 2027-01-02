import AppKit

enum SZDialogStyle {
    case informational, warning, critical, password, prompt, form

    struct Metrics {
        let minWidth: CGFloat
        let baseColumnWidth: CGFloat
        let maxColumnWidth: CGFloat
        let horizontalInset: CGFloat
        let titleFontSize: CGFloat
        let messageFontSize: CGFloat
        let bodySpacing: CGFloat
        let footerSpacing: CGFloat
        let hasIcon: Bool
        let topInset: CGFloat = 20
        let bottomInset: CGFloat = 18
    }

    var metrics: Metrics {
        switch self {
        case .form:
            Metrics(minWidth: 440, baseColumnWidth: 520, maxColumnWidth: 760, horizontalInset: 24,
                    titleFontSize: 19, messageFontSize: 12.5, bodySpacing: 14, footerSpacing: 14, hasIcon: false)
        case .prompt:
            Metrics(minWidth: 400, baseColumnWidth: 460, maxColumnWidth: 580, horizontalInset: 22,
                    titleFontSize: 15.5, messageFontSize: 13, bodySpacing: 12, footerSpacing: 16, hasIcon: false)
        default:
            Metrics(minWidth: 440, baseColumnWidth: 520, maxColumnWidth: 640, horizontalInset: 20,
                    titleFontSize: 15.5, messageFontSize: 13, bodySpacing: 12, footerSpacing: 18, hasIcon: true)
        }
    }

    @MainActor
    func symbolImage(pointSize: CGFloat? = nil) -> NSImage? {
        let symbol: String
        let palette: [NSColor]
        switch self {
        case .warning:
            symbol = "exclamationmark.triangle.fill"
            palette = [.black, .systemOrange]
        case .critical:
            symbol = "xmark.octagon.fill"
            palette = [.white, .systemRed]
        case .password:
            symbol = "lock.fill"
            palette = [.secondaryLabelColor]
        default:
            symbol = "info.circle.fill"
            palette = [.white, .controlAccentColor]
        }
        let size = NSImage.SymbolConfiguration(pointSize: pointSize ?? (self == .password ? 28 : 29), weight: .medium)
        let configuration = size.applying(.init(paletteColors: palette))
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }
}

struct SZDialogActionRole: OptionSet {
    let rawValue: Int
    static let `default` = Self(rawValue: 1 << 0)
    static let cancel = Self(rawValue: 1 << 1)
    static let destructive = Self(rawValue: 1 << 2)
}

struct SZDialogAction {
    enum Placement { case leading, trailing }

    let title: String
    let roles: SZDialogActionRole
    let placement: Placement
    /// Visual order within this group. The action's original index remains its result and tag.
    let order: Int

    init(title: String, roles: SZDialogActionRole, placement: Placement = .trailing, order: Int = 0) {
        self.title = title
        self.roles = roles
        self.placement = placement
        self.order = order
    }

    static func minimumButtonWidth(count: Int) -> CGFloat { count >= 5 ? 64 : 74 }
}

@MainActor
private final class ModalDialogWindow: NSWindow {
    weak var cancelButton: NSButton?

    override func orderOut(_ sender: Any?) {
        // Direct orderOut bypasses windowWillClose. Dismissal itself orders the window out.
        if isVisible, let dialog = windowController as? SZModalDialogController, !dialog.isClosingOrCompleted {
            dialog.cancelModalPresentation()
            return
        }
        super.orderOut(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Escape, Return and keypad Enter belong to the input method while composing.
        if modifiers.isEmpty, [53, 36, 76].contains(event.keyCode),
           (firstResponder as? NSTextView)?.hasMarkedText() == true
        {
            return false
        }
        if (modifiers.isEmpty && event.charactersIgnoringModifiers == "\u{1b}")
            || (modifiers == .command && event.charactersIgnoringModifiers == ".")
        {
            cancelOperation(nil)
            return true
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w",
           styleMask.contains(.closable), sheetParent == nil
        {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_: Any?) {
        if let cancelButton, cancelButton.isEnabled {
            cancelButton.performClick(nil)
        } else {
            NSSound.beep()
        }
    }
}

@MainActor
final class SZModalDialogController: NSWindowController, NSWindowDelegate {
    enum MessagePosition { case header, afterDetails }

    typealias Completion = @MainActor (Int) -> Void
    var shouldFinishHandler: (@MainActor (Int) -> Bool)?
    var didCloseHandler: (@MainActor () -> Void)?

    private let buttons: [NSButton]
    let cancelButtonIndex: Int
    private let preferredFirstResponder: NSView?
    private let initialSelectionRange: NSRange?
    private var selectedButtonIndex: Int?
    private(set) var isValidating = false
    private(set) weak var presentationParent: NSWindow?
    private var didActivateInitialFirstResponder = false
    private var completionHandler: Completion?
    private var selfRetainer: SZModalDialogController?

    var isClosingOrCompleted: Bool {
        selectedButtonIndex != nil
    }

    init(style: SZDialogStyle,
         title: String,
         closable: Bool = false,
         message: String? = nil,
         messagePosition: MessagePosition = .afterDetails,
         customIcon: NSImage? = nil,
         subtitleView: NSView? = nil,
         detailsView: NSView? = nil,
         actions: [SZDialogAction],
         accessoryView: NSView? = nil,
         footerAccessoryView: NSView? = nil,
         preferredFirstResponder: NSView? = nil,
         initialSelectionRange: NSRange? = nil)
    {
        func index(for role: SZDialogActionRole) -> Int {
            precondition(actions.count(where: { $0.roles.contains(role) }) == 1,
                         "A dialog requires one default action and one cancel action")
            return actions.firstIndex { $0.roles.contains(role) }!
        }
        let defaultButtonIndex = index(for: .default)
        cancelButtonIndex = index(for: .cancel)
        self.preferredFirstResponder = preferredFirstResponder
        self.initialSelectionRange = initialSelectionRange
        let minWidth = SZDialogAction.minimumButtonWidth(count: actions.count)
        buttons = actions.enumerated().map { index, action in
            let button = NSButton(title: action.title, target: nil, action: #selector(buttonClicked(_:)))
            button.translatesAutoresizingMaskIntoConstraints = false
            button.bezelStyle = .rounded
            button.tag = index
            button.hasDestructiveAction = action.roles.contains(.destructive)
            button.setAccessibilityIdentifier("modal.button.\(index)")
            button.setContentCompressionResistancePriority(.required, for: .vertical)
            button.setContentHuggingPriority(.required, for: .vertical)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth).isActive = true
            return button
        }

        let usesStandardTitlebar = style == .form || closable
        let window = ModalDialogWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
                                       styleMask: usesStandardTitlebar ? [.titled, .closable] : [.titled, .fullSizeContentView],
                                       backing: .buffered, defer: false)
        if SZSharedUserDefaults.isTesting { window.isRestorable = false }
        super.init(window: window)
        window.title = AppBuildInfo.appDisplayName()
        if !usesStandardTitlebar {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
        }
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        for button in buttons { button.target = self }
        let content = ModalDialogContentController(style: style, title: title, message: message, messagePosition: messagePosition,
                                                   customIcon: customIcon, subtitleView: subtitleView,
                                                   detailsView: detailsView, accessoryView: accessoryView,
                                                   actions: actions, buttons: buttons, footerAccessory: footerAccessoryView)
        window.contentViewController = content
        window.defaultButtonCell = buttons[defaultButtonIndex].cell as? NSButtonCell
        window.cancelButton = buttons[cancelButtonIndex]
        window.initialFirstResponder = preferredFirstResponder
        window.setContentSize(content.preferredContentSize)
        content.view.layoutSubtreeIfNeeded()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setButtonEnabled(_ enabled: Bool, at index: Int) {
        guard buttons.indices.contains(index) else { return }
        buttons[index].isEnabled = enabled
    }

    private func activatePreferredFirstResponder() {
        guard let window, let preferredFirstResponder, !didActivateInitialFirstResponder else { return }
        didActivateInitialFirstResponder = true
        let field = preferredFirstResponder as? NSTextField
        // Attaching a sheet can already have activated its field editor. Do not select it twice.
        if field?.currentEditor() == nil { window.makeFirstResponder(preferredFirstResponder) }
        if let initialSelectionRange, let editor = field?.currentEditor() {
            editor.selectedRange = initialSelectionRange
            editor.scrollRangeToVisible(NSRange(location: NSMaxRange(initialSelectionRange), length: 0))
            (field as? SZPromptTextField)?.armInitialSelectionProtection(initialSelectionRange)
        }
    }

    func windowDidBecomeKey(_: Notification) {
        activatePreferredFirstResponder()
    }

    @objc private func buttonClicked(_ sender: NSButton) {
        finish(withButtonIndex: sender.tag)
    }

    func finish(withButtonIndex index: Int) {
        guard let window, !isClosingOrCompleted, !isValidating,
              buttons.indices.contains(index), buttons[index].isEnabled,
              window.attachedSheet == nil || index == cancelButtonIndex else { return }
        isValidating = true
        if index != cancelButtonIndex, let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
        }
        let accepted = shouldFinishHandler?(index) ?? true
        isValidating = false
        guard accepted, !isClosingOrCompleted else { return }
        dismiss(with: index)
    }

    /// A forced close or task cancellation must not be vetoed by a disabled button or validation.
    func cancelModalPresentation() {
        dismiss(with: cancelButtonIndex)
    }

    private static func unwindSheets(of window: NSWindow) {
        for child in window.sheets {
            if let modal = child.windowController as? SZModalDialogController {
                modal.cancelModalPresentation()
            } else {
                unwindSheets(of: child)
                window.endSheet(child, returnCode: .cancel)
            }
        }
    }

    private func dismiss(with index: Int) {
        guard let window, !isClosingOrCompleted else { return }
        selectedButtonIndex = index
        if index == cancelButtonIndex {
            if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() {
                editor.inputContext?.discardMarkedText()
            }
        } else {
            // Do not resign an invalid editor: the user must be able to correct it in place.
            window.endEditing(for: nil)
        }
        Self.unwindSheets(of: window)
        let response = NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.OK.rawValue + index)
        if let parent = presentationParent, parent.sheets.contains(window) {
            // AppKit calls the beginSheet completion *inside* endSheet, before detaching.
            parent.endSheet(window, returnCode: response)
        } else if NSApp.modalWindow === window {
            NSApp.stopModal(withCode: response)
        }
        if window.isVisible { window.orderOut(nil) }
        deliverResult()
    }

    private func deliverResult() {
        if let presentationParent {
            NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: presentationParent)
        }
        shouldFinishHandler = nil
        let closeHook = didCloseHandler
        didCloseHandler = nil
        let completion = completionHandler
        completionHandler = nil
        defer { selfRetainer = nil }
        closeHook?()
        completion?(selectedButtonIndex ?? cancelButtonIndex)
    }

    func windowWillClose(_: Notification) {
        cancelModalPresentation()
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        finish(withButtonIndex: cancelButtonIndex)
        return false
    }

    private func beginPresentation(_ completionHandler: @escaping Completion) -> NSWindow? {
        guard let window, !isClosingOrCompleted, self.completionHandler == nil else {
            completionHandler(selectedButtonIndex ?? cancelButtonIndex)
            return nil
        }
        selfRetainer = self
        self.completionHandler = completionHandler
        return window
    }

    func beginSheetModal(for parent: NSWindow, completionHandler: @escaping Completion) {
        guard let window = beginPresentation(completionHandler) else { return }
        presentationParent = parent
        NotificationCenter.default.addObserver(self, selector: #selector(parentWillClose(_:)),
                                               name: NSWindow.willCloseNotification, object: parent)
        parent.beginSheet(window) { [weak self] _ in
            // An external endSheet has no caller in dismiss(with:) to deliver the result.
            guard let self, !isClosingOrCompleted else { return }
            selectedButtonIndex = cancelButtonIndex
            if let window = self.window { Self.unwindSheets(of: window) }
            szAfterModalEvent {
                if self.window?.isVisible == true { self.window?.orderOut(nil) }
                self.deliverResult()
            }
        }
        if parent.attachedSheet === window {
            activatePreferredFirstResponder()
        }
    }

    @objc private func parentWillClose(_: Notification) {
        cancelModalPresentation()
    }

    private func orderFront(_ window: NSWindow) {
        window.center()
        window.makeKeyAndOrderFront(nil)
        activatePreferredFirstResponder()
    }

    func presentStandaloneWindow(completionHandler: @escaping Completion) {
        guard let window = beginPresentation(completionHandler) else { return }
        orderFront(window)
    }

    func runModal() -> Int {
        guard let window, !isClosingOrCompleted else { return selectedButtonIndex ?? cancelButtonIndex }
        orderFront(window)
        NSApp.runModal(for: window)
        cancelModalPresentation()
        return selectedButtonIndex ?? cancelButtonIndex
    }
}

@MainActor
private final class ModalDialogContentController: NSViewController {
    private static let maxDetailsHeight: CGFloat = 240
    private let body: NSStackView
    private let maxColumnWidth: CGFloat

    init(style: SZDialogStyle, title: String, message: String?, messagePosition: SZModalDialogController.MessagePosition,
         customIcon: NSImage?, subtitleView: NSView?, detailsView: NSView?, accessoryView: NSView?,
         actions: [SZDialogAction], buttons: [NSButton], footerAccessory: NSView?)
    {
        let metrics = style.metrics
        let iconSize = Self.iconSize(for: customIcon)
        let footer = Self.makeFooter(actions: actions, buttons: buttons, accessory: footerAccessory)
        let footerColumnWidth = ceil(footer.fittingSize.width) - (metrics.hasIcon ? iconSize.width + 16 : 0)
        let titleWidth = min(metrics.maxColumnWidth, DialogLayout.measureLabelWidth(title, size: metrics.titleFontSize, weight: .bold))
        maxColumnWidth = min(metrics.maxColumnWidth,
                             max(metrics.baseColumnWidth, titleWidth, footerColumnWidth,
                                 ceil(accessoryView?.fittingSize.width ?? 0), ceil(detailsView?.fittingSize.width ?? 0)))
        body = DialogLayout.vStack([], spacing: metrics.bodySpacing)
        super.init(nibName: nil, bundle: nil)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: metrics.minWidth, height: 200))
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(body)
        let titleLabel = makeLabel(title, size: metrics.titleFontSize, bold: true, primary: true)
        // Preserve the natural width across the initial narrow layout, but yield to fixed-width forms.
        let titleMinimum = titleLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: titleWidth)
        titleMinimum.priority = .defaultHigh
        titleMinimum.isActive = true
        let header = DialogLayout.vStack([titleLabel], spacing: 5)
        let messageFollowsDetails = metrics.hasIcon && detailsView != nil && messagePosition == .afterDetails
        if let subtitleView {
            subtitleView.translatesAutoresizingMaskIntoConstraints = false
            header.addArrangedSubview(subtitleView)
            if style == .form {
                subtitleView.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true
            }
        }
        addFullWidth(header)
        if let detailsView { addFullWidth(detailsView) }
        let messageStack = messageFollowsDetails ? body : header
        let messageLabel: NSTextField?
        if let message, !message.isEmpty {
            let label = makeLabel(message, size: metrics.messageFontSize, bold: false, primary: messageFollowsDetails)
            messageStack.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: messageStack.widthAnchor).isActive = true
            messageLabel = label
        } else {
            messageLabel = nil
        }
        if let accessoryView { addFullWidth(accessoryView) }

        var constraints = [
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: metrics.minWidth),
            body.topAnchor.constraint(equalTo: container.topAnchor, constant: metrics.topInset),
            body.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -metrics.horizontalInset),
        ]
        if metrics.hasIcon {
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.image = customIcon ?? style.symbolImage()
            if customIcon != nil { icon.imageScaling = .scaleProportionallyUpOrDown }
            container.addSubview(icon)
            constraints += [
                icon.topAnchor.constraint(equalTo: container.topAnchor, constant: metrics.topInset),
                icon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: metrics.horizontalInset),
                icon.widthAnchor.constraint(equalToConstant: iconSize.width),
                icon.heightAnchor.constraint(equalToConstant: iconSize.height),
                container.bottomAnchor.constraint(greaterThanOrEqualTo: icon.bottomAnchor, constant: metrics.bottomInset),
                body.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 16),
            ]
        } else {
            constraints.append(body.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: metrics.horizontalInset))
        }
        if style == .form {
            if footerAccessory != nil { addFullWidth(DialogLayout.makeHorizontalSeparator()) }
            addFullWidth(footer)
            constraints.append(body.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -metrics.bottomInset))
        } else {
            container.addSubview(footer)
            constraints += [
                footer.topAnchor.constraint(equalTo: body.bottomAnchor, constant: metrics.footerSpacing),
                footer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: metrics.horizontalInset),
                footer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -metrics.horizontalInset),
                footer.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -metrics.bottomInset),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        view = container
        preferredContentSize = measureContent(detailsView: detailsView, messageLabel: messageLabel, messageStack: messageStack)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func addFullWidth(_ item: NSView) {
        item.translatesAutoresizingMaskIntoConstraints = false
        body.addArrangedSubview(item)
        item.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
    }

    private static func iconSize(for image: NSImage?) -> NSSize {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return NSSize(width: 32, height: 32) }
        return NSSize(width: min(48, max(28, ceil(size.width))), height: min(48, max(28, ceil(size.height))))
    }

    private func makeLabel(_ text: String, size: CGFloat, bold: Bool, primary: Bool) -> NSTextField {
        let label = DialogLayout.makeWrappingLabel(text, maxWidth: maxColumnWidth, size: size,
                                                   weight: bold ? .bold : .regular,
                                                   color: primary ? .labelColor : .secondaryLabelColor,
                                                   selectable: !bold)
        label.maximumNumberOfLines = 0
        label.setAccessibilityIdentifier(bold ? "modal.title" : "modal.message")
        if bold { label.widthAnchor.constraint(lessThanOrEqualToConstant: maxColumnWidth).isActive = true }
        return label
    }

    private static func makeFooter(actions: [SZDialogAction], buttons: [NSButton], accessory: NSView?) -> NSView {
        func group(_ placement: SZDialogAction.Placement) -> NSStackView {
            let ordered = buttons.filter { actions[$0.tag].placement == placement }
                .sorted { actions[$0.tag].order < actions[$1.tag].order }
            let stack = DialogLayout.hStack(ordered, spacing: 8)
            stack.setContentHuggingPriority(.required, for: .horizontal)
            stack.setContentCompressionResistancePriority(.required, for: .horizontal)
            return stack
        }
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let trailing = group(.trailing)
        row.addSubview(trailing)
        NSLayoutConstraint.activate([
            trailing.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            trailing.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            trailing.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
            trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor),
        ])
        let leading = actions.contains { $0.placement == .leading } ? group(.leading) : accessory
        if let leading {
            leading.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(leading)
            NSLayoutConstraint.activate([
                leading.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                leading.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                leading.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
                leading.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
                leading.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -16),
            ])
        } else {
            trailing.leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor).isActive = true
        }
        return row
    }

    /// Resolve the column width before measuring wrapped text. Only read-only text and
    /// details get viewports; form controls, the title and footer keep their fitting heights.
    private func measureContent(detailsView: NSView?, messageLabel: NSTextField?, messageStack: NSStackView) -> NSSize {
        let width = ceil(view.fittingSize.width)
        let widthPin = view.widthAnchor.constraint(equalToConstant: width)
        widthPin.isActive = true
        defer { widthPin.isActive = false }
        view.frame.size.width = width
        view.layoutSubtreeIfNeeded()
        wrapLongContent(detailsView, in: body, identifier: "modal.details")
        wrapLongContent(messageLabel, in: messageStack, identifier: "modal.messageScroll")
        view.layoutSubtreeIfNeeded()
        return NSSize(width: width, height: ceil(view.fittingSize.height))
    }

    private func wrapLongContent(_ content: NSView?, in stack: NSStackView, identifier: String) {
        guard let content, !(content is NSScrollView),
              let index = stack.arrangedSubviews.firstIndex(of: content) else { return }
        let pin = content.widthAnchor.constraint(equalToConstant: stack.bounds.width)
        pin.isActive = true
        let height = content.fittingSize.height
        pin.isActive = false
        guard height > Self.maxDetailsHeight else { return }
        stack.removeArrangedSubview(content)
        content.removeFromSuperview()
        let scroll = DialogLayout.verticalScrollView(for: content, height: Self.maxDetailsHeight)
        scroll.setAccessibilityIdentifier(identifier)
        stack.insertArrangedSubview(scroll, at: index)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
}
