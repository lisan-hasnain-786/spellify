using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Spellify.Core;

/// <summary>
/// Applies the grammar and word-choice rules in shared/rules.json.
/// The Mac app implements the same behaviour; shared/test-cases.json tests both.
/// </summary>
public sealed class RuleEngine
{
    private sealed record Definition(string Id, string Category, string Message, string Pattern,
        string[] Replacements, bool CaseSensitive = false, bool Capitalize = false);

    private sealed record RuleFile(Definition[] Rules);

    private readonly List<(Definition Definition, Regex Regex)> _rules;

    public int Count => _rules.Count;

    public RuleEngine(string json)
    {
        var file = JsonSerializer.Deserialize<RuleFile>(json, new JsonSerializerOptions { PropertyNameCaseInsensitive = true })
                   ?? throw new InvalidDataException("The rules file is empty.");
        _rules = file.Rules.Select(rule =>
        {
            var options = RegexOptions.CultureInvariant;
            if (!rule.CaseSensitive) options |= RegexOptions.IgnoreCase;
            return (rule, new Regex(rule.Pattern, options, TimeSpan.FromSeconds(1)));
        }).ToList();
    }

    /// <summary>The rules built into the app.</summary>
    public static RuleEngine LoadBuiltIn()
    {
        using var stream = typeof(RuleEngine).Assembly.GetManifestResourceStream("rules.json")
                           ?? throw new InvalidDataException("The rules file is missing.");
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return new RuleEngine(reader.ReadToEnd());
    }

    /// <summary>
    /// Returns issues in rule order, which is also their priority when they overlap.
    /// Pass startsSentence: false for text taken from the middle of a sentence.
    /// </summary>
    public List<Issue> Check(string text, bool startsSentence = true)
    {
        // Curly apostrophes match like straight ones. Both are one UTF-16 unit, so positions stay valid.
        var normalised = text.Replace('’', '\'');
        var usesCurly = text.Contains('’');
        var issues = new List<Issue>();

        foreach (var (definition, regex) in _rules)
        {
            if (!startsSentence && definition.Id == "capital-start") continue;
            foreach (Match match in regex.Matches(normalised))
            {
                if (match.Length == 0) continue;
                var found = text.Substring(match.Index, match.Length);
                var suggestions = new List<string>();
                foreach (var template in definition.Replacements)
                {
                    var suggestion = Expand(template, match);
                    if (definition.Capitalize) suggestion = Capitalise(suggestion);
                    else if (!definition.CaseSensitive) suggestion = MatchCase(match.Value, suggestion);
                    if (usesCurly) suggestion = suggestion.Replace('\'', '’');
                    if (suggestion != found) suggestions.Add(suggestion);
                }
                if (suggestions.Count == 0) continue;
                issues.Add(new Issue(match.Index, match.Length, found, suggestions,
                    definition.Category, definition.Message, IssueSource.Rule));
            }
        }
        return issues;
    }

    /// <summary>Expands $0…$9 to captured groups and $^1 to a captured group with a capital first letter.</summary>
    private static string Expand(string template, Match match)
    {
        var result = new StringBuilder();
        for (var i = 0; i < template.Length; i++)
        {
            if (template[i] != '$') { result.Append(template[i]); continue; }
            var next = i + 1;
            var capitalise = next < template.Length && template[next] == '^';
            if (capitalise) next++;
            if (next >= template.Length || !char.IsAsciiDigit(template[next]) || template[next] - '0' >= match.Groups.Count)
            {
                result.Append('$');
                continue;
            }
            var group = match.Groups[template[next] - '0'].Value;
            result.Append(capitalise ? Capitalise(group) : group);
            i = next;
        }
        return result.ToString();
    }

    private static string Capitalise(string word) =>
        word.Length == 0 ? word : char.ToUpperInvariant(word[0]) + word[1..];

    private static string MatchCase(string original, string suggestion)
    {
        var letters = original.Where(char.IsLetter).ToList();
        if (letters.Count > 1 && letters.All(char.IsUpper)) return suggestion.ToUpperInvariant();
        return original.Length > 0 && char.IsUpper(original[0]) ? Capitalise(suggestion) : suggestion;
    }
}
