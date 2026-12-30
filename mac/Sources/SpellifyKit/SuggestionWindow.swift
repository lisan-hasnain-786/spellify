import AppKit
import SpellifyCore

/// The window Control+Command+Shift+S opens: the corrected text, each suggestion, Accept and Cancel.
@MainActor
public final class SuggestionWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource,
    NSTableViewDelegate, NSTextViewDelegate {

    public var onAccept: ((String) -> Void)?
    public var onCancel: (() -> Void)?
    /// Returns false if the word could not be saved.
    public var onAddWord: ((String) -> Bool)?
    public var onShowWordList: (() -> Void)?
    /// Called when the user picks another part of the text in the "Check" menu.
    public var onChangeScope: ((CheckScope) -> Void)?

    public private(set) var originalText: String
    /// The part of the text being checked, or nil if there is no choice, as with a selection.
    public private(set) var checking: CheckScope?
    public private(set) var issues: [Issue]
    public private(set) var choices: [Int?]
    private var versions: [(title: String, text: String)] = []
    private var finished = false

    let summary = NSTextField(wrappingLabelWithString: "")
    let textView = FormTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 110))
    let table: KeyTableView = Layout.table(label: "Suggestions")
    let replacement = KeyPopUpButton(frame: .zero, pullsDown: false)
    let explanation = NSTextField(wrappingLabelWithString: "")
    let versionPopUp = KeyPopUpButton(frame: .zero, pullsDown: false)
    let scopePopUp = KeyPopUpButton(frame: .zero, pullsDown: false)
    private(set) var addButton: KeyButton!
    private(set) var listButton: KeyButton!
    private(set) var copyButton: KeyButton!
    private(set) var cancelButton: KeyButton!
    private(set) var acceptButton: KeyButton!

    /// The text Accept will put back.
    public var correctedText: String { textView.string }

    public init(text: String, issues: [Issue], checking: CheckScope? = nil) {
        originalText = text
        self.checking = checking
        self.issues = issues
        choices = Corrector.defaultChoices(for: issues)
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 580),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Spellify"
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.minSize = NSSize(width: 480, height: 520)
        super.init(window: window)
        window.delegate = self
        build(window)
        reload(selecting: 0)
        rebuildText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func build(_ window: NSWindow) {
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 14)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.delegate = self
        textView.setAccessibilityLabel("Corrected text")

        table.dataSource = self
        table.delegate = self
        table.onReturn = { [weak self] in self?.accept(nil) }

        replacement.target = self
        replacement.action = #selector(choose(_:))
        replacement.setAccessibilityLabel("Replace with")
        versionPopUp.target = self
        versionPopUp.action = #selector(chooseVersion(_:))
        versionPopUp.setAccessibilityLabel("Version")
        scopePopUp.target = self
        scopePopUp.action = #selector(chooseScope(_:))
        scopePopUp.setAccessibilityLabel("Check")
        scopePopUp.setAccessibilityHelp("How much of the text around the cursor to check.")
        scopePopUp.addItems(withTitles: CheckScope.allCases.map(\.title))
        selectScope()

        addButton = Layout.button("Add to My List", target: self, action: #selector(addWord(_:)))
        addButton.keyEquivalent = "d"
        addButton.keyEquivalentModifierMask = .command
        listButton = Layout.button("My List…", target: self, action: #selector(showList(_:)))
        listButton.keyEquivalent = "l"
        listButton.keyEquivalentModifierMask = .command
        copyButton = Layout.button("Copy", target: self, action: #selector(copyText(_:)))
        copyButton.keyEquivalent = "c"
        copyButton.keyEquivalentModifierMask = [.command, .shift]
        cancelButton = Layout.button("Cancel", target: self, action: #selector(cancel(_:)))
        cancelButton.keyEquivalent = "\u{1b}"
        acceptButton = Layout.button("Accept", target: self, action: #selector(accept(_:)))
        acceptButton.keyEquivalent = "\r"
        acceptButton.setAccessibilityHelp("Replaces the original text. Command Return also works.")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [listButton, copyButton, spacer, cancelButton, acceptButton])
        buttons.orientation = .horizontal

        let scopeViews: [NSView] = checking == nil ? [] : [Layout.label("Check"), scopePopUp]
        Layout.fill(window, with: [summary] + scopeViews + [
            Layout.label("Version"), versionPopUp,
            Layout.label("Corrected text"), Layout.scroll(textView, minHeight: 110),
            Layout.label("Suggestions"), Layout.scroll(table, minHeight: 130),
            Layout.label("Replace with"), replacement, explanation, addButton,
            buttons,
        ])

        let first: [NSView] = checking == nil ? [] : [scopePopUp]
        let order: [NSView] = first + [versionPopUp, textView, table, replacement, addButton, listButton, copyButton, cancelButton, acceptButton]
        for (index, view) in order.enumerated() { view.nextKeyView = order[(index + 1) % order.count] }
        window.initialFirstResponder = issues.isEmpty ? textView : table
        refreshVersions()
    }

    /// Shows the window and puts the keyboard focus on the suggestions.
    public func present() {
        guard let window else { return }
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(issues.isEmpty ? textView : table)
        Layout.announce(summary.stringValue)
        // VoiceOver stops at the outside of a list that has the keyboard before the window is ready:
        // it reads no suggestion, and stays silent on the arrow keys. Moving in again reads the row.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, NSWorkspace.shared.isVoiceOverEnabled, self.window?.firstResponder === self.table else { return }
            self.window?.makeFirstResponder(nil)
            self.window?.makeFirstResponder(self.table)
        }
    }

    /// Replaces what is being checked, after the user picks another part of the text.
    public func load(text: String, issues: [Issue], checking: CheckScope) {
        originalText = text
        self.issues = issues
        self.checking = checking
        choices = Corrector.defaultChoices(for: issues)
        versions = []
        versionPopUp.selectItem(at: 0)
        refreshVersions()
        selectScope()
        reload(selecting: 0)
        rebuildText()
        Layout.announce("Checking: \(checking.title). \(summary.stringValue)")
    }

    /// Says why another part of the text could not be checked, and keeps the current one.
    public func rejectScope(_ message: String) {
        selectScope()
        Layout.announce(message)
        summary.stringValue = message
    }

    private func selectScope() {
        if let checking, let index = CheckScope.allCases.firstIndex(of: checking) { scopePopUp.selectItem(at: index) }
    }

    @objc func chooseScope(_ sender: Any?) {
        let index = scopePopUp.indexOfSelectedItem
        guard CheckScope.allCases.indices.contains(index), CheckScope.allCases[index] != checking else { return }
        onChangeScope?(CheckScope.allCases[index])
    }

    /// Adds a whole-text alternative to the Version menu without changing the current text.
    /// `source` is the text it was made from, which may no longer be the one being checked.
    public func addVersion(title: String, text: String, for source: String? = nil) {
        guard source == nil || source == originalText, text != originalText, text != correctedText, !versions.contains(where: { $0.text == text }) else { return }
        versions.append((title, text))
        refreshVersions()
        Layout.announce("\(title) is ready in the Version menu.")
    }

    private func refreshVersions() {
        let selected = versionPopUp.titleOfSelectedItem
        versionPopUp.removeAllItems()
        for title in ["My suggestion choices", "Original text"] + versions.map(\.title) {
            versionPopUp.menu?.addItem(withTitle: title, action: nil, keyEquivalent: "")
        }
        if let selected, versionPopUp.itemTitles.contains(selected) { versionPopUp.selectItem(withTitle: selected) }
    }

    /// Removes issues for a word that has just been added to the list.
    public func removeIssues(matching word: String) {
        let key = PersonalDictionary.key(word)
        let row = table.selectedRow
        let kept = issues.indices.filter { PersonalDictionary.key(issues[$0].original) != key }
        choices = kept.map { choices[$0] }
        issues = kept.map { issues[$0] }
        versionPopUp.selectItem(at: 0)
        reload(selecting: max(0, min(row, issues.count - 1)))
        rebuildText()
        if issues.isEmpty { window?.makeFirstResponder(textView) }
    }

    private func reload(selecting row: Int) {
        let count = issues.count
        summary.stringValue = count == 0
            ? "No problems found."
            : "\(count) suggestion\(count == 1 ? "" : "s"). Press Return to accept, or Escape to cancel."
        window?.title = count == 0 ? "Spellify: no problems found" : "Spellify: \(count) suggestion\(count == 1 ? "" : "s")"
        table.reloadData()
        if count > 0 { table.selectRowIndexes([row], byExtendingSelection: false) }
        showSelection()
    }

    func rowDescription(_ index: Int) -> String {
        let issue = issues[index]
        let shown = Self.spoken(issue.original)
        if let choice = choices[index] {
            // Words rather than an arrow, so that it reads naturally in VoiceOver.
            return "\(issue.category): change \(shown) to \(Self.spoken(issue.suggestions[choice]))"
        }
        return issue.suggestions.isEmpty
            ? "\(issue.category): \(shown), no suggestion"
            : "\(issue.category): \(shown), left as it is"
    }

    /// Quotes text and names white space, which would otherwise be silent.
    static func spoken(_ text: String) -> String {
        if text.isEmpty { return "nothing" }
        if text.allSatisfy({ $0 == " " }) { return text.count == 1 ? "one space" : "\(text.count) spaces" }
        return "“\(text.replacingOccurrences(of: "\n", with: " "))”"
    }

    private func showSelection() {
        let row = table.selectedRow
        replacement.removeAllItems()
        guard issues.indices.contains(row) else {
            replacement.isEnabled = false
            addButton.isEnabled = false
            explanation.stringValue = ""
            return
        }
        let issue = issues[row]
        // Menu items are added directly because NSPopUpButton merges items with equal titles.
        for suggestion in issue.suggestions {
            replacement.menu?.addItem(withTitle: Self.spoken(suggestion), action: nil, keyEquivalent: "")
        }
        replacement.menu?.addItem(withTitle: "Leave as it is", action: nil, keyEquivalent: "")
        replacement.selectItem(at: choices[row] ?? issue.suggestions.count)
        replacement.isEnabled = true
        explanation.stringValue = issue.message
        replacement.setAccessibilityHelp(issue.message)
        addButton.isEnabled = !issue.original.contains(where: \.isWhitespace)
            && issue.original.contains(where: \.isLetter)
    }

    private func rebuildText() {
        textView.string = Corrector.apply(issues, choices: choices, to: originalText)
        updateAccept()
    }

    private func updateAccept() {
        acceptButton.isEnabled = !textView.string.utf16.elementsEqual(originalText.utf16)
    }

    // MARK: - Actions

    @objc func choose(_ sender: Any?) {
        let row = table.selectedRow
        guard issues.indices.contains(row) else { return }
        let index = replacement.indexOfSelectedItem
        choices[row] = issues[row].suggestions.indices.contains(index) ? index : nil
        versionPopUp.selectItem(at: 0)
        table.reloadData(forRowIndexes: [row], columnIndexes: [0])
        rebuildText()
    }

    @objc func chooseVersion(_ sender: Any?) {
        switch versionPopUp.indexOfSelectedItem {
        case 0: rebuildText()
        case 1: textView.string = originalText
        case let index where versions.indices.contains(index - 2): textView.string = versions[index - 2].text
        default: break
        }
        updateAccept()
    }

    @objc func accept(_ sender: Any?) {
        guard !finished, acceptButton.isEnabled else { NSSound.beep(); return }
        finished = true
        let text = correctedText
        window?.orderOut(nil)
        onAccept?(text)
    }

    @objc func cancel(_ sender: Any?) {
        guard !finished else { return }
        finished = true
        window?.orderOut(nil)
        onCancel?()
    }

    @objc func addWord(_ sender: Any?) {
        let row = table.selectedRow
        guard issues.indices.contains(row), addButton.isEnabled else { return }
        let word = issues[row].original
        guard onAddWord?(word) != false else { return }
        removeIssues(matching: word)
        Layout.announce("Added \(word) to your list. \(summary.stringValue)")
    }

    @objc private func showList(_ sender: Any?) { onShowWordList?() }

    @objc private func copyText(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(correctedText, forType: .string)
        Layout.announce("Corrected text copied.")
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel(nil)
        return false
    }

    // Escape inside the text view arrives here.
    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { cancel(nil); return true }
        return false
    }

    public func textDidChange(_ notification: Notification) { updateAccept() }

    public func numberOfRows(in tableView: NSTableView) -> Int { issues.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        Layout.cell(rowDescription(row))
    }

    public func tableViewSelectionDidChange(_ notification: Notification) { showSelection() }
}

/// Lets Command+Return accept while the text view, where Return types a new line, has the focus.
extension SuggestionWindowController {
    public func handleCommandReturn(_ event: NSEvent) -> Bool {
        guard event.window === window, event.keyCode == 36 || event.keyCode == 76,
              event.modifierFlags.contains(.command) else { return false }
        accept(nil)
        return true
    }
}
