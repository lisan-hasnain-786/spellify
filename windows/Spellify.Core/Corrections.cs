using System.Text.RegularExpressions;

namespace Spellify.Core;

/// <summary>Where a suggestion came from. Lower values win when two sources flag overlapping text.</summary>
public enum IssueSource { Rule, Spelling }

/// <summary>One problem found in the text. Start and Length are in UTF-16 units.</summary>
public sealed record Issue(int Start, int Length, string Original, IReadOnlyList<string> Suggestions,
    string Category, string Message, IssueSource Source)
{
    public int End => Start + Length;

    public bool Overlaps(int start, int end) => Start < end && start < End;
}

public static class Corrector
{
    private static readonly Regex Links = new(@"(?:https?://|www\.)\S+|(?<![\w.+-])[\w.+-]+@[\w-]+(?:\.[\w-]+)+",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    /// <summary>
    /// Combines issues from several checkers into a sorted list with no overlaps.
    /// Issues covering exactly the same text have their suggestions joined.
    /// URLs and email addresses are never flagged.
    /// </summary>
    public static List<Issue> Merge(IEnumerable<Issue> issues, string text, ISet<string>? ignoredWords = null)
    {
        var links = Links.Matches(text).Cast<Match>().ToList();
        var kept = new List<Issue>();
        // OrderBy is stable, so earlier rules keep priority over later ones.
        foreach (var issue in Capitalising(issues).OrderBy(i => (int)i.Source))
        {
            if (ignoredWords?.Contains(PersonalDictionary.Key(issue.Original)) == true) continue;
            if (links.Any(link => issue.Overlaps(link.Index, link.Index + link.Length))) continue;
            var same = kept.FindIndex(k => k.Start == issue.Start && k.Length == issue.Length);
            if (same >= 0)
            {
                kept[same] = kept[same] with { Suggestions = kept[same].Suggestions.Union(issue.Suggestions).ToList() };
                continue;
            }
            if (kept.Any(k => k.Overlaps(issue.Start, issue.End))) continue;
            kept.Add(issue);
        }
        return kept.Select(i => i.Suggestions.Count > 8 ? i with { Suggestions = i.Suggestions.Take(8).ToList() } : i)
            .OrderBy(i => i.Start)
            .ToList();
    }

    /// <summary>
    /// Where a word needs a capital letter and also another correction, such as a spelling
    /// fix at the start of a sentence, capitalises that correction.
    /// </summary>
    private static List<Issue> Capitalising(IEnumerable<Issue> issues)
    {
        var all = issues.ToList();
        var capitals = all.Where(i => i.Category == "Capitalization").Select(i => i.Start).ToHashSet();
        var fixedStarts = new HashSet<int>();
        var result = all.Select(issue =>
        {
            if (issue.Category == "Capitalization" || !capitals.Contains(issue.Start) || issue.Suggestions.Count == 0)
                return issue;
            fixedStarts.Add(issue.Start);
            return issue with
            {
                Suggestions = issue.Suggestions
                    .Select(s => s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..]).Distinct().ToList(),
            };
        }).ToList();
        result.RemoveAll(i => i.Category == "Capitalization" && fixedStarts.Contains(i.Start));
        return result;
    }

    /// <summary>Applies the chosen suggestion of each issue. A null choice leaves that issue unchanged.</summary>
    public static string Apply(IReadOnlyList<Issue> issues, IReadOnlyList<int?> choices, string text)
    {
        var result = new System.Text.StringBuilder(text);
        for (var index = issues.Count - 1; index >= 0; index--)
        {
            var issue = issues[index];
            if (index >= choices.Count || choices[index] is not int choice) continue;
            if (choice < 0 || choice >= issue.Suggestions.Count) continue;
            result.Remove(issue.Start, issue.Length).Insert(issue.Start, issue.Suggestions[choice]);
        }
        return result.ToString();
    }

    /// <summary>The first suggestion for every issue that has one.</summary>
    public static List<int?> DefaultChoices(IEnumerable<Issue> issues) =>
        issues.Select(i => i.Suggestions.Count == 0 ? (int?)null : 0).ToList();
}
