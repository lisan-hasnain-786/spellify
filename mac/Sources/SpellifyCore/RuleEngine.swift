import Foundation

/// Applies the grammar and word-choice rules in `shared/rules.json`.
/// The Windows app implements the same behaviour; `shared/test-cases.json` tests both.
public struct RuleEngine: Sendable {
    struct Definition: Decodable {
        var id: String
        var category: String
        var message: String
        var pattern: String
        var replacements: [String]
        var caseSensitive: Bool?
        var capitalize: Bool?
    }

    private struct RuleFile: Decodable { var rules: [Definition] }

    private struct Rule: @unchecked Sendable {
        var definition: Definition
        var regex: NSRegularExpression
    }

    private let rules: [Rule]

    public var count: Int { rules.count }

    public init(data: Data) throws {
        rules = try JSONDecoder().decode(RuleFile.self, from: data).rules.map { definition in
            let options: NSRegularExpression.Options = definition.caseSensitive == true ? [] : .caseInsensitive
            return Rule(definition: definition,
                        regex: try NSRegularExpression(pattern: definition.pattern, options: options))
        }
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    /// Returns issues in rule order, which is also their priority when they overlap.
    /// Pass `startsSentence: false` for text taken from the middle of a sentence.
    public func check(_ text: String, startsSentence: Bool = true) -> [Issue] {
        let original = text as NSString
        // Curly apostrophes match like straight ones. Both are one UTF-16 unit, so ranges stay valid.
        let normalised = text.replacingOccurrences(of: "\u{2019}", with: "'")
        let usesCurly = text.contains("\u{2019}")
        let all = NSRange(location: 0, length: original.length)

        var issues: [Issue] = []
        for rule in rules where startsSentence || rule.definition.id != "capital-start" {
            for match in rule.regex.matches(in: normalised, range: all) where match.range.length > 0 {
                let found = original.substring(with: match.range)
                let matched = (normalised as NSString).substring(with: match.range)
                var suggestions: [String] = []
                for template in rule.definition.replacements {
                    var suggestion = Self.expand(template, match: match, in: normalised as NSString)
                    if rule.definition.capitalize == true {
                        suggestion = Self.capitalised(suggestion)
                    } else if rule.definition.caseSensitive != true {
                        suggestion = Self.matchCase(of: matched, in: suggestion)
                    }
                    if usesCurly { suggestion = suggestion.replacingOccurrences(of: "'", with: "\u{2019}") }
                    if suggestion != found { suggestions.append(suggestion) }
                }
                if suggestions.isEmpty { continue }
                issues.append(Issue(range: match.range, original: found, suggestions: suggestions,
                                    category: rule.definition.category, message: rule.definition.message,
                                    source: .rule))
            }
        }
        return issues
    }

    /// Expands `$0`…`$9` to captured groups and `$^1` to a captured group with a capital first letter.
    static func expand(_ template: String, match: NSTextCheckingResult, in text: NSString) -> String {
        var result = ""
        var characters = template[...]
        while let character = characters.popFirst() {
            guard character == "$" else { result.append(character); continue }
            var capitalise = false
            if characters.first == "^" { capitalise = true; characters.removeFirst() }
            guard let digit = characters.first?.wholeNumberValue, digit < match.numberOfRanges else {
                result.append("$"); continue
            }
            characters.removeFirst()
            let range = match.range(at: digit)
            let group = range.location == NSNotFound ? "" : text.substring(with: range)
            result += capitalise ? capitalised(group) : group
        }
        return result
    }

    static func capitalised(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }

    static func matchCase(of original: String, in suggestion: String) -> String {
        let letters = original.filter(\.isLetter)
        if letters.count > 1, letters.allSatisfy(\.isUppercase) { return suggestion.uppercased() }
        if let first = original.first, first.isUppercase { return capitalised(suggestion) }
        return suggestion
    }
}
