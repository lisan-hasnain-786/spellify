import AppKit
import SpellifyCore

/// View and edit the personal word list.
@MainActor
public final class WordListWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let dictionary: PersonalDictionary
    let table: KeyTableView = Layout.table(label: "My words")
    let input = NSTextField()
    private(set) var addButton: KeyButton!
    private(set) var removeButton: KeyButton!
    private(set) var doneButton: KeyButton!
    let status = NSTextField(labelWithString: "")

    public init(dictionary: PersonalDictionary) {
        self.dictionary = dictionary
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Spellify: my word list"
        window.isFloatingPanel = true
        window.level = .modalPanel
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 340)
        super.init(window: window)

        window.delegate = self
        table.dataSource = self
        table.delegate = self
        table.onDelete = { [weak self] in self?.remove(nil) }
        input.placeholderString = "New word"
        input.setAccessibilityLabel("New word")
        input.target = self
        input.action = #selector(add(_:))
        input.cell?.sendsActionOnEndEditing = false
        addButton = Layout.button("Add", target: self, action: #selector(add(_:)))
        removeButton = Layout.button("Remove", target: self, action: #selector(remove(_:)))
        doneButton = Layout.button("Done", target: self, action: #selector(done(_:)))
        doneButton.keyEquivalent = "\u{1b}"

        let buttons = NSStackView(views: [removeButton, doneButton])
        Layout.fill(window, with: [
            Layout.label("My words (never flagged)"), Layout.scroll(table, minHeight: 180),
            Layout.label("New word"), input, addButton, status, buttons,
        ])
        let order: [NSView] = [table, input, addButton, removeButton, doneButton]
        for (index, view) in order.enumerated() { view.nextKeyView = order[(index + 1) % order.count] }
        window.initialFirstResponder = input
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public func present() {
        dictionary.load()
        reload()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(input)
    }

    private func reload() {
        table.reloadData()
        removeButton.isEnabled = table.selectedRow >= 0
        let count = dictionary.words.count
        status.stringValue = "\(count) word\(count == 1 ? "" : "s")"
    }

    @objc func add(_ sender: Any?) {
        let word = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        do {
            let added = try dictionary.add(word)
            input.stringValue = ""
            reload()
            Layout.announce(added ? "Added \(word)." : "\(word) is already in your list.")
        } catch {
            show(error)
        }
    }

    @objc func remove(_ sender: Any?) {
        let row = table.selectedRow
        guard dictionary.words.indices.contains(row) else { return }
        let word = dictionary.words[row]
        do {
            try dictionary.remove(word)
            table.deselectAll(nil)
            reload()
            if !dictionary.words.isEmpty {
                table.selectRowIndexes([min(row, dictionary.words.count - 1)], byExtendingSelection: false)
                window?.makeFirstResponder(table)
            } else {
                window?.makeFirstResponder(input)
            }
            Layout.announce("Removed \(word).")
        } catch {
            show(error)
        }
    }

    /// Opened from the menu bar, there is no other window to go back to,
    /// so give the keyboard back to the app the user came from.
    public func windowWillClose(_ notification: Notification) {
        if Self.isLastWindow(window) { NSApp.hide(nil) }
    }

    static func isLastWindow(_ closing: NSWindow?) -> Bool {
        !NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.canBecomeKey }
    }

    @objc private func done(_ sender: Any?) { window?.close() }

    private func show(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Your word list could not be saved"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { dictionary.words.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        Layout.cell(dictionary.words[row])
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        removeButton.isEnabled = table.selectedRow >= 0
    }
}
