import AppKit
import XCTest
@testable import SpellifyCore
@testable import SpellifyKit

final class CheckScopeTests: XCTestCase {
    private struct Case: Decodable {
        var scope: String
        var text: String
        var expected: String?
    }

    func testSharedCases() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../shared/scope-cases.json").standardized
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(cases.count, 30)
        for item in cases {
            let scope = try XCTUnwrap(CheckScope(rawValue: item.scope))
            let marker = (item.text as NSString).range(of: "|")
            let text = (item.text as NSString).replacingCharacters(in: marker, with: "")
            let found = scope.range(in: text, at: marker.location).map { (text as NSString).substring(with: $0) }
            XCTAssertEqual(found, item.expected, "\(item.scope): \(item.text.debugDescription)")
        }
    }

    func testEveryCursorPositionGivesAValidRange() {
        let text = "  Dr. A. Smith said: \"teh end!\" 👍\r\n\r\nNew line... ok\u{2028}x "
        for scope in CheckScope.allCases {
            for cursor in 0...text.utf16.count {
                guard let range = scope.range(in: text, at: cursor) else { return XCTFail("\(scope) \(cursor)") }
                XCTAssertLessThanOrEqual(NSMaxRange(range), text.utf16.count)
                XCTAssertGreaterThan(range.length, 0)
                XCTAssertNotNil(Range(range, in: text), "\(scope) split a character at \(cursor)")
            }
        }
    }
}

@MainActor
final class ScopeSessionTests: XCTestCase {
    private let text = "First line.\nI has teh cat. It sat.\nLast line."

    private func desktop(cursorAfter marker: String) -> FakeDesktop {
        let end = NSMaxRange((text as NSString).range(of: marker))
        return FakeDesktop(FakeField(text, selection: NSRange(location: end, length: 0)))
    }

    func testChecksOnlyTheSentenceAtTheCursorAndReplacesOnlyThat() async throws {
        let desktop = desktop(cursorAfter: "teh")
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture(checking: .sentence)
        XCTAssertEqual(capture.text, "I has teh cat.")
        XCTAssertTrue(capture.startsSentence)
        XCTAssertTrue(capture.canChangeScope)
        try await session.replace(capture, with: "I have the cat.")
        XCTAssertEqual(desktop.field?.text, "First line.\nI have the cat. It sat.\nLast line.")
        XCTAssertEqual(desktop.selectAlls, 0)
    }

    func testSwitchingScopeKeepsTheCursorPosition() async throws {
        let session = TextSession(desktop: desktop(cursorAfter: "teh"))
        let whole = try await session.capture()
        XCTAssertEqual(whole.text, text)
        XCTAssertEqual(try session.narrow(whole, to: .word).text, "teh")
        XCTAssertEqual(try session.narrow(whole, to: .line).text, "I has teh cat. It sat.")
        let word = try session.narrow(whole, to: .word)
        XCTAssertFalse(word.startsSentence)
        XCTAssertEqual(try session.narrow(word, to: .wholeText).scope, .wholeField)
    }

    func testASelectionWinsOverTheChosenScope() async throws {
        let field = FakeField(text, selection: NSRange(location: 0, length: 5))
        let capture = try await TextSession(desktop: FakeDesktop(field)).capture(checking: .word)
        XCTAssertEqual(capture.text, "First")
        XCTAssertFalse(capture.canChangeScope)
    }

    func testALongFieldCanStillBeCheckedByParagraph() async throws {
        let long = String(repeating: "word ", count: 5_000) + "\n\nteh end"
        let session = TextSession(desktop: FakeDesktop(FakeField(long)))
        let capture = try await session.capture(checking: .paragraph)
        XCTAssertEqual(capture.text, "teh end")
        XCTAssertThrowsError(try session.narrow(capture, to: .wholeText)) {
            XCTAssertEqual($0 as? CaptureError, .tooLong)
        }
    }

    func testTextChangedAfterReadingIsLeftAlone() async throws {
        let desktop = desktop(cursorAfter: "teh")
        let session = TextSession(desktop: desktop)
        let capture = try await session.capture(checking: .word)
        desktop.field?.text += " more"
        do {
            try await session.replace(capture, with: "the")
            XCTFail("should not replace")
        } catch {
            XCTAssertEqual(error as? ReplaceError, .textChanged)
        }
    }

    func testWindowOffersTheChoiceAndIgnoresRewritesForOtherText() {
        _ = NSApplication.shared
        let controller = SuggestionWindowController(text: "teh cat", issues: [], checking: .sentence)
        var asked: [CheckScope] = []
        controller.onChangeScope = { asked.append($0) }
        XCTAssertEqual(controller.scopePopUp.accessibilityLabel(), "Check")
        XCTAssertEqual(controller.scopePopUp.titleOfSelectedItem, "Sentence")
        XCTAssertTrue(controller.versionPopUp.previousValidKeyView === controller.scopePopUp
                      || controller.scopePopUp.nextKeyView === controller.versionPopUp)
        controller.scopePopUp.selectItem(withTitle: "Word")
        controller.chooseScope(nil)
        XCTAssertEqual(asked, [.word])
        controller.load(text: "teh", issues: [], checking: .word)
        XCTAssertEqual(controller.correctedText, "teh")
        controller.addVersion(title: "AI proofread", text: "The cat.", for: "teh cat")
        XCTAssertEqual(controller.versionPopUp.numberOfItems, 2)
        controller.rejectScope("This text field is empty.")
        XCTAssertEqual(controller.scopePopUp.titleOfSelectedItem, "Word")
        XCTAssertNil(SuggestionWindowController(text: "x", issues: []).scopePopUp.superview)
    }
}
