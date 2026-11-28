using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

namespace Spellify.Core;

/// <summary>How much text to check around the cursor when nothing is selected.</summary>
public enum CheckScope { WholeText, Paragraph, Line, Sentence, Word }

/// <summary>
/// Finds that text. The Mac app follows the same rules; shared/scope-cases.json tests both.
/// </summary>
public static class Scopes
{
    public static string Title(this CheckScope scope) => scope == CheckScope.WholeText ? "Whole text" : scope.ToString();

    /// <summary>
    /// The part of the text to check with the cursor at the given position, or null if there is
    /// nothing to check. A cursor in a gap picks the part before it.
    /// </summary>
    public static (int Start, int Length)? Range(this CheckScope scope, string text, int cursor)
    {
        if (scope == CheckScope.WholeText) return text.Length == 0 ? null : (0, text.Length);
        var units = Units(text);
        var parts = scope switch
        {
            CheckScope.Paragraph => Paragraphs(units),
            CheckScope.Line => Lines(units).Select(line => line.Trimmed(units)).OfType<Part>().ToList(),
            CheckScope.Sentence => Lines(units).SelectMany(line => Sentences(units, line)).ToList(),
            _ => Words(units),
        };
        var chosen = parts.FirstOrDefault(part => cursor >= part.From && cursor <= part.To)
            ?? parts.LastOrDefault(part => part.End <= cursor)
            ?? parts.FirstOrDefault();
        return chosen == null ? null : (chosen.Start, chosen.End - chosen.Start);
    }

    private readonly record struct Unit(Rune Rune, int Start, int End)
    {
        public bool IsBreak => Rune.Value is 0x0A or 0x0D or 0x2028 or 0x2029;
        public bool IsSpace => Rune.IsWhiteSpace(Rune);
        public bool IsWord => Rune.IsLetterOrDigit(Rune) || Rune.GetUnicodeCategory(Rune) is
            UnicodeCategory.NonSpacingMark or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark
            or UnicodeCategory.LetterNumber or UnicodeCategory.OtherNumber;
        public bool IsOneOf(string characters) => Rune.IsBmp && characters.Contains((char)Rune.Value);
    }

    /// <summary>Text to check, and the cursor positions (From to To) that belong to it.</summary>
    private sealed record Part(int Start, int End, int From, int To);

    /// <summary>A line without its line break: units First up to, not including, Last.</summary>
    private sealed record TextLine(int First, int Last, int From, int To)
    {
        /// <summary>The line without surrounding spaces, or null if it is blank.</summary>
        public Part? Trimmed(IReadOnlyList<Unit> units)
        {
            var first = First;
            while (first < Last && units[first].IsSpace) first++;
            if (first == Last) return null;
            var last = Last - 1;
            while (units[last].IsSpace) last--;
            return new Part(units[first].Start, units[last].End, From, To);
        }
    }

    private static List<Unit> Units(string text)
    {
        var units = new List<Unit>(text.Length);
        var position = 0;
        foreach (var rune in text.EnumerateRunes())
        {
            units.Add(new Unit(rune, position, position + rune.Utf16SequenceLength));
            position += rune.Utf16SequenceLength;
        }
        return units;
    }

    private static List<TextLine> Lines(IReadOnlyList<Unit> units)
    {
        var result = new List<TextLine>();
        int first = 0, position = 0;
        for (var index = 0; index < units.Count; index++)
        {
            var unit = units[index];
            if (!unit.IsBreak) continue;
            result.Add(new TextLine(first, index, position, unit.Start));
            // Carriage return and line feed together are one break.
            if (unit.Rune.Value == 0x0D && index + 1 < units.Count && units[index + 1].Rune.Value == 0x0A) index++;
            position = units[index].End;
            first = index + 1;
        }
        result.Add(new TextLine(first, units.Count, position, units.Count == 0 ? 0 : units[^1].End));
        return result;
    }

    /// <summary>Lines of text with no blank line between them.</summary>
    private static List<Part> Paragraphs(IReadOnlyList<Unit> units)
    {
        var result = new List<Part>();
        Part? current = null;
        foreach (var line in Lines(units))
        {
            var part = line.Trimmed(units);
            if (part != null)
            {
                current = current == null ? part : current with { End = part.End, To = part.To };
            }
            else if (current != null)
            {
                result.Add(current);
                current = null;
            }
        }
        if (current != null) result.Add(current);
        return result;
    }

    private static readonly HashSet<string> Abbreviations =
        new(StringComparer.OrdinalIgnoreCase)
        {
            "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "e.g", "i.e", "a.m", "p.m",
        };

    private static List<Part> Sentences(IReadOnlyList<Unit> units, TextLine line)
    {
        var result = new List<Part>();
        var first = -1;
        void Close(int last)
        {
            if (first < 0) return;
            int from = units[first].Start, to = units[last].End;
            result.Add(new Part(from, to, from, to));
            first = -1;
        }

        var index = line.First;
        while (index < line.Last)
        {
            var unit = units[index];
            if (first < 0)
            {
                if (unit.IsSpace) { index++; continue; }
                first = index;
            }
            if (unit.IsOneOf(".!?…"))
            {
                var last = index;
                while (last + 1 < line.Last && units[last + 1].IsOneOf(".!?…\"')]”’")) last++;
                var ends = last + 1 == line.Last || units[last + 1].IsSpace;
                if (ends && !(unit.IsOneOf(".") && IsAbbreviation(units, index, line.First))) Close(last);
                index = last + 1;
                continue;
            }
            index++;
        }
        for (var last = line.Last - 1; last >= line.First; last--)
        {
            if (units[last].IsSpace) continue;
            Close(last);
            break;
        }
        return result;
    }

    /// <summary>True if the full stop belongs to a short form such as "Dr." or an initial.</summary>
    private static bool IsAbbreviation(IReadOnlyList<Unit> units, int index, int lowerBound)
    {
        var start = index;
        while (start > lowerBound && (units[start - 1].IsWord || units[start - 1].IsOneOf("."))) start--;
        var word = new StringBuilder();
        for (var i = start; i < index; i++) word.Append(units[i].Rune.ToString());
        if (index - start == 1 && Rune.IsUpper(units[start].Rune) && word.ToString() != "I") return true;
        return Abbreviations.Contains(word.ToString());
    }

    /// <summary>Runs of letters and digits, keeping apostrophes and hyphens inside a word.</summary>
    private static List<Part> Words(IReadOnlyList<Unit> units)
    {
        var result = new List<Part>();
        var first = -1;
        void Close(int last)
        {
            if (first < 0) return;
            int from = units[first].Start, to = units[last].End;
            result.Add(new Part(from, to, from, to));
            first = -1;
        }

        for (var index = 0; index < units.Count; index++)
        {
            var unit = units[index];
            var joins = unit.IsOneOf("'’-") && first >= 0 && index + 1 < units.Count && units[index + 1].IsWord;
            if (unit.IsWord || joins)
            {
                if (first < 0) first = index;
            }
            else Close(index - 1);
        }
        Close(units.Count - 1);
        return result;
    }
}
