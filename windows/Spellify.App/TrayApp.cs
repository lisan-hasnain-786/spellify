using System;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;
using Spellify.Core;

namespace Spellify.App;

/// <summary>The system tray app.</summary>
internal sealed class TrayApp : ApplicationContext
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    private readonly PersonalDictionary _dictionary = new();
    private readonly ScopeSetting _scope = new();
    private readonly WindowsDesktop _desktop = new();
    private readonly TextSession _session;
    private readonly CheckEngine _engine;
    private readonly NotifyIcon _icon;
    private readonly HotKey _hotKey;
    private SuggestionForm? _suggestions;
    private WordListForm? _wordList;
    private bool _busy;

    public TrayApp()
    {
        _session = new TextSession(_desktop);
        _engine = new CheckEngine(RuleEngine.LoadBuiltIn(), new SpellChecker(), _dictionary);

        var menu = new ContextMenuStrip();
        menu.Items.Add(new ToolStripMenuItem("Press Control+Shift+S in any text field") { Enabled = false });
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(ScopeMenu());
        menu.Items.Add("&My word list...", null, (_, _) => OpenWordList());
        var startup = new ToolStripMenuItem("Start with &Windows") { Checked = StartsWithWindows() };
        startup.Click += (_, _) => startup.Checked = SetStartsWithWindows(!startup.Checked);
        menu.Items.Add(startup);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("E&xit", null, (_, _) => ExitThread());

        _icon = new NotifyIcon
        {
            Icon = DrawIcon(), Text = "Spellify (Control+Shift+S)", ContextMenuStrip = menu, Visible = true,
        };
        _icon.MouseClick += (_, e) =>
        {
            // A left click opens the same menu as a right click.
            if (e.Button == MouseButtons.Left)
                typeof(NotifyIcon).GetMethod("ShowContextMenu", BindingFlags.Instance | BindingFlags.NonPublic)?.Invoke(_icon, null);
        };

        _hotKey = new HotKey();
        _hotKey.Pressed += Summon;
        if (!_hotKey.IsRegistered)
            Tell("Control+Shift+S is not available",
                "Another app is using this shortcut. Close that app, then start Spellify again.");
    }

    private async void Summon()
    {
        if (_suggestions != null)
        {
            _suggestions.Activate();
            Native.SetForegroundWindow(_suggestions.Handle);
            return;
        }
        if (_busy) return;
        _busy = true;
        var source = _desktop.ForegroundApp;
        try
        {
            var capture = await _session.CaptureAsync(_scope.Load());
            _dictionary.Load();
            ShowSuggestions(capture);
        }
        catch (CaptureException error)
        {
            Tell("Nothing to check", error.Message);
            if (source != null) await _desktop.ActivateAsync(source);
        }
        catch (Exception error)
        {
            Tell("Spellify could not read the text", error.Message);
        }
        finally { _busy = false; }
    }

    private void ShowSuggestions(Capture capture)
    {
        var issues = _engine.Check(capture.Text, startsSentence: capture.StartsSentence);
        var form = new SuggestionForm(capture.Text, issues, capture.CanChangeScope ? _scope.Load() : null);
        form.ChangeScope += checking =>
        {
            try
            {
                var next = _session.Narrow(capture, checking);
                capture = next;
                form.ShowText(next.Text, _engine.Check(next.Text, startsSentence: next.StartsSentence), checking);
            }
            catch (CaptureException error) { form.RejectScope(error.Message); }
        };
        form.AddWord += word =>
        {
            try { _dictionary.Add(word); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                Tell("The word could not be saved", error.Message);
            }
        };
        form.ShowWordList += OpenWordList;
        form.FormClosed += async (_, _) =>
        {
            _suggestions = null;
            _busy = true;
            try
            {
                if (form.Result is string text) await ApplyAsync(capture, text);
                else await _desktop.ActivateAsync(capture.App);
            }
            finally
            {
                _busy = false;
                form.Dispose();
            }
        };
        _suggestions = form;
        form.Show();
    }

    private ToolStripMenuItem ScopeMenu()
    {
        var menu = new ToolStripMenuItem("Check when &nothing is selected");
        foreach (var scope in Enum.GetValues<CheckScope>())
        {
            var item = new ToolStripMenuItem(scope.Title()) { Tag = scope };
            item.Click += (_, _) =>
            {
                try { _scope.Save(scope); }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException)
                {
                    Tell("The setting could not be saved", error.Message);
                }
            };
            menu.DropDownItems.Add(item);
        }
        menu.DropDownOpening += (_, _) =>
        {
            var chosen = _scope.Load();
            foreach (ToolStripMenuItem item in menu.DropDownItems) item.Checked = (CheckScope)item.Tag! == chosen;
        };
        return menu;
    }

    private async System.Threading.Tasks.Task ApplyAsync(Capture capture, string text)
    {
        try
        {
            await _session.ReplaceAsync(capture, text);
        }
        catch (Exception error)
        {
            if (Ask("The change was not applied", error.Message + "\n\nCopy the corrected text to the clipboard?"))
            {
                try { Clipboard.SetText(text.Replace("\n", "\r\n")); }
                catch (ExternalException) { Tell("The text was not copied", "The clipboard is busy."); }
            }
            await _desktop.ActivateAsync(capture.App);
        }
    }

    private void OpenWordList()
    {
        if (_wordList == null)
        {
            _dictionary.Load();
            _wordList = new WordListForm(_dictionary);
            _wordList.FormClosed += (_, _) => _wordList = null;
            _wordList.Show(_suggestions);
        }
        _wordList.Activate();
        Native.SetForegroundWindow(_wordList.Handle);
    }

    private static void Tell(string title, string message) => Dialog(title, message, MessageBoxButtons.OK);

    private static bool Ask(string title, string message) =>
        Dialog(title, message, MessageBoxButtons.YesNo) == DialogResult.Yes;

    private static DialogResult Dialog(string title, string message, MessageBoxButtons buttons)
    {
        // An invisible topmost owner brings the message in front of the other app.
        using var owner = new Form
        {
            TopMost = true, ShowInTaskbar = false, Opacity = 0, FormBorderStyle = FormBorderStyle.None,
            Size = new Size(1, 1), StartPosition = FormStartPosition.CenterScreen,
        };
        owner.Show();
        Native.SetForegroundWindow(owner.Handle);
        return MessageBox.Show(owner, message, "Spellify: " + title, buttons, MessageBoxIcon.Information);
    }

    private static bool StartsWithWindows()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue("Spellify") != null;
    }

    private static bool SetStartsWithWindows(bool enabled)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (enabled) key.SetValue("Spellify", $"\"{Environment.ProcessPath}\"");
        else key.DeleteValue("Spellify", false);
        return enabled;
    }

    private static Icon DrawIcon()
    {
        using var bitmap = new Bitmap(32, 32);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
            graphics.Clear(Color.FromArgb(0x0B, 0x57, 0xD0));
            using var font = new Font("Segoe UI", 18, FontStyle.Bold, GraphicsUnit.Pixel);
            graphics.DrawString("S", font, Brushes.White, 2, 1);
            using var tick = new Pen(Color.White, 3);
            graphics.DrawLines(tick, new[] { new Point(14, 23), new Point(19, 28), new Point(29, 17) });
        }
        return Icon.FromHandle(bitmap.GetHicon());
    }

    protected override void ExitThreadCore()
    {
        _icon.Visible = false;
        _icon.Dispose();
        _hotKey.Dispose();
        _desktop.Dispose();
        base.ExitThreadCore();
    }
}
