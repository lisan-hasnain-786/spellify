using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Spellify.Core;

namespace Spellify.App;

/// <summary>The window Control+Shift+S opens: the corrected text, each suggestion, Accept and Cancel.</summary>
internal sealed class SuggestionForm : Form
{
    private string _original;
    private CheckScope? _checking;
    private List<Issue> _issues;
    private List<int?> _choices;
    private bool _updating;

    internal readonly Label Summary = Ui.Label("");
    internal readonly ComboBox Check = new() { DropDownStyle = ComboBoxStyle.DropDownList, AccessibleName = "Check" };
    internal readonly TextBox Corrected = new()
    {
        Multiline = true, AcceptsReturn = true, ScrollBars = ScrollBars.Vertical, AccessibleName = "Corrected text",
        MaxLength = 0,
    };
    internal readonly ListBox Suggestions = new() { AccessibleName = "Suggestions", HorizontalScrollbar = true, IntegralHeight = false };
    internal readonly ComboBox Replacement = new() { DropDownStyle = ComboBoxStyle.DropDownList, AccessibleName = "Replace with" };
    internal readonly Label Explanation = Ui.Label("");
    internal readonly Button AddButton = Ui.Button("A&dd to my list");
    internal readonly Button ListButton = Ui.Button("&My list...");
    internal readonly Button CopyButton = Ui.Button("Co&py");
    internal readonly Button CancelAction = Ui.Button("Cancel");
    internal readonly Button AcceptAction = Ui.Button("&Accept");

    /// <summary>The accepted text, or null if the window was cancelled.</summary>
    public string? Result { get; private set; }

    /// <summary>The text Accept will put back, with \n line endings.</summary>
    public string CorrectedText => TextSession.Normalise(Corrected.Text);

    public IReadOnlyList<Issue> Issues => _issues;

    public event Action<string>? AddWord;
    public event Action? ShowWordList;
    /// <summary>The user picked another part of the text in the "Check" box.</summary>
    public event Action<CheckScope>? ChangeScope;

    /// <param name="checking">The part being checked, or null if there is no choice, as with a selection.</param>
    public SuggestionForm(string original, IEnumerable<Issue> issues, CheckScope? checking = null)
    {
        _original = original;
        _checking = checking;
        _issues = issues.ToList();
        _choices = Corrector.DefaultChoices(_issues);

        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(560, 600);
        MinimumSize = new Size(480, 520);
        StartPosition = FormStartPosition.CenterScreen;
        MinimizeBox = false;
        MaximizeBox = false;
        TopMost = true;
        ShowIcon = false;
        KeyPreview = true;

        var buttons = new FlowLayoutPanel { AutoSize = true, WrapContents = false };
        var order = new[] { ListButton, CopyButton, CancelAction, AcceptAction };
        for (var i = 0; i < order.Length; i++) order[i].TabIndex = i;
        buttons.Controls.AddRange(order);

        var rows = new List<(Control, float)> { (Summary, 0) };
        if (checking != null)
        {
            foreach (var scope in Enum.GetValues<CheckScope>()) Check.Items.Add(scope.Title());
            Check.AccessibleDescription = "How much of the text around the cursor to check.";
            Check.SelectedIndex = (int)checking.Value;
            rows.Add((Ui.Label("Chec&k:"), 0));
            rows.Add((Check, 0));
        }
        rows.AddRange(new (Control, float)[]
        {
            (Ui.Label("&Corrected text:"), 0), (Corrected, 40),
            (Ui.Label("&Suggestions:"), 0), (Suggestions, 60),
            (Ui.Label("&Replace with:"), 0), (Replacement, 0),
            (Explanation, 0), (AddButton, 0), (buttons, 0),
        });
        Ui.Column(this, rows.ToArray());

        AcceptButton = AcceptAction;
        CancelButton = CancelAction;
        AcceptAction.Click += (_, _) => AcceptChange();
        CancelAction.Click += (_, _) => Close();
        AddButton.Click += (_, _) => AddSelectedWord();
        ListButton.Click += (_, _) => ShowWordList?.Invoke();
        CopyButton.Click += (_, _) => CopyText();
        Suggestions.SelectedIndexChanged += (_, _) => { if (!_updating) ShowSelection(); };
        Replacement.SelectedIndexChanged += (_, _) => { if (!_updating) Choose(); };
        Corrected.TextChanged += (_, _) => UpdateAccept();
        Check.SelectedIndexChanged += (_, _) =>
        {
            if (!_updating && _checking != (CheckScope)Check.SelectedIndex) ChangeScope?.Invoke((CheckScope)Check.SelectedIndex);
        };

        RebuildText();
        Reload(0);
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        Activate();
        Native.SetForegroundWindow(Handle);
        ActiveControl = _issues.Count > 0 ? Suggestions : Corrected;
        Corrected.SelectionLength = 0;
        Ui.Announce(Summary, Summary.Text);
    }

    protected override bool ProcessCmdKey(ref Message message, Keys keys)
    {
        // Return types a new line in the corrected text, so Control+Return accepts from anywhere.
        if (keys == (Keys.Control | Keys.Return)) { AcceptChange(); return true; }
        return base.ProcessCmdKey(ref message, keys);
    }

    /// <summary>Replaces what is being checked, after the user picks another part of the text.</summary>
    public void ShowText(string original, IEnumerable<Issue> issues, CheckScope checking)
    {
        _original = original;
        _checking = checking;
        _issues = issues.ToList();
        _choices = Corrector.DefaultChoices(_issues);
        SelectScope();
        RebuildText();
        Reload(0);
        Ui.Announce(Summary, $"Checking: {checking.Title()}. {Summary.Text}");
    }

    /// <summary>Says why another part of the text could not be checked, and keeps the current one.</summary>
    public void RejectScope(string message)
    {
        SelectScope();
        Summary.Text = message;
        Ui.Announce(Summary, message);
    }

    private void SelectScope()
    {
        if (_checking is not CheckScope scope || Check.Items.Count == 0) return;
        _updating = true;
        Check.SelectedIndex = (int)scope;
        _updating = false;
    }

    internal void AcceptChange()
    {
        if (!AcceptAction.Enabled) return;
        Result = CorrectedText;
        Close();
    }

    internal string RowDescription(int index)
    {
        var issue = _issues[index];
        var shown = Spoken(issue.Original);
        if (_choices[index] is int choice)
            return $"{issue.Category}: change {shown} to {Spoken(issue.Suggestions[choice])}";
        return issue.Suggestions.Count == 0
            ? $"{issue.Category}: {shown}, no suggestion"
            : $"{issue.Category}: {shown}, left as it is";
    }

    /// <summary>Quotes text and names white space, which would otherwise be silent.</summary>
    private static string Spoken(string text)
    {
        if (text.Length == 0) return "nothing";
        if (text.All(c => c == ' ')) return text.Length == 1 ? "one space" : $"{text.Length} spaces";
        return $"\"{text.Replace('\n', ' ')}\"";
    }

    private void Reload(int select)
    {
        var count = _issues.Count;
        var plural = count == 1 ? "" : "s";
        Summary.Text = count == 0
            ? "No problems found."
            : $"{count} suggestion{plural}. Press Enter to accept, or Escape to cancel.";
        Text = count == 0 ? "Spellify: no problems found" : $"Spellify: {count} suggestion{plural}";

        _updating = true;
        Suggestions.Items.Clear();
        for (var i = 0; i < count; i++) Suggestions.Items.Add(RowDescription(i));
        if (count > 0) Suggestions.SelectedIndex = Math.Clamp(select, 0, count - 1);
        _updating = false;
        ShowSelection();
    }

    private void ShowSelection()
    {
        var row = Suggestions.SelectedIndex;
        _updating = true;
        Replacement.Items.Clear();
        if (row < 0 || row >= _issues.Count)
        {
            Replacement.Enabled = false;
            AddButton.Enabled = false;
            Explanation.Text = "";
        }
        else
        {
            var issue = _issues[row];
            foreach (var suggestion in issue.Suggestions) Replacement.Items.Add(Spoken(suggestion));
            Replacement.Items.Add("Leave as it is");
            Replacement.SelectedIndex = _choices[row] ?? issue.Suggestions.Count;
            Replacement.Enabled = true;
            Replacement.AccessibleDescription = issue.Message;
            Explanation.Text = issue.Message;
            AddButton.Enabled = !issue.Original.Any(char.IsWhiteSpace) && issue.Original.Any(char.IsLetter);
        }
        _updating = false;
    }

    private void Choose()
    {
        var row = Suggestions.SelectedIndex;
        if (row < 0 || row >= _issues.Count) return;
        var index = Replacement.SelectedIndex;
        _choices[row] = index >= 0 && index < _issues[row].Suggestions.Count ? index : null;
        _updating = true;
        Suggestions.Items[row] = RowDescription(row);
        Suggestions.SelectedIndex = row;
        _updating = false;
        RebuildText();
    }

    private void RebuildText()
    {
        Corrected.Text = Corrector.Apply(_issues, _choices, _original).Replace("\n", "\r\n");
        UpdateAccept();
    }

    private void UpdateAccept() => AcceptAction.Enabled = CorrectedText != _original;

    internal void AddSelectedWord()
    {
        var row = Suggestions.SelectedIndex;
        if (row < 0 || row >= _issues.Count || !AddButton.Enabled) return;
        var word = _issues[row].Original;
        AddWord?.Invoke(word);
        var key = PersonalDictionary.Key(word);
        var kept = Enumerable.Range(0, _issues.Count).Where(i => PersonalDictionary.Key(_issues[i].Original) != key).ToList();
        _choices = kept.Select(i => _choices[i]).ToList();
        _issues = kept.Select(i => _issues[i]).ToList();
        RebuildText();
        Reload(row);
        if (IsHandleCreated) ActiveControl = _issues.Count > 0 ? Suggestions : Corrected;
        Ui.Announce(Summary, $"Added {word} to your list. {Summary.Text}");
    }

    private void CopyText()
    {
        try
        {
            if (CorrectedText.Length > 0) Clipboard.SetText(Corrected.Text);
            Ui.Announce(Summary, "Corrected text copied.");
        }
        catch (ExternalException)
        {
            Ui.Announce(Summary, "The clipboard is busy. Try again.");
        }
    }
}
