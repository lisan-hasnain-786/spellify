import Foundation
import SpellifyCore

/// A text field in another app, as far as macOS Accessibility can see it.
@MainActor
public protocol TextField: AnyObject {
    var role: String { get }
    var isSecure: Bool { get }
    var value: String? { get }
    var selectedText: String? { get }
    var selectedRange: NSRange? { get }
    func select(_ range: NSRange) -> Bool
    func replaceSelection(with text: String) -> Bool
    /// True if this field has the keyboard focus in its app, focusing it first if needed.
    func ensureFocus() -> Bool
}

/// Everything Spellify does to other apps. Tests substitute a fake.
@MainActor
public protocol Desktop: AnyObject {
    /// macOS secure keyboard entry, which is on while typing a password.
    var secureInputEnabled: Bool { get }
    var frontApp: SourceApp? { get }
    func focusedField(in app: SourceApp) -> TextField?
    func activate(_ app: SourceApp) async -> Bool
    /// Copies the current selection and returns it, leaving the clipboard as it was.
    func copySelection() async -> String?
    func selectAll() async
    /// Pastes `text`, leaving the clipboard as it was.
    func paste(_ text: String) async
    func pause(milliseconds: Int) async
}

public struct SourceApp: Equatable, Sendable {
    public var processIdentifier: pid_t
    public var bundleIdentifier: String
    public var name: String

    public init(processIdentifier: pid_t, bundleIdentifier: String, name: String) {
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

/// Text read from another app, with what is needed to put a correction back safely.
@MainActor
public struct Capture {
    public enum Scope: Equatable {
        /// Selected text in a field Accessibility can read.
        case selection(NSRange?)
        /// The whole contents of a field Accessibility can read.
        case wholeField
        /// Selected text obtained by copying it.
        case copiedSelection
        /// The whole contents of a field, obtained by selecting all and copying.
        case copiedAll
    }

    public var app: SourceApp
    public var field: TextField?
    public var text: String
    public var scope: Scope
    /// The field's full value when the text was read, if available.
    public var fullValue: String?
    /// Where the cursor was when nothing was selected. Allows another part of the text to be chosen.
    public var cursor: Int?

    public init(app: SourceApp, field: TextField?, text: String, scope: Scope, fullValue: String?, cursor: Int? = nil) {
        self.app = app
        self.field = field
        self.text = text
        self.scope = scope
        self.fullValue = fullValue
        self.cursor = cursor
    }

    /// True if the user can switch between word, sentence, line, paragraph and whole text.
    public var canChangeScope: Bool { cursor != nil && fullValue != nil }

    /// False when the text may begin part of the way through a sentence.
    public var startsSentence: Bool {
        switch scope {
        case .wholeField, .copiedAll: return true
        case .copiedSelection: return false
        case .selection(let range):
            guard let range, let fullValue, range.location <= (fullValue as NSString).length else { return false }
            let before = (fullValue as NSString).substring(to: range.location)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return before.isEmpty || before.last.map { ".!?".contains($0) } == true
        }
    }
}

public enum CaptureError: Error, Equatable {
    case passwordField
    case terminal(String)
    case emptyField
    case tooLong
    case noText

    public var message: String {
        switch self {
        case .passwordField:
            return "Spellify never reads password fields. Nothing was read. If this is not a password field, another app may have left secure keyboard entry switched on."
        case .terminal(let name):
            return "Spellify does not change text in \(name), because a replacement could run as a command."
        case .emptyField:
            return "This text field is empty."
        case .tooLong:
            return "There is too much text to check at once. Select the part you want checked, then press Control+Command+Shift+S again."
        case .noText:
            return "No text was found. Click into a text field or select some text, then press Control+Command+Shift+S again."
        }
    }
}

public enum ReplaceError: Error, Equatable {
    case appUnavailable
    case passwordField
    case focusMoved
    case textChanged
    case notApplied

    public var message: String {
        switch self {
        case .appUnavailable: return "Spellify could not return to the app the text came from. Nothing was changed."
        case .passwordField: return "A password field now has the focus. Nothing was changed."
        case .focusMoved: return "The original text field could not be focused again. Nothing was changed."
        case .textChanged: return "The text changed after Spellify read it. Nothing was changed. Press Control+Command+Shift+S to check it again."
        case .notApplied: return "The app did not accept the change as expected. Check the text field."
        }
    }
}

/// Reads text from the focused field and puts accepted corrections back.
@MainActor
public final class TextSession {
    public static let characterLimit = 20_000

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "org.alacritty", "io.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper", "com.github.wez.wezterm",
    ]

    private let desktop: Desktop

    public init(desktop: Desktop) {
        self.desktop = desktop
    }

    /// Reads the selection. With nothing selected, reads the part of the field named by `checking`
    /// around the cursor, or the whole field if the app does not say where the cursor is.
    public func capture(checking: CheckScope = .wholeText) async throws -> Capture {
        guard let app = desktop.frontApp else { throw CaptureError.noText }
        if Self.terminals.contains(app.bundleIdentifier) { throw CaptureError.terminal(app.name) }
        if desktop.secureInputEnabled { throw CaptureError.passwordField }

        let field = desktop.focusedField(in: app)
        if let field {
            if field.isSecure { throw CaptureError.passwordField }
            let value = field.value
            if let selected = field.selectedText, !selected.isEmpty {
                try checkLength(selected)
                return Capture(app: app, field: field, text: selected,
                               scope: .selection(field.selectedRange), fullValue: value)
            }
            // An empty selected range means nothing is selected, so check the whole field.
            if Self.textRoles.contains(field.role), let value, (field.selectedRange?.length ?? 0) == 0 {
                if value.isEmpty { throw CaptureError.emptyField }
                let cursor = field.selectedRange?.location
                let whole = Capture(app: app, field: field, text: value, scope: .wholeField, fullValue: value,
                                    cursor: cursor)
                guard cursor != nil, checking != .wholeText else {
                    try checkLength(value)
                    return whole
                }
                return try narrow(whole, to: checking)
            }
        }

        // Accessibility could not supply the text: copy the selection instead.
        if let copied = await desktop.copySelection(), !copied.isEmpty {
            try checkLength(copied)
            return Capture(app: app, field: field, text: copied, scope: .copiedSelection, fullValue: nil)
        }
        // Select All is only safe when we know a text field has the focus.
        if let field, Self.textRoles.contains(field.role) {
            await desktop.selectAll()
            if let copied = await desktop.copySelection(), !copied.isEmpty {
                try checkLength(copied)
                return Capture(app: app, field: field, text: copied, scope: .copiedAll, fullValue: nil)
            }
        }
        throw CaptureError.noText
    }

    /// The same field, checking a different part of it around the same cursor position.
    public func narrow(_ capture: Capture, to checking: CheckScope) throws -> Capture {
        guard let value = capture.fullValue, let cursor = capture.cursor else { throw CaptureError.noText }
        var result = capture
        if checking == .wholeText {
            result.text = value
            result.scope = .wholeField
        } else {
            guard let range = checking.range(in: value, at: cursor),
                  let part = substring(value, range) else { throw CaptureError.emptyField }
            result.text = part
            result.scope = .selection(range)
        }
        try checkLength(result.text)
        return result
    }

    private func checkLength(_ text: String) throws {
        if text.utf16.count > Self.characterLimit { throw CaptureError.tooLong }
    }

    /// Replaces the captured text with `corrected`, but only if the original is still there.
    public func replace(_ capture: Capture, with corrected: String) async throws {
        if corrected.utf16.elementsEqual(capture.text.utf16) { return }
        guard await desktop.activate(capture.app) else { throw ReplaceError.appUnavailable }
        if desktop.secureInputEnabled { throw ReplaceError.passwordField }

        guard let field = capture.field else {
            if let now = desktop.focusedField(in: capture.app), now.isSecure { throw ReplaceError.passwordField }
            try await replaceByCopying(capture, with: corrected)
            return
        }
        guard field.ensureFocus() else { throw ReplaceError.focusMoved }
        if field.isSecure { throw ReplaceError.passwordField }

        switch capture.scope {
        case .copiedSelection, .copiedAll:
            try await replaceByCopying(capture, with: corrected)
        case .wholeField:
            guard let value = field.value, same(value, capture.text) else { throw ReplaceError.textChanged }
            try await replaceInField(field, base: 0, capture: capture, with: corrected)
        case .selection(let range):
            if let original = capture.fullValue {
                guard let value = field.value, same(value, original) else { throw ReplaceError.textChanged }
            }
            if let range, let value = field.value, substring(value, range).map({ same($0, capture.text) }) == true {
                try await replaceInField(field, base: range.location, capture: capture, with: corrected)
            } else {
                try await replaceByCopying(capture, with: corrected)
            }
        }
    }

    /// Changes only the parts that differ, through Accessibility. If the app ignores that,
    /// pastes one replacement instead.
    private func replaceInField(_ field: TextField, base: Int, capture: Capture, with corrected: String) async throws {
        var changedSomething = false
        // Last change first, so that earlier positions stay correct.
        for edit in TextEdit.hunks(capture.text, corrected).reversed() {
            guard let before = field.value, let target = shifted(edit, by: base, within: before) else {
                throw changedSomething ? ReplaceError.notApplied : ReplaceError.textChanged
            }
            let expected = (before as NSString).replacingCharacters(in: target.range, with: target.replacement)

            guard selectAndVerify(field, range: target.range, in: before) else {
                if changedSomething { throw ReplaceError.notApplied }
                // The field will not let us select a range. Replace everything that was captured instead.
                if capture.scope != .wholeField {
                    _ = field.select(NSRange(location: base, length: capture.text.utf16.count))
                }
                try await replaceByCopying(capture, with: corrected)
                return
            }
            if field.replaceSelection(with: target.replacement), await settles(field, to: expected) {
                changedSomething = true
                continue
            }
            // Some apps report success but change nothing.
            await desktop.pause(milliseconds: 150)
            if let now = field.value, same(now, expected) { changedSomething = true; continue }
            guard !changedSomething, let now = field.value, same(now, before) else { throw ReplaceError.notApplied }
            try await pasteInField(field, base: base, capture: capture, with: corrected)
            return
        }
    }

    private func pasteInField(_ field: TextField, base: Int, capture: Capture, with corrected: String) async throws {
        guard let edit = TextEdit.between(capture.text, corrected)?.widened(in: capture.text),
              let before = field.value, let target = shifted(edit, by: base, within: before),
              selectAndVerify(field, range: target.range, in: before) else { throw ReplaceError.notApplied }
        let expected = (before as NSString).replacingCharacters(in: target.range, with: target.replacement)
        await desktop.paste(target.replacement)
        guard await settles(field, to: expected) else { throw ReplaceError.notApplied }
    }

    private func shifted(_ edit: TextEdit, by base: Int, within value: String) -> TextEdit? {
        let range = NSRange(location: base + edit.range.location, length: edit.range.length)
        guard NSMaxRange(range) <= (value as NSString).length else { return nil }
        return TextEdit(range: range, replacement: edit.replacement)
    }

    private func selectAndVerify(_ field: TextField, range: NSRange, in value: String) -> Bool {
        guard field.select(range), let actual = field.selectedRange, actual == range else { return false }
        return same(field.selectedText ?? "", (value as NSString).substring(with: range))
    }

    private func settles(_ field: TextField, to expected: String) async -> Bool {
        for _ in 0..<10 {
            if let value = field.value, same(value, expected) { return true }
            await desktop.pause(milliseconds: 60)
        }
        return false
    }

    /// Copies what is selected, confirms it is the captured text, then pastes over it.
    private func replaceByCopying(_ capture: Capture, with corrected: String) async throws {
        if capture.scope == .copiedAll || capture.scope == .wholeField { await desktop.selectAll() }
        guard let current = await desktop.copySelection(), same(lines(current), lines(capture.text)) else {
            throw ReplaceError.textChanged
        }
        await desktop.paste(corrected)
    }

    private func substring(_ text: String, _ range: NSRange) -> String? {
        let string = text as NSString
        guard range.location >= 0, NSMaxRange(range) <= string.length else { return nil }
        return string.substring(with: range)
    }

    private func lines(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private func same(_ a: String, _ b: String) -> Bool {
        a.utf16.elementsEqual(b.utf16)
    }
}
