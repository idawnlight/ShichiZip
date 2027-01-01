import AppKit
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class PasswordFieldTests: XCTestCase {
    func testVisibilityChangesPreserveValuesAndWhitespace() {
        let field = SZPasswordField(value: "", placeholder: "", accessibilityIdentifier: "password")
        field.visibleField.stringValue = " \t\n"
        field.showsPassword = true
        XCTAssertEqual(field.stringValue, " \t\n")
        field.visibleField.stringValue = "  secret  "
        field.showsPassword = false
        XCTAssertEqual(field.stringValue, "  secret  ")
    }

    func testSwitchPreservesEitherEditorsFocusSelectionAndAccessibilityTitle() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let password = SZPasswordField(value: "password", placeholder: "", accessibilityIdentifier: "password")
        let confirmation = SZPasswordField(value: "confirmation", placeholder: "", accessibilityIdentifier: "confirmation")
        let passwordLabel = NSTextField(labelWithString: "A")
        let confirmationLabel = NSTextField(labelWithString: "B")
        let grid = DialogLayout.makeFormGrid(labelWidth: 40, controlWidth: 220)
        DialogLayout.addLabeledRow(to: grid, label: passwordLabel, control: password)
        DialogLayout.addLabeledRow(to: grid, label: confirmationLabel, control: confirmation)
        window.contentView?.addSubview(grid)
        window.contentView?.layoutSubtreeIfNeeded()

        let selection = NSRange(location: 2, length: 4)
        for (focused, other) in [(password, confirmation), (confirmation, password)] {
            focused.setShowsPassword(false, moveFocus: true)
            let editor = try XCTUnwrap(focused.visibleField.currentEditor())
            XCTAssertTrue(window.firstResponder === editor)
            editor.selectedRange = selection
            for shown in [true, false] {
                password.showsPassword = shown
                confirmation.showsPassword = shown
                let currentEditor = try XCTUnwrap(focused.visibleField.currentEditor())
                XCTAssertTrue(window.firstResponder === currentEditor)
                XCTAssertEqual(currentEditor.selectedRange, selection)
                XCTAssertNil(other.visibleField.currentEditor())
                XCTAssertTrue(password.visibleField.accessibilityTitleUIElement() as? NSTextField === passwordLabel)
                XCTAssertTrue(confirmation.visibleField.accessibilityTitleUIElement() as? NSTextField === confirmationLabel)
            }
        }
        XCTAssertEqual(password.stringValue, "password")
        XCTAssertEqual(confirmation.stringValue, "confirmation")
    }

    func testLongPasswordStaysSingleLineScrollableAndMasksWhenDisabled() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let longSecret = String(repeating: "W", count: 100)
        let field = SZPasswordField(value: longSecret, placeholder: "", accessibilityIdentifier: "pwd")
        let hiddenPlain = try XCTUnwrap(field.subviews.first { $0.accessibilityIdentifier() == "pwdPlain" } as? NSTextField)
        XCTAssertTrue(hiddenPlain.stringValue.isEmpty)
        field.widthAnchor.constraint(equalToConstant: 220).isActive = true
        field.heightAnchor.constraint(equalToConstant: 24).isActive = true
        window.contentView?.addSubview(field)
        window.contentView?.layoutSubtreeIfNeeded()

        field.setShowsPassword(false, moveFocus: true)
        let secureEditor = try XCTUnwrap(field.visibleField.currentEditor() as? NSTextView)
        let endRange = NSRange(location: longSecret.utf16.count, length: 0)
        secureEditor.selectedRange = endRange
        XCTAssertLessThanOrEqual(secureEditor.frame.height, 24, "Password field editor must scroll horizontally, not wrap vertically")

        field.setShowsPassword(true, moveFocus: false)
        let plainEditor = try XCTUnwrap(field.visibleField.currentEditor() as? NSTextView)
        XCTAssertEqual(plainEditor.selectedRange, endRange)
        XCTAssertLessThanOrEqual(plainEditor.frame.height, 24)
        XCTAssertGreaterThan(plainEditor.visibleRect.minX, 0)

        // Disabling while revealed must automatically mask plaintext and restore it if re-enabled.
        field.isEnabled = false
        XCTAssertEqual(field.visibleField.accessibilityIdentifier(), "pwd")
        XCTAssertFalse(field.visibleField.isEnabled)
        XCTAssertTrue(hiddenPlain.isHidden)
        XCTAssertTrue(hiddenPlain.stringValue.isEmpty)
        XCTAssertEqual(field.stringValue, longSecret)
        field.isEnabled = true
        XCTAssertEqual(field.visibleField.accessibilityIdentifier(), "pwdPlain")
        XCTAssertEqual(field.stringValue, longSecret)

        // Hiding password must clear the hidden plain text field copy.
        field.showsPassword = false
        XCTAssertEqual(hiddenPlain.stringValue, "")
        XCTAssertEqual(field.stringValue, longSecret)
        field.stringValue = "changed"
        XCTAssertEqual(hiddenPlain.stringValue, "")
        field.showsPassword = true
        XCTAssertEqual(field.stringValue, "changed")
    }

    func testMaskingFinalizesCompositionWithoutLosingTheEditedPassword() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let field = SZPasswordField(value: "draft", placeholder: "", accessibilityIdentifier: "pwd")
        window.contentView?.addSubview(field)
        field.setShowsPassword(true, moveFocus: true)
        let plain = field.visibleField
        let editor = try XCTUnwrap(plain.currentEditor() as? NSTextView)
        editor.setMarkedText("新", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 5))
        XCTAssertTrue(editor.hasMarkedText())
        field.showsPassword = false
        XCTAssertEqual(field.stringValue, "新")
        XCTAssertTrue(plain.stringValue.isEmpty)
        let secureEditor = try XCTUnwrap(field.visibleField.currentEditor() as? NSTextView)
        XCTAssertFalse(secureEditor.hasMarkedText())
        XCTAssertEqual(secureEditor.selectedRange, NSRange(location: 1, length: 0))
    }
}
