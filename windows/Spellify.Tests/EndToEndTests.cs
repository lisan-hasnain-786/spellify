using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Automation;
using System.Windows.Forms;
using Spellify.App;
using Xunit;

namespace Spellify.Tests;

/// <summary>
/// Runs the real Spellify.exe against a text box in another process (this one),
/// pressing real keys. Needs an interactive desktop.
/// </summary>
public class EndToEndTests
{
    private const ushort Return = 0x0D, Escape = 0x1B, F24 = 0x87;

    /// <summary>Records how UI Automation describes a text box, for diagnosing failures.</summary>
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void TextBoxesAreRecognisedAsPlainFields(bool multiline)
    {
        using var scene = new Scene("some text", multiline: multiline, startSpellify: false);
        scene.Focus();
        var element = AutomationElement.FocusedElement.Current;
        var description = $"type {element.ControlType.ProgrammaticName}, class {element.ClassName}";
        using var desktop = new DesktopOnStaThread();
        var field = desktop.FocusedField();
        Assert.True(field is { IsPlainField: true, Text: "some text" }, $"{description}; {field}");
    }

    /// <summary>Checking a word or sentence depends on the real text box saying where the cursor is.</summary>
    [Theory]
    [InlineData(false, "one two three", 5)]
    [InlineData(true, "one two\r\nthree four\r\nfive", 14)]
    public void TextBoxesSayWhereTheCursorIs(bool multiline, string text, int cursor)
    {
        using var scene = new Scene(text, multiline: multiline, startSpellify: false);
        scene.Focus(cursor);
        using var desktop = new DesktopOnStaThread();
        var field = desktop.FocusedField();
        var expected = text[..cursor].Replace("\r\n", "\n").Length;
        Assert.True(field?.Caret == expected, $"expected {expected}; {field}");
    }

    private sealed class DesktopOnStaThread : IDisposable
    {
        public Spellify.Core.FieldInfo? FocusedField()
        {
            Spellify.Core.FieldInfo? result = null;
            Sta.Run(() =>
            {
                using var desktop = new WindowsDesktop();
                var task = desktop.DescribeFocusedElementAsync("test");
                while (!task.IsCompleted) { Application.DoEvents(); Thread.Sleep(10); }
                result = task.Result;
            });
            return result;
        }

        public void Dispose() { }
    }

    private sealed class Scene : IDisposable
    {
        private readonly Thread _thread;
        private readonly Process? _spellify;
        private Form _form = null!;
        private TextBox _box = null!;

        public Scene(string text, bool password = false, bool? multiline = null, bool startSpellify = true)
        {
            var ready = new ManualResetEventSlim();
            _thread = new Thread(() =>
            {
                _box = new TextBox { Dock = DockStyle.Fill, Multiline = multiline ?? !password, UseSystemPasswordChar = password, Text = text };
                _form = new Form { Text = "Spellify test editor", Width = 500, Height = 300, StartPosition = FormStartPosition.CenterScreen };
                _form.Controls.Add(_box);
                _form.Shown += (_, _) => ready.Set();
                Application.Run(_form);
            });
            _thread.SetApartmentState(ApartmentState.STA);
            _thread.Start();
            Assert.True(ready.Wait(10_000), "test editor did not open");

            if (!startSpellify) return;
            var executable = Path.Combine(AppContext.BaseDirectory, "Spellify.exe");
            _spellify = Process.Start(new ProcessStartInfo(executable) { UseShellExecute = false })!;
            Thread.Sleep(4000);
        }

        public string Text => (string)_form.Invoke(() => _box.Text);

        public void Focus(int selectionStart = -1, int selectionLength = 0)
        {
            for (var attempt = 0; attempt < 20; attempt++)
            {
                _form.Invoke(() =>
                {
                    // Sending a key lets this process take the foreground. F24 does nothing;
                    // Alt would move the focus to the window's menu.
                    Native.Press(F24);
                    Native.SetForegroundWindow(_form.Handle);
                    _form.Activate();
                    _box.Focus();
                    _box.Select(selectionStart < 0 ? _box.TextLength : selectionStart, selectionLength);
                });
                Thread.Sleep(200);
                if (Native.GetForegroundWindow() == (IntPtr)_form.Invoke(() => _form.Handle)) return;
            }
            Assert.Fail("The test editor could not be brought to the front");
        }

        public void PressShortcut() => Assert.True(Native.Press(Native.VK_CONTROL, Native.VK_SHIFT, 'S'));

        /// <summary>Waits for a Spellify window whose title contains the given text and is in front.</summary>
        public AutomationElement WaitForWindow(string title)
        {
            var timer = Stopwatch.StartNew();
            while (timer.Elapsed < TimeSpan.FromSeconds(30))
            {
                var window = Native.GetForegroundWindow();
                Native.GetWindowThreadProcessId(window, out var id);
                if (id == _spellify!.Id && window != IntPtr.Zero)
                {
                    var element = AutomationElement.FromHandle(window);
                    if (element.Current.Name.Contains(title)) return element;
                }
                Thread.Sleep(200);
            }
            var front = AutomationElement.FromHandle(Native.GetForegroundWindow());
            var words = front.FindAll(TreeScope.Descendants, Condition.TrueCondition)
                .Cast<AutomationElement>().Select(item => item.Current.Name);
            var focused = _form.Invoke(() => $"{_box.Focused}, selection {_box.SelectionStart}+{_box.SelectionLength}");
            Assert.Fail($"No Spellify window titled '{title}'. In front: '{front.Current.Name}' saying: " +
                        $"{string.Join(" | ", words)}. Text box focused: {focused}. Spellify exited: {_spellify!.HasExited}");
            return null!;
        }

        public void WaitForText(string expected)
        {
            for (var i = 0; i < 100 && Text != expected; i++) Thread.Sleep(100);
            Assert.Equal(expected, Text);
        }

        public void Dispose()
        {
            try { _spellify?.Kill(); _spellify?.WaitForExit(5000); }
            catch (InvalidOperationException) { }
            _form.Invoke(_form.Close);
            _thread.Join(5000);
        }
    }

    private static string[] ListItems(AutomationElement window) =>
        window.FindAll(TreeScope.Descendants,
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem))
            .Cast<AutomationElement>().Select(item => item.Current.Name).ToArray();

    [Fact]
    public void ShortcutShowsSuggestionsAndEnterAppliesThem()
    {
        using var scene = new Scene("I has teh cat.");
        scene.Focus();
        scene.PressShortcut();
        var window = scene.WaitForWindow("2 suggestions");
        Assert.Contains("Grammar: change \"has\" to \"have\"", ListItems(window));
        Thread.Sleep(500);
        Assert.Equal("I has teh cat.", scene.Text);
        Native.Press(Return);
        scene.WaitForText("I have the cat.");
    }

    [Fact]
    public void EscapeChangesNothing()
    {
        using var scene = new Scene("I has teh cat.");
        scene.Focus();
        scene.PressShortcut();
        scene.WaitForWindow("2 suggestions");
        Thread.Sleep(500);
        Native.Press(Escape);
        Thread.Sleep(2000);
        Assert.Equal("I has teh cat.", scene.Text);
    }

    [Fact]
    public void OnlyTheSelectionIsChanged()
    {
        using var scene = new Scene("teh start, teh end.");
        scene.Focus(11, 8);
        scene.PressShortcut();
        scene.WaitForWindow("1 suggestion");
        Thread.Sleep(500);
        Native.Press(Return);
        scene.WaitForText("teh start, the end.");
    }

    /// <summary>
    /// With "Sentence" chosen, only the sentence at the cursor changes, and every control that
    /// takes the keyboard has a name for NVDA, JAWS and Narrator to read.
    /// </summary>
    [Fact]
    public void ChecksTheSentenceAtTheCursorAndNamesEveryControl()
    {
        var setting = new Spellify.Core.ScopeSetting();
        var before = setting.Load();
        setting.Save(Spellify.Core.CheckScope.Sentence);
        try
        {
            using var scene = new Scene("teh first. I has teh cat. teh last.");
            scene.Focus(18);
            scene.PressShortcut();
            var window = scene.WaitForWindow("2 suggestions");
            var controls = window.FindAll(TreeScope.Descendants,
                    new PropertyCondition(AutomationElement.IsKeyboardFocusableProperty, true))
                .Cast<AutomationElement>().Where(item => item.Current.ControlType != ControlType.ListItem)
                .Select(item => item.Current).ToList();
            Assert.All(controls, control => Assert.False(string.IsNullOrWhiteSpace(control.Name),
                $"{control.ControlType.ProgrammaticName} has no name"));
            var names = controls.Select(control => control.Name).ToList();
            foreach (var expected in new[] { "Check", "Corrected text", "Suggestions", "Replace with", "Cancel", "Accept" })
                Assert.Contains(expected, names);
            Thread.Sleep(500);
            Native.Press(Return);
            scene.WaitForText("teh first. I have the cat. teh last.");
        }
        finally { setting.Save(before); }
    }

    [Fact]
    public void PasswordFieldIsRefused()
    {
        using var scene = new Scene("teh secret", password: true);
        scene.Focus();
        scene.PressShortcut();
        scene.WaitForWindow("Nothing to check");
        Native.Press(Return);
        Thread.Sleep(1000);
        Assert.Equal("teh secret", scene.Text);
    }
}
