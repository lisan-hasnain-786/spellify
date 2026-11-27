import Foundation

/// Runs every checker over a piece of text.
@MainActor
public struct CheckEngine {
    public let rules: RuleEngine
    public let dictionary: PersonalDictionary
    private let system = SystemChecker()

    public init(rules: RuleEngine, dictionary: PersonalDictionary) {
        self.rules = rules
        self.dictionary = dictionary
    }

    public func check(_ text: String, startsSentence: Bool = true) -> [Issue] {
        Corrector.merge(rules.check(text, startsSentence: startsSentence) + system.check(text),
                        in: text, ignoring: dictionary.keys)
    }
}
