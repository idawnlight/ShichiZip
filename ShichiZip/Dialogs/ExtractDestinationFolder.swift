import Cocoa

struct ExtractDestinationFolder: Equatable {
    var isEnabled: Bool
    var name: String

    private static let preferenceKey = "FileManager.ExtractSplitDestination"

    static var preferredIsEnabled: Bool {
        get { SZSharedUserDefaults.defaults.bool(forKey: preferenceKey, default: true) }
        set { SZSharedUserDefaults.defaults.set(newValue, forKey: preferenceKey) }
    }

    /// Used by live previews as well as submission. No filesystem access while editing.
    func lexicalDestinationURL(in baseDirectory: URL) throws(CocoaError) -> URL {
        guard isEnabled else { return baseDirectory }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSLocalizedDescriptionKey: SZL10n.string("app.fileManager.enterFolderName"),
            ])
        }
        guard trimmedName != ".", trimmedName != "..", !trimmedName.contains("/"), !trimmedName.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [NSFilePathErrorKey: trimmedName])
        }
        return baseDirectory.appending(component: trimmedName, directoryHint: .isDirectory)
    }

    func destinationURL(in baseDirectory: URL) throws(CocoaError) -> URL {
        let destinationURL = try lexicalDestinationURL(in: baseDirectory)
        if isEnabled, FileManager.default.szExistingItemKind(at: destinationURL) == .nonDirectory {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destinationURL.path])
        }
        return destinationURL
    }
}

@MainActor
final class ExtractDestinationFolderControl: NSObject, NSTextFieldDelegate {
    let view = NSStackView()
    var onChange: (() -> Void)?

    private let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))

    var value: ExtractDestinationFolder {
        ExtractDestinationFolder(isEnabled: checkbox.state == .on, name: nameField.stringValue)
    }

    init(value: ExtractDestinationFolder, accessibilityPrefix: String) {
        super.init()

        checkbox.translatesAutoresizingMaskIntoConstraints = false
        checkbox.target = self
        checkbox.action = #selector(toggled(_:))
        checkbox.state = value.isEnabled ? .on : .off
        checkbox.toolTip = SZL10n.string("app.extract.createSeparateFolder")
        checkbox.setAccessibilityLabel(SZL10n.string("app.extract.createSeparateFolder"))
        checkbox.setAccessibilityIdentifier(accessibilityPrefix + ".splitDestination")
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        checkbox.setContentCompressionResistancePriority(.required, for: .vertical)

        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.placeholderString = "Archive"
        nameField.stringValue = value.name
        nameField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        nameField.delegate = self
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameField.setContentCompressionResistancePriority(.required, for: .vertical)
        nameField.setContentHuggingPriority(.required, for: .vertical)
        nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        nameField.setAccessibilityIdentifier(accessibilityPrefix + ".splitName")

        view.translatesAutoresizingMaskIntoConstraints = false
        view.orientation = .horizontal
        view.alignment = .centerY
        view.spacing = 6
        view.distribution = .fill
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        view.addArrangedSubview(checkbox)
        view.addArrangedSubview(nameField)
        view.heightAnchor.constraint(equalTo: nameField.heightAnchor).isActive = true
        updateNameField()
    }

    func controlTextDidChange(_: Notification) {
        onChange?()
    }

    @objc private func toggled(_: Any?) {
        updateNameField()
        onChange?()
    }

    private func updateNameField() {
        let enabled = checkbox.state == .on
        nameField.isEnabled = enabled
        nameField.alphaValue = enabled ? 1.0 : 0.55
    }
}
