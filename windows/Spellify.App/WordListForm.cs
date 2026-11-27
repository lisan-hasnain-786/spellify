using System;
using System.Drawing;
using System.IO;
using System.Windows.Forms;
using Spellify.Core;

namespace Spellify.App;

/// <summary>View and edit the personal word list.</summary>
internal sealed class WordListForm : Form
{
    private readonly PersonalDictionary _dictionary;

    internal readonly ListBox Words = new() { AccessibleName = "My words", IntegralHeight = false };
    internal readonly TextBox Input = new() { AccessibleName = "New word" };
    internal readonly Button AddButton = Ui.Button("A&dd");
    internal readonly Button RemoveButton = Ui.Button("&Remove");
    internal readonly Button DoneButton = Ui.Button("Close");
    private readonly Label _status = Ui.Label("");

    public WordListForm(PersonalDictionary dictionary)
    {
        _dictionary = dictionary;
        Text = "Spellify: my word list";
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(380, 440);
        MinimumSize = new Size(320, 380);
        StartPosition = FormStartPosition.CenterScreen;
        MinimizeBox = false;
        MaximizeBox = false;
        TopMost = true;
        ShowIcon = false;

        Ui.Column(this,
            (Ui.Label("My &words (never flagged):"), 0), (Words, 100),
            (Ui.Label("&New word:"), 0), (Input, 0), (AddButton, 0),
            (RemoveButton, 0), (_status, 0), (DoneButton, 0));

        CancelButton = DoneButton;
        AddButton.Click += (_, _) => AddWord();
        RemoveButton.Click += (_, _) => RemoveWord();
        DoneButton.Click += (_, _) => Close();
        Words.SelectedIndexChanged += (_, _) => RemoveButton.Enabled = Words.SelectedIndex >= 0;
        Words.KeyDown += (_, e) => { if (e.KeyCode == Keys.Delete) { RemoveWord(); e.Handled = true; } };
        // Enter adds the word while typing it.
        Input.Enter += (_, _) => AcceptButton = AddButton;
        Input.Leave += (_, _) => AcceptButton = null;
        Reload();
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        Activate();
        Native.SetForegroundWindow(Handle);
        ActiveControl = Input;
    }

    private void Reload()
    {
        Words.Items.Clear();
        foreach (var word in _dictionary.Words) Words.Items.Add(word);
        RemoveButton.Enabled = false;
        var count = _dictionary.Words.Count;
        _status.Text = count == 1 ? "1 word" : $"{count} words";
    }

    internal void AddWord()
    {
        var word = Input.Text.Trim();
        if (word.Length == 0) return;
        Save(() =>
        {
            var added = _dictionary.Add(word);
            Input.Clear();
            Reload();
            Ui.Announce(_status, added ? $"Added {word}." : $"{word} is already in your list.");
        });
    }

    internal void RemoveWord()
    {
        var row = Words.SelectedIndex;
        if (row < 0) return;
        var word = (string)Words.Items[row]!;
        Save(() =>
        {
            _dictionary.Remove(word);
            Reload();
            if (Words.Items.Count > 0)
            {
                Words.SelectedIndex = Math.Min(row, Words.Items.Count - 1);
                ActiveControl = Words;
            }
            else ActiveControl = Input;
            Ui.Announce(_status, $"Removed {word}.");
        });
    }

    private void Save(Action change)
    {
        try { change(); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            MessageBox.Show(this, error.Message, "Your word list could not be saved");
        }
    }
}
