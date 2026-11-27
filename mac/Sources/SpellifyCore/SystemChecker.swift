import AppKit

/// The spelling and grammar checker built in to macOS. Runs entirely on this Mac.
@MainActor
public struct SystemChecker {
    public init() {}

    public func check(_ text: String) -> [Issue] {
        let checker = NSSpellChecker.shared
        let tag = NSSpellChecker.uniqueSpellDocumentTag()
        defer { checker.closeSpellDocument(withTag: tag) }

        let string = text as NSString
        let types: NSTextCheckingResult.CheckingType = [.spelling, .grammar, .correction]
        let results = checker.check(text, range: NSRange(location: 0, length: string.length), types: types.rawValue,
                                    options: [:], inSpellDocumentWithTag: tag, orthography: nil, wordCount: nil)
        var issues: [Issue] = []
        for result in results {
            guard NSMaxRange(result.range) <= string.length else { continue }
            switch result.resultType {
            case .spelling:
                let word = string.substring(with: result.range)
                var suggestions = checker.guesses(forWordRange: result.range, in: text, language: nil,
                                                  inSpellDocumentWithTag: tag) ?? []
                if let best = checker.correction(forWordRange: result.range, in: text, language: checker.language(),
                                                 inSpellDocumentWithTag: tag) {
                    suggestions.removeAll { $0 == best }
                    suggestions.insert(best, at: 0)
                }
                issues.append(Issue(range: result.range, original: word, suggestions: Array(suggestions.prefix(6)),
                                    category: "Spelling", message: "Not found in the dictionary.", source: .spelling))
            case .correction:
                guard let replacement = result.replacementString else { continue }
                let word = string.substring(with: result.range)
                guard replacement != word else { continue }
                issues.append(Issue(range: result.range, original: word, suggestions: [replacement],
                                    category: "Spelling", message: "Suggested by macOS autocorrect.", source: .autocorrect))
            case .grammar:
                for detail in result.grammarDetails ?? [] {
                    guard let local = (detail["NSGrammarRange"] as? NSValue)?.rangeValue,
                          let corrections = detail["NSGrammarCorrections"] as? [String], !corrections.isEmpty else { continue }
                    let range = NSRange(location: result.range.location + local.location, length: local.length)
                    guard range.length > 0, NSMaxRange(range) <= string.length else { continue }
                    let message = detail["NSGrammarUserDescription"] as? String ?? "Possible grammar mistake."
                    issues.append(Issue(range: range, original: string.substring(with: range), suggestions: corrections,
                                        category: "Grammar", message: message, source: .grammar))
                }
            default:
                break
            }
        }
        return issues
    }
}
