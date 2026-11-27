import XCTest
@testable import SpellifyKit

@MainActor
final class FakeField: TextField {
    var role = "AXTextArea"
    var isSecure = false
    var text: String
    var selection: NSRange
    var canRead = true
    var canSelect = true
    /// Mimics apps that report success from Accessibility but change nothing.
    var ignoresReplacement = false
    var canFocus = true
    var replacements: [String] = []

    init(_ text: String, selection: NSRange? = nil) {
        self.text = text
        self.selection = selection ?? NSRange(location: (text as NSString).length, length: 0)
    }

    var value: String? { canRead ? text : nil }
    var selectedText: String? { canRead ? (text as NSString).substring(with: selection) : nil }
    var selectedRange: NSRange? { canRead ? selection : nil }

    func select(_ range: NSRange) -> Bool {
        guard canSelect, NSMaxRange(range) <= (text as NSString).length else { return false }
        selection = range
        return true
    }

    func replaceSelection(with new: String) -> Bool {
        if !ignoresReplacement { type(new) }
        return true
    }

    func type(_ new: String) {
        replacements.append(new)
        text = (text as NSString).replacingCharacters(in: selection, with: new)
        selection = NSRange(location: selection.location + (new as NSString).length, length: 0)
    }

    func ensureFocus() -> Bool { canFocus }
}

@MainActor
final class FakeDesktop: Desktop {
    var secureInputEnabled = false
    var frontApp: SourceApp? = SourceApp(processIdentifier: 42, bundleIdentifier: "com.example.editor", name: "Editor")
    var field: FakeField?
    /// What the keyboard acts on; usually the same as `field`.
    var keyboardTarget: FakeField?
    var reportsField = true
    var canActivate = true
    var pastes: [String] = []
    var copies = 0
    var selectAlls = 0

    init(_ field: FakeField?, reportsField: Bool = true) {
        self.field = field
        keyboardTarget = field
        self.reportsField = reportsField
    }

    func focusedField(in app: SourceApp) -> TextField? { reportsField ? field : nil }
    func activate(_ app: SourceApp) async -> Bool { canActivate }
    func copySelection() async -> String? {
        copies += 1
        guard let target = keyboardTarget, target.selection.length > 0 else { return nil }
        return (target.text as NSString).substring(with: target.selection)
    }
    func selectAll() async {
        selectAlls += 1
        if let target = keyboardTarget { target.selection = NSRange(location: 0, length: (target.text as NSString).length) }
    }
    func paste(_ text: String) async {
        pastes.append(text)
        keyboardTarget?.type(text)
    }
    func pause(milliseconds: Int) async {}
}

@MainActor
final class TextSessionTests: XCTestCase {
    private func assertCaptureFails(_ desktop: FakeDesktop, _ expected: CaptureError,
                                    file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await TextSession(desktop: desktop).capture()
            XCTFail("capture should have failed", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? CaptureError, expected, file: file, line: line)
        }
    }

    private func assertReplaceFails(_ session: TextSession, _ capture: Capture, _ expected: ReplaceError,
                                    file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await session.replace(capture, with: "new text")
            XCTFail("replace should have failed", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ReplaceError, expected, file: file, line: line)
        }
    }

    func testPasswordFieldIsNeverRead() async {
        let field = FakeField("hunter2")
        field.isSecure = true
        let desktop = FakeDesktop(field)
        await assertCaptureFails(desktop, .passwordField)
        XCTAssertEqual(desktop.copies, 0)
        XCTAssertEqual(desktop.selectAlls, 0)
    }

    func testSecureKeyboardEntryBlocksEverything() async {
        let desktop = FakeDesktop(nil)
        desktop.secureInputEnabled = true
        await assertCaptureFails(desktop, .passwordField)
        XCTAssertEqual(desktop.copies, 0)
    }

    func testTerminalIsRefused() async {
        let desktop = FakeDesktop(FakeField("ls"))
        desktop.frontApp = SourceApp(processIdentifier: 1, bundleIdentifier: "com.apple.Terminal", name: "Terminal")
        await assertCaptureFails(desktop, .terminal("Terminal"))
        XCTAssertEqual(desktop.copies, 0)
    }

    func testEmptyAndTooLongFields() async {
        await assertCaptureFails(FakeDesktop(FakeField("")), .emptyField)
        await assertCaptureFails(FakeDesktop(FakeField(String(repeating: "a", count: 20_001))), .tooLong)
    }

    func testNothingFocusedNeverSelectsAll() async {
        let desktop = FakeDesktop(nil)
        await assertCaptureFails(desktop, .noText)
        XCTAssertEqual(desktop.selectAlls, 0)

        let list = FakeField("files")
        list.role = "AXOutline"
        list.canRead = false
        let finder = FakeDesktop(list)
        await assertCaptureFails(finder, .noText)
        XCTAssertEqual(finder.selectAlls, 0)
    }

    func testWholeFieldReplacesOnlyWhatChanged() async throws {
        let field = FakeField("I has a cat.")
        let desktop = FakeDesktop(field)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        XCTAssertEqual(capture.scope, .wholeField)
        try await session.replace(capture, with: "I have a cat.")
        XCTAssertEqual(field.text, "I have a cat.")
        XCTAssertEqual(field.replacements, ["ve"])
        XCTAssertTrue(desktop.pastes.isEmpty)
    }

    func testSeparateMistakesAreChangedSeparately() async throws {
        let field = FakeField("teh bold word in teh middle")
        let session = TextSession(desktop: FakeDesktop(field))
        let capture = try await session.capture()
        try await session.replace(capture, with: "the bold word in the middle")
        XCTAssertEqual(field.text, "the bold word in the middle")
        XCTAssertEqual(field.replacements.count, 2)
        XCTAssertFalse(field.replacements.joined().contains("bold"), "text between mistakes must not be rewritten")
    }

    func testInsertionsAndDeletionsWorkByPasteToo() async throws {
        for (old, new) in [("a  b", "a b"), ("one two", "one, two"), ("cat", "A cat"), ("x the the", "x the")] {
            for ignores in [false, true] {
                let field = FakeField(old)
                field.ignoresReplacement = ignores
                let desktop = FakeDesktop(field)
                let session = TextSession(desktop: desktop)
                let capture = try await session.capture()
                try await session.replace(capture, with: new)
                XCTAssertEqual(field.text, new)
                XCTAssertFalse(desktop.pastes.contains(""))
            }
        }
    }

    func testKnowsWhetherASelectionStartsASentence() async throws {
        for (location, expected) in [(0, true), (9, true), (13, false)] {
            let field = FakeField("One two. Red fox.", selection: NSRange(location: location, length: 3))
            let capture = try await TextSession(desktop: FakeDesktop(field)).capture()
            XCTAssertEqual(capture.startsSentence, expected, "at \(location)")
        }
    }

    func testSelectionOnlyChangesTheSelection() async throws {
        let field = FakeField("teh start, teh end", selection: NSRange(location: 11, length: 7))
        let session = TextSession(desktop: FakeDesktop(field))
        let capture = try await session.capture()
        XCTAssertEqual(capture.text, "teh end")
        try await session.replace(capture, with: "the end")
        XCTAssertEqual(field.text, "teh start, the end")
    }

    func testChangedTextIsLeftAlone() async throws {
        for selection in [nil, NSRange(location: 0, length: 3)] {
            let field = FakeField("teh cat", selection: selection)
            let desktop = FakeDesktop(field)
            let session = TextSession(desktop: desktop)
            let capture = try await session.capture()
            field.text = "teh cat sat"
            await assertReplaceFails(session, capture, .textChanged)
            XCTAssertEqual(field.text, "teh cat sat")
            XCTAssertTrue(desktop.pastes.isEmpty)
        }
    }

    func testUnfocusableFieldAndMissingAppChangeNothing() async throws {
        let field = FakeField("teh cat")
        let desktop = FakeDesktop(field)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        field.canFocus = false
        await assertReplaceFails(session, capture, .focusMoved)
        desktop.canActivate = false
        await assertReplaceFails(session, capture, .appUnavailable)
        XCTAssertEqual(field.text, "teh cat")
    }

    func testPasteIsUsedWhenTheAppIgnoresAccessibility() async throws {
        let field = FakeField("teh cat")
        field.ignoresReplacement = true
        let desktop = FakeDesktop(field)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        try await session.replace(capture, with: "the cat")
        XCTAssertEqual(field.text, "the cat")
        XCTAssertEqual(desktop.pastes.count, 1)
    }

    func testUnselectableFieldIsReplacedAsAWhole() async throws {
        let field = FakeField("teh cat")
        field.canSelect = false
        let desktop = FakeDesktop(field)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        try await session.replace(capture, with: "the cat")
        XCTAssertEqual(field.text, "the cat")
        XCTAssertEqual(desktop.pastes, ["the cat"])
    }

    func testCopiedSelectionWhenAccessibilityIsMissing() async throws {
        let field = FakeField("say teh word", selection: NSRange(location: 4, length: 3))
        let desktop = FakeDesktop(field, reportsField: false)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        XCTAssertEqual(capture.scope, .copiedSelection)
        try await session.replace(capture, with: "the")
        XCTAssertEqual(field.text, "say the word")
    }

    func testCopiedSelectionThatMovedIsLeftAlone() async throws {
        let field = FakeField("say teh word", selection: NSRange(location: 4, length: 3))
        let desktop = FakeDesktop(field, reportsField: false)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        field.selection = NSRange(location: 0, length: 3)
        await assertReplaceFails(session, capture, .textChanged)
        XCTAssertEqual(field.text, "say teh word")
        XCTAssertTrue(desktop.pastes.isEmpty)
    }

    func testUnreadableTextFieldIsSelectedAndCopied() async throws {
        let field = FakeField("teh cat")
        field.canRead = false
        let desktop = FakeDesktop(field)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        XCTAssertEqual(capture.scope, .copiedAll)
        try await session.replace(capture, with: "the cat")
        XCTAssertEqual(field.text, "the cat")
    }

    func testUnchangedTextDoesNothing() async throws {
        let field = FakeField("fine")
        let desktop = FakeDesktop(field)
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture()
        try await session.replace(capture, with: "fine")
        XCTAssertTrue(field.replacements.isEmpty)
    }
}
