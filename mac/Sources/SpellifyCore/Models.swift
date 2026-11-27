import Foundation

/// Where a suggestion came from. Lower raw values win when two sources flag overlapping text.
public enum IssueSource: Int, Sendable {
    case rule, grammar, spelling, autocorrect
}

/// One problem found in the text. `range` is in UTF-16 units, as used by `NSString`.
public struct Issue: Equatable, Sendable {
    public var range: NSRange
    public var original: String
    public var suggestions: [String]
    public var category: String
    public var message: String
    public var source: IssueSource

    public init(range: NSRange, original: String, suggestions: [String], category: String, message: String, source: IssueSource) {
        self.range = range
        self.original = original
        self.suggestions = suggestions
        self.category = category
        self.message = message
        self.source = source
    }
}

public enum Corrector {
    /// Combines issues from several checkers into a sorted list with no overlaps.
    /// Issues covering exactly the same text have their suggestions joined.
    /// URLs and email addresses are never flagged.
    public static func merge(_ issues: [Issue], in text: String, ignoring words: Set<String> = []) -> [Issue] {
        let protected = protectedRanges(in: text)
        let ordered = capitalising(issues).enumerated().sorted {
            ($0.element.source.rawValue, $0.offset) < ($1.element.source.rawValue, $1.offset)
        }.map(\.element)

        var kept: [Issue] = []
        for issue in ordered {
            if words.contains(PersonalDictionary.key(issue.original)) { continue }
            if protected.contains(where: { NSIntersectionRange($0, issue.range).length > 0 }) { continue }
            if let index = kept.firstIndex(where: { $0.range == issue.range }) {
                for suggestion in issue.suggestions where !kept[index].suggestions.contains(suggestion) {
                    kept[index].suggestions.append(suggestion)
                }
                continue
            }
            if kept.contains(where: { NSIntersectionRange($0.range, issue.range).length > 0 }) { continue }
            kept.append(issue)
        }
        for index in kept.indices where kept[index].suggestions.count > 8 {
            kept[index].suggestions = Array(kept[index].suggestions.prefix(8))
        }
        return kept.sorted { $0.range.location < $1.range.location }
    }

    /// Applies the chosen suggestion of each issue. `choices[i] == nil` leaves issue `i` unchanged.
    public static func apply(_ issues: [Issue], choices: [Int?], to text: String) -> String {
        let result = NSMutableString(string: text)
        for index in issues.indices.sorted(by: { issues[$0].range.location > issues[$1].range.location }) {
            guard index < choices.count, let choice = choices[index],
                  issues[index].suggestions.indices.contains(choice) else { continue }
            result.replaceCharacters(in: issues[index].range, with: issues[index].suggestions[choice])
        }
        return result as String
    }

    /// The first suggestion for every issue that has one.
    public static func defaultChoices(for issues: [Issue]) -> [Int?] {
        issues.map { $0.suggestions.isEmpty ? nil : 0 }
    }

    /// Where a word needs a capital letter and also another correction, such as a spelling
    /// fix at the start of a sentence, capitalises that correction.
    private static func capitalising(_ issues: [Issue]) -> [Issue] {
        let capitals = Set(issues.filter { $0.category == "Capitalization" }.map(\.range.location))
        var fixed = Set<Int>()
        var result = issues.map { issue -> Issue in
            guard issue.category != "Capitalization", capitals.contains(issue.range.location),
                  !issue.suggestions.isEmpty else { return issue }
            fixed.insert(issue.range.location)
            var changed = issue
            changed.suggestions = []
            for suggestion in issue.suggestions.map({ $0.prefix(1).uppercased() + $0.dropFirst() })
            where !changed.suggestions.contains(suggestion) {
                changed.suggestions.append(suggestion)
            }
            return changed
        }
        result.removeAll { $0.category == "Capitalization" && fixed.contains($0.range.location) }
        return result
    }

    private static func protectedRanges(in text: String) -> [NSRange] {
        let pattern = #"(?:https?://|www\.)\S+|(?<![\w.+-])[\w.+-]+@[\w-]+(?:\.[\w-]+)+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }
}

/// The smallest single replacement that turns one string into another.
public struct TextEdit: Equatable, Sendable {
    public var range: NSRange
    public var replacement: String

    public init(range: NSRange, replacement: String) {
        self.range = range
        self.replacement = replacement
    }

    public static func between(_ old: String, _ new: String) -> TextEdit? {
        if old.utf16.elementsEqual(new.utf16) { return nil }
        // Compare whole characters so that an emoji or accented letter is never split.
        let a = Array(old), b = Array(new)
        var prefix = 0
        while prefix < a.count, prefix < b.count, same(a[prefix], b[prefix]) { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, same(a[a.count - 1 - suffix], b[b.count - 1 - suffix]) { suffix += 1 }
        let location = String(a[0..<prefix]).utf16.count
        let length = String(a[prefix..<(a.count - suffix)]).utf16.count
        return TextEdit(range: NSRange(location: location, length: length),
                        replacement: String(b[prefix..<(b.count - suffix)]))
    }

    /// The separate replacements that turn one string into another, in order. Changing only
    /// these keeps any formatting in the text between them. Changes closer together than
    /// `gap` characters are joined.
    public static func hunks(_ old: String, _ new: String, gap: Int = 3) -> [TextEdit] {
        guard between(old, new) != nil else { return [] }
        // Compare exact code units so that, say, a re-encoded accent counts as a change.
        let a = old.map { Array(String($0).utf16) }, b = new.map { Array(String($0).utf16) }
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var spans: [(a: Range<Int>, b: Range<Int>)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if removed.contains(i) || inserted.contains(j) {
                let startA = i, startB = j
                while removed.contains(i) || inserted.contains(j) {
                    if removed.contains(i) { i += 1 } else { j += 1 }
                }
                if let last = spans.last, startA - last.a.upperBound < gap {
                    spans[spans.count - 1] = (last.a.lowerBound..<i, last.b.lowerBound..<j)
                } else {
                    spans.append((startA..<i, startB..<j))
                }
            } else {
                i += 1
                j += 1
            }
        }
        let characters = Array(new)
        var offsets = [0]
        for units in a { offsets.append(offsets[offsets.count - 1] + units.count) }
        return spans.map { span in
            TextEdit(range: NSRange(location: offsets[span.a.lowerBound],
                                    length: offsets[span.a.upperBound] - offsets[span.a.lowerBound]),
                     replacement: String(characters[span.b]))
        }
    }

    /// An edit that both removes and inserts something, made by taking in a neighbouring
    /// character. Some apps ignore the pasting of an empty string.
    public func widened(in old: String) -> TextEdit {
        let string = old as NSString
        guard range.length == 0 || replacement.isEmpty, string.length > range.length else { return self }
        if range.location > 0 {
            let before = string.rangeOfComposedCharacterSequence(at: range.location - 1)
            return TextEdit(range: NSUnionRange(before, range), replacement: string.substring(with: before) + replacement)
        }
        let after = string.rangeOfComposedCharacterSequence(at: NSMaxRange(range))
        return TextEdit(range: NSUnionRange(range, after), replacement: replacement + string.substring(with: after))
    }

    private static func same(_ x: Character, _ y: Character) -> Bool {
        x.utf16.elementsEqual(y.utf16)
    }
}
