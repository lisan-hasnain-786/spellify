namespace Spellify.Core;

public sealed record SourceApp(nint Window, string ProcessName);

/// <summary>What was found out about the focused element of another app.</summary>
/// <param name="Id">Identifies the element, to confirm later that it is the same one.</param>
/// <param name="IsPlainField">A text box whose whole contents may be replaced.</param>
/// <param name="IsRichDocument">A document editor, where replacing everything would lose formatting.</param>
/// <param name="HasSelection">Null when the app does not say.</param>
/// <param name="Text">The element's whole text, if it can be read. Always null for password fields.</param>
/// <param name="Caret">Where the cursor is when nothing is selected, counted with \n line endings.</param>
public sealed record FieldInfo(string Id, bool IsPassword, bool IsPlainField, bool IsRichDocument,
    bool? HasSelection, string? Text, object? Handle = null, int? Caret = null);

/// <summary>Everything Spellify does to other apps. Tests substitute a fake.</summary>
public interface IDesktop
{
    SourceApp? ForegroundApp { get; }
    Task<FieldInfo?> FocusedFieldAsync();
    Task<bool> ActivateAsync(SourceApp app);
    Task<bool> FocusAsync(FieldInfo field);
    /// <summary>Copies the current selection and returns it, leaving the clipboard as it was.</summary>
    Task<string?> CopySelectionAsync();
    Task SelectAllAsync();
    /// <summary>Removes a selection, leaving the caret at its end.</summary>
    Task CollapseSelectionAsync();
    /// <summary>Pastes text, leaving the clipboard as it was. False if no keys could be sent.</summary>
    Task<bool> PasteAsync(string text);
    Task PauseAsync(int milliseconds);
}

public enum CaptureScope
{
    /// <summary>Selected text, obtained by copying it.</summary>
    Selection,
    /// <summary>The whole contents of a text box.</summary>
    WholeField,
    /// <summary>The whole contents of a text box, obtained by selecting all and copying.</summary>
    CopiedAll,
    /// <summary>A word, sentence, line or paragraph of a text box, around the cursor.</summary>
    Part,
}

/// <summary>Text read from another app. Text always uses \n line endings.</summary>
/// <param name="FullText">The text box's whole contents, if another part of it can be chosen.</param>
/// <param name="Offset">Where Text starts within FullText.</param>
/// <param name="Caret">Where the cursor was within FullText.</param>
public sealed record Capture(SourceApp App, FieldInfo? Field, string Text, CaptureScope Scope,
    string? FullText = null, int Offset = 0, int? Caret = null)
{
    /// <summary>True if the user can switch between word, sentence, line, paragraph and whole text.</summary>
    public bool CanChangeScope => FullText != null && Caret != null;

    /// <summary>False when the text may begin part of the way through a sentence.</summary>
    public bool StartsSentence
    {
        get
        {
            if (Scope == CaptureScope.Selection) return false;
            if (Scope != CaptureScope.Part || FullText == null) return true;
            var before = FullText[..Offset].TrimEnd();
            return before.Length == 0 || ".!?".Contains(before[^1]);
        }
    }
}

public enum CaptureProblem { PasswordField, Terminal, EmptyField, TooLong, SelectText, NoText }

public sealed class CaptureException(CaptureProblem problem) : Exception(Describe(problem))
{
    public CaptureProblem Problem { get; } = problem;

    private static string Describe(CaptureProblem problem) => problem switch
    {
        CaptureProblem.PasswordField => "Spellify never reads password fields. Nothing was read.",
        CaptureProblem.Terminal => "Spellify does not change text in terminal windows, because a replacement could run as a command.",
        CaptureProblem.EmptyField => "This text field is empty.",
        CaptureProblem.TooLong => "There is too much text to check at once. Select the part you want checked, then press Control+Shift+S again.",
        CaptureProblem.SelectText => "In a document editor, select the text you want checked, then press Control+Shift+S again.",
        _ => "No text was found. Click into a text field or select some text, then press Control+Shift+S again.",
    };
}

public enum ReplaceProblem { AppUnavailable, PasswordField, FocusMoved, TextChanged, NotApplied }

public sealed class ReplaceException(ReplaceProblem problem) : Exception(Describe(problem))
{
    public ReplaceProblem Problem { get; } = problem;

    private static string Describe(ReplaceProblem problem) => problem switch
    {
        ReplaceProblem.AppUnavailable => "Spellify could not return to the app the text came from. Nothing was changed.",
        ReplaceProblem.PasswordField => "A password field now has the focus. Nothing was changed.",
        ReplaceProblem.FocusMoved => "The original text field could not be focused again. Nothing was changed.",
        ReplaceProblem.TextChanged => "The text changed after Spellify read it. Nothing was changed. Press Control+Shift+S to check it again.",
        _ => "The app did not accept the change as expected. Check the text field. If Spellify runs without administrator rights, it cannot type into apps that run as administrator.",
    };
}

/// <summary>Reads text from the focused field and puts accepted corrections back.</summary>
public sealed class TextSession(IDesktop desktop)
{
    public const int CharacterLimit = 20_000;

    private static readonly HashSet<string> Terminals = new(StringComparer.OrdinalIgnoreCase)
    {
        "WindowsTerminal", "cmd", "powershell", "pwsh", "conhost", "OpenConsole", "mintty", "alacritty",
        "wezterm-gui", "putty", "kitty", "Hyper", "Tabby", "ConEmu", "ConEmu64",
    };

    public static string Normalise(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n');

    /// <summary>
    /// Reads the selection. With nothing selected, reads the part of a text box named by
    /// <paramref name="checking"/> around the cursor, or the whole box if the cursor is unknown.
    /// </summary>
    public async Task<Capture> CaptureAsync(CheckScope checking = CheckScope.WholeText)
    {
        var app = desktop.ForegroundApp ?? throw new CaptureException(CaptureProblem.NoText);
        if (Terminals.Contains(app.ProcessName)) throw new CaptureException(CaptureProblem.Terminal);

        var field = await desktop.FocusedFieldAsync();
        if (field?.IsPassword == true) throw new CaptureException(CaptureProblem.PasswordField);

        // With nothing selected, some editors copy the whole line, so only copy if there may be a selection.
        if (field?.HasSelection != false)
        {
            var copied = await desktop.CopySelectionAsync();
            if (!string.IsNullOrEmpty(copied)) return Make(app, field, copied, CaptureScope.Selection);
        }

        // Select All is only safe when we know a text box has the focus.
        if (field is { IsPlainField: true })
        {
            if (field.Text != null)
            {
                if (field.Text.Length == 0) throw new CaptureException(CaptureProblem.EmptyField);
                var whole = Make(app, field, field.Text, CaptureScope.WholeField);
                if (field.Caret is not int caret || field.HasSelection != false) return whole;
                whole = whole with { FullText = whole.Text, Caret = caret };
                return checking == CheckScope.WholeText ? whole : Narrow(whole, checking);
            }
            await desktop.SelectAllAsync();
            var all = await desktop.CopySelectionAsync();
            await desktop.CollapseSelectionAsync();
            if (!string.IsNullOrEmpty(all)) return Make(app, field, all, CaptureScope.CopiedAll);
        }
        throw new CaptureException(field is { IsRichDocument: true } ? CaptureProblem.SelectText : CaptureProblem.NoText);
    }

    /// <summary>The same text box, checking a different part of it around the same cursor position.</summary>
    public Capture Narrow(Capture capture, CheckScope checking)
    {
        if (capture.FullText is not string full || capture.Caret is not int caret)
            throw new CaptureException(CaptureProblem.NoText);
        if (checking == CheckScope.WholeText)
            return capture with { Text = full, Scope = CaptureScope.WholeField, Offset = 0 };
        var found = checking.Range(full, Math.Clamp(caret, 0, full.Length))
            ?? throw new CaptureException(CaptureProblem.EmptyField);
        var (start, length) = found;
        return capture with { Text = full.Substring(start, length), Scope = CaptureScope.Part, Offset = start };
    }

    private static Capture Make(SourceApp app, FieldInfo? field, string text, CaptureScope scope)
    {
        var normalised = Normalise(text);
        if (normalised.Length > CharacterLimit) throw new CaptureException(CaptureProblem.TooLong);
        return new Capture(app, field, normalised, scope);
    }

    /// <summary>Replaces the captured text, but only if the original is still there.</summary>
    public async Task ReplaceAsync(Capture capture, string corrected)
    {
        corrected = Normalise(corrected);
        if (corrected == capture.Text) return;
        if (!await desktop.ActivateAsync(capture.App)) throw new ReplaceException(ReplaceProblem.AppUnavailable);

        var field = await desktop.FocusedFieldAsync();
        RefusePassword(field);
        if (capture.Field != null && field?.Id != capture.Field.Id)
        {
            if (!await desktop.FocusAsync(capture.Field)) throw new ReplaceException(ReplaceProblem.FocusMoved);
            field = await desktop.FocusedFieldAsync();
            RefusePassword(field);
            if (field?.Id != capture.Field.Id) throw new ReplaceException(ReplaceProblem.FocusMoved);
        }

        if (capture.Scope == CaptureScope.Selection)
        {
            if (field?.HasSelection == false) throw new ReplaceException(ReplaceProblem.TextChanged);
        }
        else
        {
            if (capture.Scope != CaptureScope.CopiedAll && !Same(field?.Text, Before(capture)))
                throw new ReplaceException(ReplaceProblem.TextChanged);
            await desktop.SelectAllAsync();
        }

        var current = await desktop.CopySelectionAsync();
        if (!Same(current, Before(capture)))
        {
            if (capture.Scope != CaptureScope.Selection) await desktop.CollapseSelectionAsync();
            throw new ReplaceException(ReplaceProblem.TextChanged);
        }
        // For part of a text box, the box is replaced with its own text, changed only in that part.
        var replacement = capture.Scope == CaptureScope.Part
            ? Before(capture)[..capture.Offset] + corrected + Before(capture)[(capture.Offset + capture.Text.Length)..]
            : corrected;
        if (!await desktop.PasteAsync(replacement)) throw new ReplaceException(ReplaceProblem.NotApplied);

        if (capture.Scope is not (CaptureScope.WholeField or CaptureScope.Part)) return;
        for (var attempt = 0; attempt < 10; attempt++)
        {
            var after = await desktop.FocusedFieldAsync();
            if (after?.Text == null || Same(after.Text, replacement)) return;
            await desktop.PauseAsync(100);
        }
        throw new ReplaceException(ReplaceProblem.NotApplied);
    }

    /// <summary>What the text box, or the selection, should still contain.</summary>
    private static string Before(Capture capture) =>
        capture.Scope == CaptureScope.Part ? capture.FullText! : capture.Text;

    private static void RefusePassword(FieldInfo? field)
    {
        if (field?.IsPassword == true) throw new ReplaceException(ReplaceProblem.PasswordField);
    }

    /// <summary>Compares ignoring line ending style and trailing line breaks, which apps report differently.</summary>
    private static bool Same(string? a, string b) =>
        a != null && Normalise(a).TrimEnd('\n') == Normalise(b).TrimEnd('\n');
}
