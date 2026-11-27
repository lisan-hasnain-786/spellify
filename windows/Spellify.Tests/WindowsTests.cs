using System;
using System.Linq;
using System.Reflection;
using System.Runtime.ExceptionServices;
using System.Threading;
using System.Windows.Forms;
using Spellify.App;
using Spellify.Core;
using Xunit;

namespace Spellify.Tests;

internal static class Sta
{
    /// <summary>Windows Forms and the clipboard need a single-threaded apartment.</summary>
    public static void Run(Action action)
    {
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try { action(); }
            catch (Exception error) { failure = error; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Assert.True(thread.Join(TimeSpan.FromSeconds(60)), "timed out");
        if (failure != null) ExceptionDispatchInfo.Capture(failure).Throw();
    }
}

public class SpellCheckerTests
{
    [Fact]
    public void WindowsSpellCheckerFindsMistakes() => Sta.Run(() =>
    {
        var checker = new SpellChecker();
        Assert.True(checker.IsAvailable, "The Windows spell checker is not available on this machine");
        var issues = checker.Check("I definately recieved the message.");
        Assert.Contains(issues, i => i.Original == "definately" && i.Suggestions.Contains("definitely"));
        Assert.Contains(issues, i => i.Original == "recieved" && i.Suggestions.Contains("received"));
        Assert.Empty(checker.Check("The quick brown fox jumps over the lazy dog."));
    });

    [Fact]
    public void SpellingAtTheStartOfASentenceKeepsTheCapital() => Sta.Run(() =>
    {
        var words = new PersonalDictionary(System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid() + ".txt"));
        var engine = new CheckEngine(RuleEngine.LoadBuiltIn(), new SpellChecker(), words);
        const string text = "It rained. teh end.";
        var issues = engine.Check(text);
        Assert.Equal("It rained. The end.", Corrector.Apply(issues, Corrector.DefaultChoices(issues), text));
    });

    [Fact]
    public void RulesAndSpellCheckerWorkTogether() => Sta.Run(() =>
    {
        var words = new PersonalDictionary(System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid() + ".txt"));
        var engine = new CheckEngine(RuleEngine.LoadBuiltIn(), new SpellChecker(), words);
        const string text = "I has went to teh store and and buyed a apple.";
        var issues = engine.Check(text);
        Assert.Equal("I have gone to the store and bought an apple.",
            Corrector.Apply(issues, Corrector.DefaultChoices(issues), text));
    });
}

public class SuggestionFormTests
{
    private static SuggestionForm Make() => new("I has teh cat", new[]
    {
        new Issue(2, 3, "has", new[] { "have" }, "Grammar", "Use \"have\" with \"I\".", IssueSource.Rule),
        new Issue(6, 3, "teh", new[] { "the", "ten" }, "Spelling", "Not found in the dictionary.", IssueSource.Spelling),
    });

    private static void PressCommandKey(Form form, Keys keys)
    {
        var method = form.GetType().GetMethod("ProcessCmdKey", BindingFlags.Instance | BindingFlags.NonPublic)!;
        method.Invoke(form, new object[] { new Message(), keys });
    }

    [Fact]
    public void ShowsCorrectedTextAndLabelsEverything() => Sta.Run(() =>
    {
        using var form = Make();
        form.Show();
        Assert.Equal("I have the cat", form.CorrectedText);
        Assert.Equal("Spellify: 2 suggestions", form.Text);
        Assert.Equal("Corrected text", form.Corrected.AccessibilityObject.Name);
        Assert.Equal("Suggestions", form.Suggestions.AccessibilityObject.Name);
        Assert.Equal("Replace with", form.Replacement.AccessibilityObject.Name);
        Assert.Equal("Grammar: change \"has\" to \"have\"", form.Suggestions.Items[0]);
        Assert.Same(form.AcceptAction, form.AcceptButton);
        Assert.Same(form.CancelAction, form.CancelButton);
    });

    [Fact]
    public void TabVisitsEveryControlInOrder() => Sta.Run(() =>
    {
        using var form = Make();
        form.Show();
        var expected = new Control[]
        {
            form.Corrected, form.Suggestions, form.Replacement, form.AddButton,
            form.ListButton, form.CopyButton, form.CancelAction, form.AcceptAction,
        };
        var visited = new System.Collections.Generic.List<Control>();
        Control? current = null;
        for (var i = 0; i < 30 && visited.Count < expected.Length; i++)
        {
            current = form.GetNextControl(current, true) ?? form.GetNextControl(null, true);
            if (current is { CanSelect: true, TabStop: true }) visited.Add(current);
        }
        Assert.Equal(expected, visited);
        Assert.False(form.Corrected.AcceptsTab);
    });

    [Fact]
    public void ChoosingAndLeavingSuggestions() => Sta.Run(() =>
    {
        using var form = Make();
        form.Show();
        form.Suggestions.SelectedIndex = 1;
        Assert.Equal(new[] { "\"the\"", "\"ten\"", "Leave as it is" }, form.Replacement.Items.Cast<string>());
        form.Replacement.SelectedIndex = 1;
        Assert.Equal("I have ten cat", form.CorrectedText);
        form.Replacement.SelectedIndex = 2;
        Assert.Equal("I have teh cat", form.CorrectedText);
        Assert.Equal("Spelling: \"teh\", left as it is", form.Suggestions.Items[1]);
        Assert.Equal(1, form.Suggestions.SelectedIndex);
    });

    [Fact]
    public void ControlReturnAccepts() => Sta.Run(() =>
    {
        using var form = Make();
        form.Show();
        PressCommandKey(form, Keys.Control | Keys.Return);
        Assert.Equal("I have the cat", form.Result);
    });

    [Fact]
    public void CancelGivesNoResult() => Sta.Run(() =>
    {
        using var form = Make();
        var closed = false;
        form.FormClosed += (_, _) => closed = true;
        form.Show();
        form.CancelAction.PerformClick();
        Assert.True(closed);
        Assert.Null(form.Result);
    });

    [Fact]
    public void AddToListRemovesTheIssue() => Sta.Run(() =>
    {
        using var form = Make();
        string? added = null;
        form.AddWord += word => added = word;
        form.Show();
        form.Suggestions.SelectedIndex = 1;
        form.AddSelectedWord();
        Assert.Equal("teh", added);
        Assert.Single(form.Issues);
        Assert.Equal("I have teh cat", form.CorrectedText);
    });

    [Fact]
    public void NoProblems() => Sta.Run(() =>
    {
        using var form = new SuggestionForm("All good.", Array.Empty<Issue>());
        form.Show();
        Assert.Equal("Spellify: no problems found", form.Text);
        Assert.False(form.AcceptAction.Enabled);
        Assert.False(form.AddButton.Enabled);
        Assert.False(form.Replacement.Enabled);
    });

    [Fact]
    public void WordListAddsAndRemoves() => Sta.Run(() =>
    {
        var words = new PersonalDictionary(System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid() + ".txt"));
        using var form = new WordListForm(words);
        form.Show();
        Assert.Equal("My words", form.Words.AccessibilityObject.Name);
        Assert.Equal("New word", form.Input.AccessibilityObject.Name);
        form.Input.Text = "zorblat";
        form.AddWord();
        Assert.Equal(new[] { "zorblat" }, words.Words);
        form.Words.SelectedIndex = 0;
        form.RemoveWord();
        Assert.Empty(words.Words);
    });
}

public class SystemTests
{
    [Fact]
    public void ControlShiftSCanBeRegisteredAndDelivered() => Sta.Run(() =>
    {
        using var hotKey = new HotKey();
        Assert.True(hotKey.IsRegistered);
        var pressed = false;
        hotKey.Pressed += () => pressed = true;
        PostMessage(hotKey.Handle, 0x0312, 1, 0);
        for (var i = 0; i < 100 && !pressed; i++) { Application.DoEvents(); Thread.Sleep(10); }
        Assert.True(pressed);
    });

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool PostMessage(IntPtr window, int message, nint wParam, nint lParam);

    [Fact]
    public void ClipboardIsRestored() => Sta.Run(() =>
    {
        using var clipboard = new NativeClipboard();
        var data = new DataObject();
        data.SetData(DataFormats.UnicodeText, "mine");
        data.SetData(DataFormats.Html, "<b>mine</b>");
        Clipboard.SetDataObject(data, true);
        var saved = clipboard.Save();
        Assert.NotNull(saved);
        Assert.True(clipboard.SetTemporaryText("borrowed"));
        Assert.Equal("borrowed", clipboard.GetText());
        Assert.True(clipboard.Restore(saved!));
        Assert.Equal("mine", Clipboard.GetText());
        Assert.True(Clipboard.ContainsData(DataFormats.Html));
    });
}
