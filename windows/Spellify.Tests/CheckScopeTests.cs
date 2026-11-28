using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Spellify.App;
using Spellify.Core;
using Xunit;

namespace Spellify.Tests;

public class CheckScopeTests
{
    private const string Text = "First line.\r\nI has teh cat. It sat.\r\nLast line.";

    private static FakeDesktop At(string marker) =>
        new(Text) { Caret = Text.IndexOf(marker, StringComparison.Ordinal) + marker.Length };

    private static string SharedFile(string name)
    {
        for (var folder = new DirectoryInfo(AppContext.BaseDirectory); folder != null; folder = folder.Parent)
        {
            var path = Path.Combine(folder.FullName, "shared", name);
            if (File.Exists(path)) return path;
        }
        throw new FileNotFoundException(name);
    }

    /// <summary>The same cases run against the Mac app.</summary>
    [Fact]
    public void SharedCases()
    {
        using var document = JsonDocument.Parse(File.ReadAllText(SharedFile("scope-cases.json")));
        var failures = new List<string>();
        var cases = document.RootElement.EnumerateArray().ToList();
        Assert.True(cases.Count > 30);
        foreach (var item in cases)
        {
            var scope = Enum.Parse<CheckScope>(item.GetProperty("scope").GetString()!, ignoreCase: true);
            var marked = item.GetProperty("text").GetString()!;
            var cursor = marked.IndexOf('|');
            var text = marked.Remove(cursor, 1);
            var range = scope.Range(text, cursor);
            var found = range is { } part ? text.Substring(part.Start, part.Length) : null;
            var expected = item.GetProperty("expected").GetString();
            if (found != expected) failures.Add($"{scope}: {marked} -> {found ?? "nothing"}");
        }
        Assert.True(failures.Count == 0, string.Join(Environment.NewLine, failures));
    }

    [Fact]
    public void EveryCursorPositionGivesAValidRange()
    {
        const string text = "  Dr. A. Smith said: \"teh end!\" \U0001F44D\r\n\r\nNew line... ok\u2028x ";
        foreach (var scope in Enum.GetValues<CheckScope>())
            for (var cursor = 0; cursor <= text.Length; cursor++)
            {
                var range = scope.Range(text, cursor);
                Assert.NotNull(range);
                var (start, length) = range.Value;
                Assert.True(start >= 0 && length > 0 && start + length <= text.Length, $"{scope} {cursor}");
                Assert.False(char.IsLowSurrogate(text[start]));
                Assert.False(char.IsHighSurrogate(text[start + length - 1]));
            }
    }

    [Fact]
    public async Task ChecksOnlyTheSentenceAtTheCursorAndKeepsTheRest()
    {
        var desktop = At("teh");
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync(CheckScope.Sentence);
        Assert.Equal("I has teh cat.", capture.Text);
        Assert.Equal(CaptureScope.Part, capture.Scope);
        Assert.True(capture.StartsSentence);
        await session.ReplaceAsync(capture, "I have the cat.");
        Assert.Equal("First line.\nI have the cat. It sat.\nLast line.", desktop.Text.Replace("\r\n", "\n"));
    }

    [Fact]
    public async Task SwitchingScopeKeepsTheCursorPosition()
    {
        var session = new TextSession(At("teh"));
        var whole = await session.CaptureAsync();
        Assert.True(whole.CanChangeScope);
        var word = session.Narrow(whole, CheckScope.Word);
        Assert.Equal("teh", word.Text);
        Assert.False(word.StartsSentence);
        Assert.Equal("I has teh cat. It sat.", session.Narrow(word, CheckScope.Line).Text);
        Assert.Equal(CaptureScope.WholeField, session.Narrow(word, CheckScope.WholeText).Scope);
    }

    [Fact]
    public async Task ASelectionOrUnknownCursorIgnoresTheChosenScope()
    {
        var selected = await new TextSession(new FakeDesktop(Text) { Start = 0, Length = 5 }).CaptureAsync(CheckScope.Word);
        Assert.Equal("First", selected.Text);
        Assert.False(selected.CanChangeScope);
        var unknown = await new TextSession(new FakeDesktop("teh end")).CaptureAsync(CheckScope.Word);
        Assert.Equal("teh end", unknown.Text);
        Assert.False(unknown.CanChangeScope);
    }

    [Fact]
    public async Task TextChangedAfterReadingIsLeftAlone()
    {
        var desktop = At("teh");
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync(CheckScope.Word);
        desktop.Text += " more";
        var error = await Assert.ThrowsAsync<ReplaceException>(() => session.ReplaceAsync(capture, "the"));
        Assert.Equal(ReplaceProblem.TextChanged, error.Problem);
        Assert.Empty(desktop.Pastes);
    }

    [Fact]
    public void TheChoiceIsRemembered()
    {
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".txt");
        var setting = new ScopeSetting(path);
        Assert.Equal(CheckScope.WholeText, setting.Load());
        setting.Save(CheckScope.Paragraph);
        Assert.Equal(CheckScope.Paragraph, new ScopeSetting(path).Load());
        File.WriteAllText(path, "99");
        Assert.Equal(CheckScope.WholeText, setting.Load());
        File.Delete(path);
    }

    [Fact]
    public void WindowOffersTheChoiceWithALabelledBox() => Sta.Run(() =>
    {
        using var form = new SuggestionForm("teh cat", Array.Empty<Issue>(), CheckScope.Sentence);
        var asked = new List<CheckScope>();
        form.ChangeScope += asked.Add;
        form.Show();
        Assert.Equal("Check", form.Check.AccessibilityObject.Name);
        Assert.Equal("Sentence", form.Check.SelectedItem);
        form.Check.SelectedIndex = (int)CheckScope.Word;
        Assert.Equal(new[] { CheckScope.Word }, asked);
        form.ShowText("teh", Array.Empty<Issue>(), CheckScope.Word);
        Assert.Equal("teh", form.CorrectedText);
        form.RejectScope("This text field is empty.");
        Assert.Equal("Word", form.Check.SelectedItem);
        Assert.Single(asked);
    });
}
