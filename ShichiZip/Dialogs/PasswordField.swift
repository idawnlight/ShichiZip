import AppKit

/// A password editor whose secure and plain fields share a value and an accessibility title.
@MainActor
final class SZPasswordField: NSView, NSTextFieldDelegate {
    private let secureField = NSSecureTextField(frame: .zero)
    private let plainField = NSTextField(frame: .zero)
    private var isRevealed = false

    var textDidChangeHandler: (@MainActor (String) -> Void)?

    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            syncModeAndVisibility()
        }
    }

    var showsPassword: Bool {
        get { isRevealed }
        set { setShowsPassword(newValue, moveFocus: false) }
    }

    var visibleField: NSTextField {
        plainField.isHidden ? secureField : plainField
    }

    var stringValue: String {
        get { visibleField.stringValue }
        set {
            if visibleField.stringValue != newValue { visibleField.stringValue = newValue }
        }
    }

    init(value: String, placeholder: String, accessibilityIdentifier: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
        for field in [secureField, plainField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.setContentCompressionResistancePriority(.init(49), for: .horizontal)
            field.placeholderString = placeholder
            field.delegate = self
            addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: leadingAnchor),
                field.trailingAnchor.constraint(equalTo: trailingAnchor),
                field.topAnchor.constraint(equalTo: topAnchor),
                field.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        plainField.isHidden = true
        secureField.stringValue = value
        secureField.setAccessibilityIdentifier(accessibilityIdentifier)
        plainField.setAccessibilityIdentifier(accessibilityIdentifier + "Plain")
        syncModeAndVisibility()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 24)
    }

    override var firstBaselineOffsetFromTop: CGFloat { visibleField.firstBaselineOffsetFromTop }
    override var lastBaselineOffsetFromBottom: CGFloat { visibleField.lastBaselineOffsetFromBottom }

    func setShowsPassword(_ shown: Bool, moveFocus: Bool) {
        isRevealed = shown
        syncModeAndVisibility(moveFocus: moveFocus)
    }

    private func syncModeAndVisibility(moveFocus: Bool = false) {
        let previous = visibleField
        let showPlain = isEnabled && isRevealed
        let next = showPlain ? plainField : secureField
        let changed = next !== previous
        let editor = previous.currentEditor()
        let hasFocus = editor != nil && window?.firstResponder === editor
        if changed, let textView = editor as? NSTextView, textView.hasMarkedText() {
            textView.unmarkText()
        }
        let selection = hasFocus ? editor?.selectedRange : nil
        if changed {
            next.stringValue = editor?.string ?? previous.stringValue
            previous.isHidden = true
            previous.stringValue = ""
        }
        secureField.isHidden = showPlain
        secureField.isEnabled = isEnabled && !showPlain
        plainField.isHidden = !showPlain
        plainField.isEnabled = showPlain

        guard isEnabled, hasFocus ? changed : moveFocus,
              window?.makeFirstResponder(next) == true else { return }
        if let selection, let newEditor = next.currentEditor() {
            newEditor.selectedRange = selection
            newEditor.scrollRangeToVisible(selection)
        }
    }

    override func setAccessibilityLabel(_ label: String?) {
        super.setAccessibilityLabel(label)
        secureField.setAccessibilityLabel(label)
        plainField.setAccessibilityLabel(label)
    }

    override func setAccessibilityTitleUIElement(_ element: Any?) {
        super.setAccessibilityTitleUIElement(element)
        secureField.setAccessibilityTitleUIElement(element)
        plainField.setAccessibilityTitleUIElement(element)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        textDidChangeHandler?(field.stringValue)
    }
}
