import Foundation

/// How much text to check around the cursor when nothing is selected.
/// The Windows app follows the same rules; `shared/scope-cases.json` tests both.
public enum CheckScope: String, CaseIterable, Sendable {
    case wholeText, paragraph, line, sentence, word

    public var title: String {
        switch self {
        case .wholeText: return "Whole text"
        case .paragraph: return "Paragraph"
        case .line: return "Line"
        case .sentence: return "Sentence"
        case .word: return "Word"
        }
    }

    /// The part of `text` to check with the cursor at `cursor` (a UTF-16 position),
    /// or nil if there is nothing to check. A cursor in a gap picks the part before it.
    public func range(in text: String, at cursor: Int) -> NSRange? {
        let characters = Self.characters(text)
        let parts: [Part]
        switch self {
        case .wholeText: return text.isEmpty ? nil : NSRange(location: 0, length: text.utf16.count)
        case .paragraph: parts = Self.paragraphs(characters)
        case .line: parts = Self.lines(characters).compactMap { $0.part(characters) }
        case .sentence: parts = Self.lines(characters).flatMap { Self.sentences(characters, in: $0) }
        case .word: parts = Self.words(characters)
        }
        let chosen = parts.first { $0.reach.contains(cursor) }
            ?? parts.last { $0.end <= cursor }
            ?? parts.first
        return chosen.map { NSRange(location: $0.start, length: $0.end - $0.start) }
    }

    private struct Unit {
        var scalar: Unicode.Scalar
        var start: Int
        var end: Int
        var isBreak: Bool { [0x0A, 0x0D, 0x2028, 0x2029].contains(scalar.value) }
        var isSpace: Bool { scalar.properties.isWhitespace }
        var isWord: Bool { CharacterSet.alphanumerics.contains(scalar) }
    }

    /// Text to check, and the cursor positions that belong to it.
    private struct Part {
        var start: Int
        var end: Int
        var reach: ClosedRange<Int>
    }

    /// A line without its line break, as positions in `characters`.
    private struct Line {
        var indices: Range<Int>
        var startPosition: Int
        var endPosition: Int

        /// The line without surrounding spaces, or nil if it is blank.
        func part(_ characters: [Unit]) -> Part? {
            guard let first = indices.first(where: { !characters[$0].isSpace }),
                  let last = indices.last(where: { !characters[$0].isSpace }) else { return nil }
            return Part(start: characters[first].start, end: characters[last].end, reach: startPosition...endPosition)
        }
    }

    private static func characters(_ text: String) -> [Unit] {
        var position = 0
        return text.unicodeScalars.map { scalar in
            let start = position
            position += scalar.utf16.count
            return Unit(scalar: scalar, start: start, end: position)
        }
    }

    private static func lines(_ characters: [Unit]) -> [Line] {
        var result: [Line] = []
        var first = 0
        var position = 0
        var index = 0
        while index < characters.count {
            let character = characters[index]
            guard character.isBreak else { index += 1; continue }
            result.append(Line(indices: first..<index, startPosition: position, endPosition: character.start))
            // Carriage return and line feed together are one break.
            if character.scalar.value == 0x0D, index + 1 < characters.count, characters[index + 1].scalar.value == 0x0A {
                index += 1
            }
            position = characters[index].end
            index += 1
            first = index
        }
        result.append(Line(indices: first..<characters.count, startPosition: position,
                           endPosition: characters.last?.end ?? 0))
        return result
    }

    /// Lines of text with no blank line between them.
    private static func paragraphs(_ characters: [Unit]) -> [Part] {
        var result: [Part] = []
        var current: Part?
        for line in lines(characters) {
            if let part = line.part(characters) {
                if let open = current {
                    current = Part(start: open.start, end: part.end, reach: open.reach.lowerBound...part.reach.upperBound)
                } else {
                    current = part
                }
            } else if let open = current {
                result.append(open)
                current = nil
            }
        }
        if let current { result.append(current) }
        return result
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "e.g", "i.e", "a.m", "p.m",
    ]

    private static func sentences(_ characters: [Unit], in line: Line) -> [Part] {
        var result: [Part] = []
        var first: Int?
        var index = line.indices.lowerBound
        func close(at last: Int) {
            guard let start = first else { return }
            let from = characters[start].start, to = characters[last].end
            result.append(Part(start: from, end: to, reach: from...to))
            first = nil
        }
        while index < line.indices.upperBound {
            let character = characters[index]
            if first == nil {
                if character.isSpace { index += 1; continue }
                first = index
            }
            if ".!?…".unicodeScalars.contains(character.scalar) {
                var last = index
                while last + 1 < line.indices.upperBound, ".!?…\"')]”’".unicodeScalars.contains(characters[last + 1].scalar) {
                    last += 1
                }
                let ends = last + 1 == line.indices.upperBound || characters[last + 1].isSpace
                if ends, !(character.scalar == "." && isAbbreviation(characters, before: index, from: line.indices.lowerBound)) {
                    close(at: last)
                }
                index = last + 1
                continue
            }
            index += 1
        }
        if let last = line.indices.last(where: { !characters[$0].isSpace }) { close(at: last) }
        return result
    }

    /// True if the full stop at `index` belongs to a short form such as "Dr." or an initial.
    private static func isAbbreviation(_ characters: [Unit], before index: Int, from lowerBound: Int) -> Bool {
        var start = index
        while start > lowerBound, characters[start - 1].isWord || characters[start - 1].scalar == "." { start -= 1 }
        let scalars = characters[start..<index].map(\.scalar)
        var word = ""
        word.unicodeScalars.append(contentsOf: scalars)
        if scalars.count == 1, scalars[0].properties.isUppercase, word != "I" { return true }
        return abbreviations.contains(word.lowercased())
    }

    /// Runs of letters and digits, keeping apostrophes and hyphens inside a word.
    private static func words(_ characters: [Unit]) -> [Part] {
        var result: [Part] = []
        var first: Int?
        for index in characters.indices {
            let character = characters[index]
            let joins = "'’-".unicodeScalars.contains(character.scalar) && first != nil
                && index + 1 < characters.count && characters[index + 1].isWord
            if character.isWord || joins {
                if first == nil { first = index }
            } else if let start = first {
                let from = characters[start].start, to = characters[index - 1].end
                result.append(Part(start: from, end: to, reach: from...to))
                first = nil
            }
        }
        if let start = first, let end = characters.last?.end {
            result.append(Part(start: characters[start].start, end: end, reach: characters[start].start...end))
        }
        return result
    }
}
