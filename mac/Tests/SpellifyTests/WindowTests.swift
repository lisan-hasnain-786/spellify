import Carbon.HIToolbox
import XCTest
@testable import SpellifyCore
@testable import SpellifyKit

/// Drives the real windows with real key events.
@MainActor
final class SuggestionWindowTests: XCTestCase {
    private let text = "I has teh cat"

    private func makeController(accepted: @escaping (String) -> Void = { _ in },
                                cancelled: @escaping () -> Void = {}) -> SuggestionWindowController {
        _ = NSApplication.shared
        let controller = SuggestionWindowController(text: text, issues: [
            Issue(range: NSRange(location: 2, length: 3), original: "has", suggestions: ["have"],
                  category: "Grammar", message: "Use “have” with “I”.", source: .rule),
            Issue(range: NSRange(location: 6, length: 3), original: "teh", suggestions: ["the", "ten"],
                  category: "Spelling", message: "Not found in the dictionary.", source: .spelling),
        ])
        controller.onAccept = accepted
        controller.onCancel = cancelled
        controller.window?.makeKeyAndOrderFront(nil)
        return controller
    }

    private func press(_ keyCode: Int, _ characters: String, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(keyCode))!
        NSApp.sendEvent(event)
    }

    func testShowsCorrectedTextAndLabelsEverything() {
        let controller = makeController()
        defer { controller.window?.orderOut(nil) }
        XCTAssertEqual(controller.correctedText, "I have the cat")
        XCTAssertEqual(controller.window?.title, "Spellify: 2 suggestions")
        XCTAssertEqual(controller.textView.accessibilityLabel(), "Corrected text")
        XCTAssertEqual(controller.table.accessibilityLabel(), "Suggestions")
        XCTAssertEqual(controller.replacement.accessibilityLabel(), "Replace with")
        XCTAssertEqual(controller.versionPopUp.accessibilityLabel(), "Version")
        XCTAssertEqual(controller.rowDescription(0), "Grammar: change “has” to “have”")
        for button in [controller.addButton!, controller.listButton!, controller.copyButton!,
                       controller.cancelButton!, controller.acceptButton!] {
            XCTAssertFalse(button.title.isEmpty)
        }
    }

    func testEveryControlIsReachableWithTab() {
        let controller = makeController()
        defer { controller.window?.orderOut(nil) }
        // The same order as on screen, from top to bottom.
        let expected: [NSView] = [controller.versionPopUp, controller.textView, controller.table, controller.replacement,
                                  controller.addButton, controller.listButton, controller.copyButton,
                                  controller.cancelButton, controller.acceptButton]
        let window = controller.window!
        window.makeFirstResponder(controller.versionPopUp)
        var visited: [NSView] = []
        for _ in expected {
            press(kVK_Tab, "\t", in: window)
            if let view = window.firstResponder as? NSView { visited.append(view) }
        }
        XCTAssertEqual(visited.map(ObjectIdentifier.init),
                       (expected.dropFirst() + [expected[0]]).map(ObjectIdentifier.init),
                       "\(visited.map { type(of: $0) })")
        XCTAssertEqual(controller.correctedText, "I have the cat", "Tab must not type into the text")
    }

    func testShiftTabGoesBackAndSpacePressesButtons() {
        var cancelled = 0
        let controller = makeController(cancelled: { cancelled += 1 })
        let window = controller.window!
        window.makeFirstResponder(controller.replacement)
        press(kVK_Tab, "\u{19}", .shift, in: window)
        XCTAssertTrue(window.firstResponder === controller.table)
        window.makeFirstResponder(controller.cancelButton)
        press(kVK_Space, " ", in: window)
        XCTAssertEqual(cancelled, 1)
    }

    func testChoosingAndLeavingSuggestions() {
        let controller = makeController()
        defer { controller.window?.orderOut(nil) }
        controller.table.selectRowIndexes([1], byExtendingSelection: false)
        XCTAssertEqual(controller.replacement.itemTitles, ["“the”", "“ten”", "Leave as it is"])
        controller.replacement.selectItem(at: 1)
        controller.choose(nil)
        XCTAssertEqual(controller.correctedText, "I have ten cat")
        controller.replacement.selectItem(at: 2)
        controller.choose(nil)
        XCTAssertEqual(controller.correctedText, "I have teh cat")
        XCTAssertEqual(controller.rowDescription(1), "Spelling: “teh”, left as it is")
    }

    func testVersions() {
        let controller = makeController()
        defer { controller.window?.orderOut(nil) }
        controller.addVersion(title: "On-device AI proofread", text: "I have the cat.")
        XCTAssertEqual(controller.correctedText, "I have the cat", "a new version must not replace the text")
        controller.versionPopUp.selectItem(at: 2)
        controller.chooseVersion(nil)
        XCTAssertEqual(controller.correctedText, "I have the cat.")
        controller.versionPopUp.selectItem(at: 1)
        controller.chooseVersion(nil)
        XCTAssertEqual(controller.correctedText, text)
        XCTAssertFalse(controller.acceptButton.isEnabled)
    }

    func testReturnInListAccepts() {
        var accepted: [String] = []
        let controller = makeController(accepted: { accepted.append($0) })
        controller.window!.makeFirstResponder(controller.table)
        press(kVK_Return, "\r", in: controller.window!)
        XCTAssertEqual(accepted, ["I have the cat"])
    }

    func testReturnInTextTypesALineAndCommandReturnAccepts() {
        var accepted: [String] = []
        let controller = makeController(accepted: { accepted.append($0) })
        let window = controller.window!
        window.makeFirstResponder(controller.textView)
        controller.textView.setSelectedRange(NSRange(location: 1, length: 0))
        press(kVK_Return, "\r", in: window)
        XCTAssertEqual(accepted, [])
        XCTAssertEqual(controller.correctedText, "I\n have the cat")
        let commandReturn = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, characters: "\r",
                                             charactersIgnoringModifiers: "\r", isARepeat: false,
                                             keyCode: UInt16(kVK_Return))!
        XCTAssertTrue(controller.handleCommandReturn(commandReturn))
        XCTAssertEqual(accepted, ["I\n have the cat"])
    }

    func testEscapeCancelsFromListAndText() {
        for useText in [false, true] {
            var cancelled = 0
            var accepted = 0
            let controller = makeController(accepted: { _ in accepted += 1 }, cancelled: { cancelled += 1 })
            controller.window!.makeFirstResponder(useText ? controller.textView : controller.table)
            press(kVK_Escape, "\u{1b}", in: controller.window!)
            XCTAssertEqual(cancelled, 1, "from \(useText ? "text" : "list")")
            XCTAssertEqual(accepted, 0)
        }
    }

    func testReturnOnCancelDoesNotAccept() {
        var cancelled = 0
        var accepted = 0
        let controller = makeController(accepted: { _ in accepted += 1 }, cancelled: { cancelled += 1 })
        controller.window!.makeFirstResponder(controller.cancelButton)
        press(kVK_Return, "\r", in: controller.window!)
        XCTAssertEqual(accepted, 0)
        XCTAssertEqual(cancelled, 1)
    }

    func testAddToListRemovesTheIssue() {
        var added: [String] = []
        let controller = makeController()
        defer { controller.window?.orderOut(nil) }
        controller.onAddWord = { added.append($0); return true }
        controller.table.selectRowIndexes([1], byExtendingSelection: false)
        controller.addWord(nil)
        XCTAssertEqual(added, ["teh"])
        XCTAssertEqual(controller.issues.count, 1)
        XCTAssertEqual(controller.correctedText, "I have teh cat")
    }

    func testNoProblems() {
        _ = NSApplication.shared
        let controller = SuggestionWindowController(text: "All good.", issues: [])
        XCTAssertEqual(controller.window?.title, "Spellify: no problems found")
        XCTAssertFalse(controller.acceptButton.isEnabled)
        XCTAssertFalse(controller.addButton.isEnabled)
        XCTAssertFalse(controller.replacement.isEnabled)
    }
}

@MainActor
final class WordListWindowTests: XCTestCase {
    func testAddAndRemoveWithTheKeyboard() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let dictionary = PersonalDictionary(fileURL: url)
        let controller = WordListWindowController(dictionary: dictionary)
        XCTAssertEqual(controller.table.accessibilityLabel(), "My words")
        XCTAssertEqual(controller.input.accessibilityLabel(), "New word")
        controller.input.stringValue = "zorblat"
        controller.add(nil)
        XCTAssertEqual(dictionary.words, ["zorblat"])
        controller.table.selectRowIndexes([0], byExtendingSelection: false)
        controller.table.onDelete?()
        XCTAssertEqual(dictionary.words, [])
    }

    func testAWordThatCannotBeSavedIsNotReportedAsAdded() {
        _ = NSApplication.shared
        let controller = SuggestionWindowController(text: "teh", issues: [
            Issue(range: NSRange(location: 0, length: 3), original: "teh", suggestions: ["the"],
                  category: "Spelling", message: "", source: .spelling),
        ])
        controller.onAddWord = { _ in false }
        controller.addWord(nil)
        XCTAssertEqual(controller.issues.count, 1)
        controller.onAddWord = { _ in true }
        controller.addWord(nil)
        XCTAssertTrue(controller.issues.isEmpty)
    }

    /// Closing the list gives the keyboard back only when no other window is left.
    func testTheListKnowsWhetherItIsTheLastWindow() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let list = WordListWindowController(dictionary: PersonalDictionary(fileURL: url))
        list.window?.orderFrontRegardless()
        XCTAssertTrue(WordListWindowController.isLastWindow(list.window))
        let other = SuggestionWindowController(text: "a", issues: [])
        other.window?.orderFrontRegardless()
        defer { other.window?.orderOut(nil); list.window?.orderOut(nil) }
        XCTAssertFalse(WordListWindowController.isLastWindow(list.window))
    }
}

@MainActor
final class SystemIntegrationTests: XCTestCase {
    func testOptionSCanBeRegisteredAndDelivered() {
        _ = NSApplication.shared
        let fired = expectation(description: "shortcut handler")
        let hotKey = HotKey.summon { fired.fulfill() }
        XCTAssertNotNil(hotKey)
        // Sends the same event macOS sends when the shortcut is pressed.
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        SendEventToEventTarget(event!, GetApplicationEventTarget())
        wait(for: [fired], timeout: 2)
        withExtendedLifetime(hotKey) {}
    }

    func testClipboardIsRestored() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("mine", forType: .string)
        item.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("app.spellify.test"))
        pasteboard.writeObjects([item])
        let saved = PasteboardSnapshot(pasteboard)
        PasteboardSnapshot.writeTemporary("borrowed", to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "borrowed")
        saved.restore(to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "mine")
        XCTAssertEqual(pasteboard.data(forType: NSPasteboard.PasteboardType("app.spellify.test")), Data([1, 2, 3]))
    }
}
