import AppKit

@MainActor
enum ArchiveUpdateEncryptionDialog {
    static func runModal(forArchive archivePath: String, defaultEncryption: SZEncryptionMethod) -> SZArchiveUpdateEncryption? {
        let controller = ContentController(archivePath: archivePath, defaultEncryption: defaultEncryption)
        let detailsWell = SZDetailsWellView(
            rows: [
                SZDetailRow(label: SZL10n.string("compress.archive"),
                            value: archivePath,
                            monospaced: true),
            ],
            maxWidth: 460,
        )
        let dialog = SZModalDialogController(
            style: .password,
            title: SZL10n.string("app.archive.updateEncryption.title", (archivePath as NSString).lastPathComponent),
            message: nil,
            subtitleView: nil,
            detailsView: detailsWell,
            actions: [
                SZDialogAction(title: SZL10n.string("common.cancel"), roles: .cancel),
                SZDialogAction(title: SZL10n.string("common.ok"), roles: .default),
            ],
            accessoryView: controller.view,
            footerAccessoryView: nil,
            preferredFirstResponder: controller.preferredFirstResponder,
        )
        var result: SZArchiveUpdateEncryption?
        dialog.shouldFinishHandler = { buttonIndex in
            guard buttonIndex == 1 else { return true }
            let selection = SZArchiveUpdateEncryption(encryption: controller.selectedEncryption,
                                                      password: controller.password)
            do {
                try selection.validate()
                result = selection
                return true
            } catch {
                szPresentError(error, for: dialog.window)
                return false
            }
        }
        defer { dialog.shouldFinishHandler = nil }
        return dialog.runModal() == 1 ? result : nil
    }

    @MainActor
    private final class ContentController: NSObject {
        let view: NSView
        private let encryptionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        private let passwordField: SZPasswordField
        private let showPasswordCheckbox: NSButton

        var selectedEncryption: SZEncryptionMethod {
            guard let item = encryptionPopup.selectedItem,
                  let method = SZEncryptionMethod(rawValue: item.tag)
            else {
                return .none
            }
            return method
        }

        var password: String? {
            selectedEncryption == .none ? nil : passwordField.stringValue
        }

        var preferredFirstResponder: NSView? {
            selectedEncryption == .none ? encryptionPopup : passwordField.visibleField
        }

        init(archivePath _: String, defaultEncryption: SZEncryptionMethod) {
            let encryptionLabelTitle = SZL10n.string("compress.encryptionMethod")
            let passwordLabelTitle = SZL10n.colonLabel("password.password")
            let labelWidth = min(140, max(DialogLayout.measureLabelWidth(encryptionLabelTitle),
                                          DialogLayout.measureLabelWidth(passwordLabelTitle)))
            let minControlWidth: CGFloat = 256

            passwordField = SZPasswordField(value: "",
                                            placeholder: SZL10n.string("password.password"),
                                            accessibilityIdentifier: "archiveUpdateEncryption.password")
            showPasswordCheckbox = NSButton(checkboxWithTitle: SZL10n.string("password.showPassword"),
                                            target: nil,
                                            action: nil)
            view = NSView()
            super.init()

            let choices = [
                CompressDialogController.Option(title: SZL10n.string("app.archive.updateEncryption.none"),
                                                value: SZEncryptionMethod.none),
            ] + CompressDialogController.encryptionOptions(for: .formatZip)

            encryptionPopup.translatesAutoresizingMaskIntoConstraints = false
            encryptionPopup.setContentCompressionResistancePriority(.required, for: .vertical)
            encryptionPopup.setContentHuggingPriority(.required, for: .vertical)
            for option in choices {
                encryptionPopup.addItem(withTitle: option.title)
                encryptionPopup.lastItem?.tag = option.value.rawValue
            }
            encryptionPopup.selectItem(withTag: defaultEncryption.rawValue)
            encryptionPopup.target = self
            encryptionPopup.action = #selector(encryptionChanged(_:))
            encryptionPopup.setAccessibilityIdentifier("archiveUpdateEncryption.encryption")
            encryptionPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: minControlWidth).isActive = true

            passwordField.widthAnchor.constraint(greaterThanOrEqualToConstant: minControlWidth).isActive = true

            showPasswordCheckbox.translatesAutoresizingMaskIntoConstraints = false
            showPasswordCheckbox.setContentCompressionResistancePriority(.required, for: .vertical)
            showPasswordCheckbox.target = self
            showPasswordCheckbox.action = #selector(showPasswordToggled(_:))
            showPasswordCheckbox.setAccessibilityIdentifier("archiveUpdateEncryption.showPassword")

            let grid = DialogLayout.makeFormGrid(labelWidth: labelWidth)
            DialogLayout.addLabeledRow(to: grid,
                                       label: DialogLayout.makeFormLabel(encryptionLabelTitle, maxWidth: labelWidth),
                                       control: encryptionPopup)
            DialogLayout.addLabeledRow(to: grid,
                                       label: DialogLayout.makeFormLabel(passwordLabelTitle, maxWidth: labelWidth),
                                       control: passwordField)
            let checkboxRow = grid.addRow(with: [NSGridCell.emptyContentView, showPasswordCheckbox])
            checkboxRow.topPadding = -2

            view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(grid)
            NSLayoutConstraint.activate([
                view.widthAnchor.constraint(greaterThanOrEqualToConstant: labelWidth + 10 + minControlWidth),
                grid.topAnchor.constraint(equalTo: view.topAnchor),
                grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                encryptionPopup.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
                passwordField.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            ])

            refreshAvailability(moveFocusToPassword: false)
        }

        @objc private func encryptionChanged(_: Any?) {
            refreshAvailability(moveFocusToPassword: true)
        }

        @objc private func showPasswordToggled(_: Any?) {
            passwordField.setShowsPassword(showPasswordCheckbox.state == .on, moveFocus: true)
        }

        private func refreshAvailability(moveFocusToPassword: Bool) {
            let enabled = selectedEncryption != .none
            passwordField.isEnabled = enabled
            showPasswordCheckbox.isEnabled = enabled
            if moveFocusToPassword, enabled, let window = view.window {
                window.makeFirstResponder(passwordField.visibleField)
            }
        }
    }
}
