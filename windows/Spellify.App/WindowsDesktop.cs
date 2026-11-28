using System;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Automation.Text;
using Spellify.Core;

namespace Spellify.App;

/// <summary>The real implementation of IDesktop, using UI Automation, the clipboard and key input.</summary>
internal sealed class WindowsDesktop : IDesktop, IDisposable
{
    private readonly NativeClipboard _clipboard = new();

    public void Dispose() => _clipboard.Dispose();

    public SourceApp? ForegroundApp
    {
        get
        {
            var window = Native.GetForegroundWindow();
            if (window == IntPtr.Zero) return null;
            Native.GetWindowThreadProcessId(window, out var id);
            if (id == Environment.ProcessId) return null;
            try
            {
                using var process = Process.GetProcessById((int)id);
                return new SourceApp(window, process.ProcessName);
            }
            catch (ArgumentException) { return null; }
        }
    }

    // UI Automation calls run away from the user interface thread, with a time limit
    // so that an app that has stopped responding cannot freeze Spellify.
    private static async Task<T?> Automate<T>(Func<T?> work)
    {
        var task = Task.Run(() =>
        {
            try { return work(); }
            catch (Exception error) when (error is ElementNotAvailableException or InvalidOperationException
                or System.Runtime.InteropServices.COMException or ArgumentException) { return default; }
        });
        return await Task.WhenAny(task, Task.Delay(3000)) == task ? await task : default;
    }

    public Task<FieldInfo?> FocusedFieldAsync() => DescribeFocusedElementAsync(ForegroundApp?.ProcessName ?? "");

    internal Task<FieldInfo?> DescribeFocusedElementAsync(string processName) =>
        Automate(() => Describe(AutomationElement.FocusedElement, processName));

    private static FieldInfo? Describe(AutomationElement? element, string processName)
    {
        if (element == null) return null;
        var current = element.Current;
        var id = string.Join(".", element.GetRuntimeId() ?? Array.Empty<int>());
        if (current.IsPassword) return new FieldInfo(id, true, false, false, null, null, element);

        var text = element.TryGetCurrentPattern(TextPattern.Pattern, out var t) ? (TextPattern)t : null;
        var value = element.TryGetCurrentPattern(ValuePattern.Pattern, out var v) ? (ValuePattern)v : null;
        var readOnly = value?.Current.IsReadOnly == true;
        var isDocument = current.ControlType == ControlType.Document;
        // Multi-line Windows text boxes and Notepad report themselves as documents but hold only plain text.
        var className = current.ClassName ?? "";
        var plainEditControl = (className.Equals("Edit", StringComparison.OrdinalIgnoreCase)
            || className.StartsWith("WindowsForms10.EDIT.", StringComparison.OrdinalIgnoreCase));
        var plain = !readOnly && (current.ControlType == ControlType.Edit
            || (isDocument && (plainEditControl || processName.Equals("notepad", StringComparison.OrdinalIgnoreCase))));
        var rich = !plain && !readOnly && isDocument && text != null;

        bool? hasSelection = null;
        if (text != null && text.SupportedTextSelection != SupportedTextSelection.None)
        {
            var ranges = text.GetSelection();
            hasSelection = ranges.Length > 0 && ranges[0].GetText(1).Length > 0;
        }

        // Read a little past the limit, so that text which is too long is never mistaken for all of it.
        const int most = TextSession.CharacterLimit * 2 + 10;
        string? content = null;
        if (plain)
            content = value != null ? value.Current.Value : text?.DocumentRange.GetText(most);

        var caret = plain && hasSelection == false && text != null ? CaretPosition(text, most) : null;
        return new FieldInfo(id, false, plain, rich, hasSelection, content, element, caret);
    }

    /// <summary>The number of characters before the cursor, or null if the app does not say.</summary>
    private static int? CaretPosition(TextPattern text, int most)
    {
        try
        {
            var selection = text.GetSelection();
            if (selection.Length == 0) return null;
            var before = text.DocumentRange.Clone();
            before.MoveEndpointByRange(TextPatternRangeEndpoint.End, selection[0], TextPatternRangeEndpoint.Start);
            return TextSession.Normalise(before.GetText(most)).Length;
        }
        catch (Exception error) when (error is InvalidOperationException or ArgumentException
            or System.Runtime.InteropServices.COMException or NotSupportedException)
        {
            return null;
        }
    }

    public async Task<bool> ActivateAsync(SourceApp app)
    {
        if (!Native.IsWindow(app.Window)) return false;
        if (Native.IsIconic(app.Window)) Native.ShowWindow(app.Window, 9); // restore
        Native.SetForegroundWindow(app.Window);
        for (var attempt = 0; attempt < 40; attempt++)
        {
            if (Native.GetForegroundWindow() == app.Window)
            {
                await Task.Delay(150); // let the app restore its own focus
                return true;
            }
            await Task.Delay(50);
        }
        return false;
    }

    public async Task<bool> FocusAsync(FieldInfo field)
    {
        if (field.Handle is not AutomationElement element) return false;
        var focused = await Automate(() => { element.SetFocus(); return (object)true; });
        if (focused == null) return false;
        await Task.Delay(120);
        return true;
    }

    // Synthetic keys must not combine with modifiers still held from Control+Shift+S.
    private static async Task<bool> ModifiersReleasedAsync()
    {
        for (var attempt = 0; attempt < 150; attempt++)
        {
            if (!Native.ModifiersDown()) return true;
            await Task.Delay(20);
        }
        return false;
    }

    public async Task<string?> CopySelectionAsync()
    {
        if (!await ModifiersReleasedAsync()) return null;
        var saved = _clipboard.Save();
        if (saved == null || !_clipboard.Clear()) return null;
        var cleared = Native.GetClipboardSequenceNumber();
        string? result = null;
        if (Native.Press(Native.VK_CONTROL, 'C'))
        {
            for (var attempt = 0; attempt < 25; attempt++)
            {
                await Task.Delay(20);
                if (Native.GetClipboardSequenceNumber() == cleared) continue;
                await Task.Delay(50);
                result = _clipboard.GetText();
                break;
            }
        }
        _clipboard.Restore(saved);
        return result;
    }

    public async Task SelectAllAsync()
    {
        if (!await ModifiersReleasedAsync()) return;
        Native.Press(Native.VK_CONTROL, 'A');
        await Task.Delay(100);
    }

    public async Task CollapseSelectionAsync()
    {
        if (!await ModifiersReleasedAsync()) return;
        Native.Press(Native.VK_RIGHT);
        await Task.Delay(50);
    }

    public async Task<bool> PasteAsync(string text)
    {
        if (!await ModifiersReleasedAsync()) return false;
        var saved = _clipboard.Save();
        if (saved == null || !_clipboard.SetTemporaryText(text.Replace("\n", "\r\n"))) return false;
        var ours = Native.GetClipboardSequenceNumber();
        var sent = Native.Press(Native.VK_CONTROL, 'V');
        // The other app reads the clipboard in its own time.
        await Task.Delay(600);
        if (Native.GetClipboardSequenceNumber() == ours) _clipboard.Restore(saved);
        return sent;
    }

    public Task PauseAsync(int milliseconds) => Task.Delay(milliseconds);
}
