using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Spellify.Core;
using Xunit;

[assembly: CollectionBehavior(DisableTestParallelization = true)]

namespace Spellify.Tests;

public class RuleEngineTests
{
    private static string SharedFile(string name)
    {
        for (var folder = new DirectoryInfo(AppContext.BaseDirectory); folder != null; folder = folder.Parent)
        {
            var path = Path.Combine(folder.FullName, "shared", name);
            if (File.Exists(path)) return path;
        }
        throw new FileNotFoundException(name);
    }

    /// <summary>The same cases run against the Mac engine.</summary>
    [Fact]
    public void SharedCases()
    {
        var rules = RuleEngine.LoadBuiltIn();
        using var document = JsonDocument.Parse(File.ReadAllText(SharedFile("test-cases.json")));
        var cases = document.RootElement.GetProperty("cases").EnumerateArray().ToList();
        Assert.True(cases.Count > 50);
        var failures = new List<string>();
        foreach (var item in cases)
        {
            var input = item.GetProperty("input").GetString()!;
            var expected = item.GetProperty("expected").GetString()!;
            var issues = Corrector.Merge(rules.Check(input), input);
            var result = Corrector.Apply(issues, Corrector.DefaultChoices(issues), input);
            if (result != expected) failures.Add($"{input} -> {result} (expected {expected})");
        }
        Assert.True(failures.Count == 0, string.Join(Environment.NewLine, failures));
    }

    [Fact]
    public void RulesLoadAndExpandCapitalisedGroups()
    {
        var rules = RuleEngine.LoadBuiltIn();
        Assert.True(rules.Count > 120);
        Assert.Contains(rules.Check("a test.it has one."), issue => issue.Suggestions.Contains("test. It"));
    }
}

public class CorrectorTests
{
    private static Issue Make(int start, int length, IssueSource source, string original = "x", params string[] suggestions) =>
        new(start, length, original, suggestions, "Test", "", source);

    [Fact]
    public void RulesWinOverlapsAndIdenticalRangesCombine()
    {
        var merged = Corrector.Merge(new[]
        {
            Make(0, 5, IssueSource.Spelling, "x", "spell"),
            Make(0, 5, IssueSource.Rule, "x", "rule"),
            Make(3, 4, IssueSource.Spelling, "x", "overlap"),
            Make(8, 2, IssueSource.Spelling, "x", "later"),
        }, "abcdefghijkl");
        Assert.Equal(new[] { "rule,spell", "later" }, merged.Select(i => string.Join(",", i.Suggestions)));
    }

    [Fact]
    public void LinksAndListedWordsAreNotFlagged()
    {
        const string text = "Zorb www.zorb.example";
        var issues = new[] { Make(0, 4, IssueSource.Spelling, "Zorb", "Orb"), Make(9, 4, IssueSource.Spelling, "zorb", "orb") };
        Assert.Single(Corrector.Merge(issues, text));
        Assert.Empty(Corrector.Merge(issues, text, new HashSet<string> { "zorb" }));
    }

    [Fact]
    public void ApplyHandlesChoicesAndLengthChanges()
    {
        var issues = new[] { Make(0, 1, IssueSource.Rule, "a", "AAA", "BB"), Make(2, 1, IssueSource.Rule, "b", "CC"), Make(4, 1, IssueSource.Spelling) };
        Assert.Equal("BB CC c", Corrector.Apply(issues, new int?[] { 1, 0, null }, "a b c"));
        Assert.Equal("a b c", Corrector.Apply(issues, new int?[] { null, null, null }, "a b c"));
    }
}

public class PersonalDictionaryTests
{
    [Fact]
    public void AddRemoveAndPersist()
    {
        var folder = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString());
        var path = Path.Combine(folder, "words.txt");
        try
        {
            var first = new PersonalDictionary(path);
            Assert.Empty(first.Words);
            Assert.True(first.Add(" Zorblat "));
            Assert.False(first.Add("zorblat"));
            Assert.False(first.Add("   "));
            Assert.True(first.Add("apple"));

            var second = new PersonalDictionary(path);
            Assert.Equal(new[] { "apple", "Zorblat" }, second.Words);
            second.Remove("ZORBLAT");
            Assert.Equal(new[] { "apple" }, new PersonalDictionary(path).Words);
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, true); }
    }
}
