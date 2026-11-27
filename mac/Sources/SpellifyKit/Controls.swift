import AppKit

// macOS only tabs to buttons when "Keyboard navigation" is switched on in System Settings.
// These controls can always be reached with Tab, whatever that setting says.

extension NSView {
    /// Moves the focus for Tab and Shift+Tab. Returns false for any other key.
    fileprivate func moveFocus(for event: NSEvent) -> Bool {
        guard event.keyCode == 48 else { return false }
        if event.modifierFlags.contains(.shift) { window?.selectPreviousKeyView(self) } else { window?.selectNextKeyView(self) }
        return true
    }
}

final class KeyButton: NSButton {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { performClick(nil); return } // Space
        if !moveFocus(for: event) { super.keyDown(with: event) }
    }

    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }

    // Return presses the button that has the focus, not the default button,
    // so that Return on Cancel never accepts a change.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, isEnabled, window?.firstResponder === self,
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            performClick(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class KeyPopUpButton: NSPopUpButton {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { performClick(nil); return } // Space opens the menu
        if !moveFocus(for: event) { super.keyDown(with: event) }
    }

    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
}

/// A text view in which Tab moves to the next control instead of typing a tab.
final class FormTextView: NSTextView {
    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(sender) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }
}

/// A table that reports Return and Delete.
final class KeyTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: if let onReturn { onReturn(); return }
        case 51, 117: if let onDelete { onDelete(); return }
        default: break
        }
        if !moveFocus(for: event) { super.keyDown(with: event) }
    }
}

@MainActor
enum Layout {
    static func label(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    static func button(_ title: String, target: AnyObject, action: Selector) -> KeyButton {
        let button = KeyButton(title: title, target: target, action: action)
        button.bezelStyle = .rounded
        return button
    }

    static func scroll(_ view: NSView, minHeight: CGFloat) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: minHeight).isActive = true
        return scroll
    }

    static func table(label: String) -> KeyTableView {
        let table = KeyTableView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 22
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setAccessibilityLabel(label)
        return table
    }

    static func cell(_ text: String) -> NSView {
        let cell = NSTableCellView()
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = text
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    static func fill(_ window: NSWindow, with views: [NSView]) {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        var constraints = [
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ]
        for view in views {
            constraints.append(view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32))
        }
        NSLayoutConstraint.activate(constraints)
    }

    /// Speaks a message through VoiceOver.
    static func announce(_ message: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}
