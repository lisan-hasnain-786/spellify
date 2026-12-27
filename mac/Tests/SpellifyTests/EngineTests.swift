import XCTest
@testable import SpellifyCore

let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func makeRules() throws -> RuleEngine {
    try RuleEngine(contentsOf: repositoryRoot.appendingPathComponent("shared/rules.json"))
}

final class RuleEngineTests: XCTestCase {
    struct Cases: Decodable {
        struct Case: Decodable { var input: String; var expected: String }
        var cases: [Case]
    }

    /// The same cases run against the Windows engine.
    func testSharedCases() throws {
        let rules = try makeRules()
        let data = try Data(contentsOf: repositoryRoot.appendingPathComponent("shared/test-cases.json"))
        let cases = try JSONDecoder().decode(Cases.self, from: data).cases
        XCTAssertGreaterThan(cases.count, 50)
        for item in cases {
            let issues = Corrector.merge(rules.check(item.input), in: item.input)
            let result = Corrector.apply(issues, choices: Corrector.defaultChoices(for: issues), to: item.input)
            XCTAssertEqual(result, item.expected, "input: \(item.input)")
        }
    }

    func testRulesLoad() throws {
        XCTAssertGreaterThan(try makeRules().count, 120)
    }

    func testCapitalisedGroupTemplate() throws {
        let rules = try makeRules()
        let issues = rules.check("a test.it has one.")
        XCTAssertTrue(issues.contains { $0.suggestions.contains("test. It") }, "\(issues)")
    }
}

final class CorrectorTests: XCTestCase {
    private func issue(_ location: Int, _ length: Int, _ suggestions: [String], _ source: IssueSource, original: String = "x") -> Issue {
        Issue(range: NSRange(location: location, length: length), original: original, suggestions: suggestions,
              category: "Test", message: "", source: source)
    }

    func testRulesWinOverlapsAndIdenticalRangesCombine() {
        let merged = Corrector.merge([
            issue(0, 5, ["spell"], .spelling),
            issue(0, 5, ["rule"], .rule),
            issue(3, 4, ["overlap"], .grammar),
            issue(8, 2, ["later"], .spelling),
        ], in: "abcdefghijkl")
        XCTAssertEqual(merged.map(\.suggestions), [["rule", "spell"], ["later"]])
    }

    func testIgnoredWordsAndLinksAreNotFlagged() {
        let text = "Zorb www.zorb.example"
        let merged = Corrector.merge([
            issue(0, 4, ["Orb"], .spelling, original: "Zorb"),
            issue(9, 4, ["orb"], .spelling, original: "zorb"),
        ], in: text, ignoring: [])
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(Corrector.merge(merged, in: text, ignoring: ["zorb"]).isEmpty)
    }

    func testApplyHandlesChoicesAndLengthChanges() {
        let issues = [issue(0, 1, ["AAA", "BB"], .rule), issue(2, 1, ["CC"], .rule), issue(4, 1, [], .spelling)]
        XCTAssertEqual(Corrector.apply(issues, choices: [1, 0, nil], to: "a b c"), "BB CC c")
        XCTAssertEqual(Corrector.apply(issues, choices: [nil, nil, nil], to: "a b c"), "a b c")
    }

    func testMinimalEdit() {
        XCTAssertNil(TextEdit.between("same", "same"))
        XCTAssertEqual(TextEdit.between("I has a cat", "I have a cat"),
                       TextEdit(range: NSRange(location: 4, length: 1), replacement: "ve"))
        XCTAssertEqual(TextEdit.between("ab", "aXb"), TextEdit(range: NSRange(location: 1, length: 0), replacement: "X"))
        // An emoji is two UTF-16 units and must stay whole.
        XCTAssertEqual(TextEdit.between("hi 😀 teh", "hi 😁 teh"),
                       TextEdit(range: NSRange(location: 3, length: 2), replacement: "😁"))
        for (old, new) in [("aaaa", "aaa"), ("", "new"), ("old", ""), ("cafe\u{301}!", "café!")] {
            let edit = TextEdit.between(old, new)!
            XCTAssertEqual((old as NSString).replacingCharacters(in: edit.range, with: edit.replacement), new)
        }
    }
}

final class HunkTests: XCTestCase {
    private func applying(_ edits: [TextEdit], to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in edits.reversed() { result.replaceCharacters(in: edit.range, with: edit.replacement) }
        return result as String
    }

    func testHunksRebuildTheNewText() {
        let pairs = [("", "abc"), ("abc", ""), ("same", "same"), ("teh cat sat on teh mat", "the cat sat on the mat"),
                     ("😀 hi  there 😀", "😁 hi there"), ("cafe\u{301} au lait", "café au lait"), ("a\r\nb", "a\nb"),
                     ("I has went", "I have gone")]
        for (old, new) in pairs {
            XCTAssertEqual(Array(applying(TextEdit.hunks(old, new), to: old).utf16), Array(new.utf16), "\(old) -> \(new)")
        }
        var generator = SystemRandomNumberGenerator()
        let alphabet = ["a", "b", " ", "é", "👍🏽", "\n"]
        for _ in 0..<500 {
            let old = (0..<Int.random(in: 0...20, using: &generator)).map { _ in alphabet.randomElement()! }.joined()
            let new = (0..<Int.random(in: 0...20, using: &generator)).map { _ in alphabet.randomElement()! }.joined()
            XCTAssertEqual(applying(TextEdit.hunks(old, new), to: old), new, "\(old.debugDescription) -> \(new.debugDescription)")
        }
    }

    func testDistantChangesStaySeparate() {
        XCTAssertEqual(TextEdit.hunks("teh cat sat on teh mat", "the cat sat on the mat").count, 2)
    }
}

final class PersonalDictionaryTests: XCTestCase {
    func testAddRemoveAndPersist() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("words.txt")

        let first = PersonalDictionary(fileURL: url)
        XCTAssertTrue(first.words.isEmpty)
        XCTAssertTrue(try first.add(" Zorblat "))
        XCTAssertFalse(try first.add("zorblat"))
        XCTAssertFalse(try first.add("   "))
        XCTAssertTrue(try first.add("apple"))

        let second = PersonalDictionary(fileURL: url)
        XCTAssertEqual(second.words, ["apple", "Zorblat"])
        try second.remove("ZORBLAT")
        XCTAssertEqual(PersonalDictionary(fileURL: url).words, ["apple"])
    }

    func testAListThatCannotBeReadIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("words.txt"), bytes = Data([0xFF, 0xFE, 0x41, 0xD8])
        try bytes.write(to: url)
        let dictionary = PersonalDictionary(fileURL: url)
        XCTAssertTrue(try dictionary.add("apple"))
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("words-unreadable") }
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(kept)), bytes)
    }
}

@MainActor
final class SystemCheckerTests: XCTestCase {
    private func engine() throws -> CheckEngine {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return CheckEngine(rules: try makeRules(), dictionary: PersonalDictionary(fileURL: url))
    }

    func testFindsSpellingMistakes() throws {
        let text = "I definately recieved teh message."
        let issues = try engine().check(text)
        let result = Corrector.apply(issues, choices: Corrector.defaultChoices(for: issues), to: text)
        XCTAssertEqual(result, "I definitely received the message.")
    }

    func testRulesAndSystemCheckerWorkTogether() throws {
        let text = "I has went to teh store and and buyed a apple."
        let issues = try engine().check(text)
        let result = Corrector.apply(issues, choices: Corrector.defaultChoices(for: issues), to: text)
        XCTAssertEqual(result, "I have gone to the store and bought an apple.")
    }

    func testSpellingAtTheStartOfASentenceKeepsTheCapital() throws {
        let text = "It rained. teh end."
        let issues = try engine().check(text)
        XCTAssertEqual(Corrector.apply(issues, choices: Corrector.defaultChoices(for: issues), to: text),
                       "It rained. The end.")
    }

    func testSelectionFromMidSentenceIsNotCapitalised() throws {
        let text = "teh end."
        let issues = try engine().check(text, startsSentence: false)
        XCTAssertEqual(Corrector.apply(issues, choices: Corrector.defaultChoices(for: issues), to: text), "the end.")
    }

    func testTheLongestAllowedTextIsCheckedQuickly() throws {
        let engine = try engine()
        for text in [String(repeating: "I has teh cat and it dont care. ", count: 625),
                     String(repeating: "a", count: 20_000)] {
            let start = Date()
            _ = engine.check(text)
            XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        }
    }

    func testCorrectTextHasNoIssues() throws {
        XCTAssertEqual(try engine().check("The quick brown fox jumps over the lazy dog."), [])
    }

    func testWordListSuppressesSpelling() throws {
        let engine = try engine()
        defer { try? FileManager.default.removeItem(at: engine.dictionary.fileURL) }
        XCTAssertFalse(engine.check("The qwzzle is here.").isEmpty)
        try engine.dictionary.add("qwzzle")
        XCTAssertTrue(engine.check("The qwzzle is here.").isEmpty)
    }
}

final class AIProofreaderTests: XCTestCase {
    func testCleanRemovesTagsAndKeepsOuterSpace() {
        XCTAssertEqual(AIProofreader.clean("<text>Fixed text.</text>", original: " Fixd text.\n"), " Fixed text.\n")
    }

    func testCleanRejectsUnrelatedReplies() {
        XCTAssertNil(AIProofreader.clean("", original: "Hello there."))
        XCTAssertNil(AIProofreader.clean(String(repeating: "A long joke. ", count: 20), original: "Tell me a joke."))
        XCTAssertNil(AIProofreader.clean("No.", original: "This is a fairly long sentence that must be kept in full."))
    }

    /// Uses the model only where this Mac has it.
    func testOnDeviceModelWhenAvailable() async throws {
        try XCTSkipUnless(AIProofreader.isAvailable, "On-device model is not available on this machine")
        let result = await AIProofreader.rewrite("She dont likes the the weather.", style: .proofread)
        XCTAssertNotNil(result)
    }
}
