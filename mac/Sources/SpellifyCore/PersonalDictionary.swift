import Foundation

/// The user's own word list. Words in it are never flagged.
/// Stored as a plain text file with one word per line.
public final class PersonalDictionary {
    public private(set) var words: [String] = []
    public let fileURL: URL

    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spellify", isDirectory: true)
            .appendingPathComponent("words.txt")
    }

    /// Comparison form of a word: case and apostrophe style do not matter.
    public static func key(_ word: String) -> String {
        word.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .lowercased()
    }

    public var keys: Set<String> { Set(words.map(Self.key)) }

    public init(fileURL: URL = PersonalDictionary.defaultURL) {
        self.fileURL = fileURL
        load()
    }

    public func load() {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            words = []
            // The next added word writes this file again, so keep a list that can't be read.
            let kept = fileURL.deletingLastPathComponent()
                .appendingPathComponent("words-unreadable-\(Int(Date().timeIntervalSince1970)).txt")
            if FileManager.default.fileExists(atPath: fileURL.path) { try? FileManager.default.moveItem(at: fileURL, to: kept) }
            return
        }
        words = []
        for line in content.split(whereSeparator: \.isNewline) { insert(String(line)) }
    }

    /// Returns false if the word is empty or already listed.
    @discardableResult
    public func add(_ word: String) throws -> Bool {
        guard insert(word) else { return false }
        try save()
        return true
    }

    public func remove(_ word: String) throws {
        words.removeAll { Self.key($0) == Self.key(word) }
        try save()
    }

    @discardableResult
    private func insert(_ word: String) -> Bool {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !keys.contains(Self.key(trimmed)) else { return false }
        words.append(trimmed)
        words.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return true
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try words.map { $0 + "\n" }.joined().write(to: fileURL, atomically: true, encoding: .utf8)
    }
}
