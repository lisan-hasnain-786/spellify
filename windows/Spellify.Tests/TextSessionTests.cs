using System.Collections.Generic;
using System.Threading.Tasks;
using Spellify.Core;
using Xunit;

namespace Spellify.Tests;

/// <summary>A single text box with a selection.</summary>
internal sealed class FakeDesktop : IDesktop
{
    public string Text = "";
    public int Start, Length;
    public bool Password, Readable = true, Plain = true, Rich, HasField = true, CanActivate = true, CanFocus = true;
    public string Id = "1";
    public string Process = "editor";
    public int Copies, SelectAlls;
    public int? Caret;
    public List<string> Pastes = new();

    public FakeDesktop(string text = "") { Text = text; Start = text.Length; }

    public SourceApp? ForegroundApp => new((nint)1, Process);

    public Task<FieldInfo?> FocusedFieldAsync() => Task.FromResult(HasField
        ? new FieldInfo(Id, Password, Plain && !Password, Rich, Length > 0, Readable && !Password && Plain ? Text : null,
            Caret: Length == 0 && Caret is int caret ? TextSession.Normalise(Text[..caret]).Length : null)
        : null);

    public Task<bool> ActivateAsync(SourceApp app) => Task.FromResult(CanActivate);
    public Task<bool> FocusAsync(FieldInfo field)
    {
        if (CanFocus) Id = field.Id;
        return Task.FromResult(CanFocus);
    }

    public Task<string?> CopySelectionAsync()
    {
        Copies++;
        return Task.FromResult(Length > 0 ? Text.Substring(Start, Length) : null);
    }

    public Task SelectAllAsync() { SelectAlls++; Start = 0; Length = Text.Length; return Task.CompletedTask; }
    public Task CollapseSelectionAsync() { Start += Length; Length = 0; return Task.CompletedTask; }

    public Task<bool> PasteAsync(string text)
    {
        Pastes.Add(text);
        Text = Text.Remove(Start, Length).Insert(Start, text);
        Start += text.Length;
        Length = 0;
        return Task.FromResult(true);
    }

    public Task PauseAsync(int milliseconds) => Task.CompletedTask;
}

public class TextSessionTests
{
    private static async Task CaptureFails(FakeDesktop desktop, CaptureProblem expected)
    {
        var error = await Assert.ThrowsAsync<CaptureException>(() => new TextSession(desktop).CaptureAsync());
        Assert.Equal(expected, error.Problem);
    }

    private static async Task ReplaceFails(TextSession session, Capture capture, ReplaceProblem expected)
    {
        var error = await Assert.ThrowsAsync<ReplaceException>(() => session.ReplaceAsync(capture, "new text"));
        Assert.Equal(expected, error.Problem);
    }

    [Fact]
    public async Task PasswordFieldIsNeverRead()
    {
        var desktop = new FakeDesktop("hunter2") { Password = true };
        await CaptureFails(desktop, CaptureProblem.PasswordField);
        Assert.Equal(0, desktop.Copies);
        Assert.Equal(0, desktop.SelectAlls);
    }

    [Fact]
    public async Task TerminalIsRefused()
    {
        var desktop = new FakeDesktop("dir") { Process = "WindowsTerminal" };
        await CaptureFails(desktop, CaptureProblem.Terminal);
        Assert.Equal(0, desktop.Copies);
    }

    [Fact]
    public async Task EmptyTooLongRichAndUnknownTargets()
    {
        await CaptureFails(new FakeDesktop(""), CaptureProblem.EmptyField);
        await CaptureFails(new FakeDesktop(new string('a', 20_001)), CaptureProblem.TooLong);
        var document = new FakeDesktop("rich") { Plain = false, Rich = true };
        await CaptureFails(document, CaptureProblem.SelectText);
        var list = new FakeDesktop("files") { Plain = false };
        await CaptureFails(list, CaptureProblem.NoText);
        Assert.Equal(0, document.SelectAlls + list.SelectAlls);
        await CaptureFails(new FakeDesktop("x") { HasField = false }, CaptureProblem.NoText);
    }

    [Fact]
    public async Task WholeFieldIsReadWithoutTouchingItThenReplaced()
    {
        var desktop = new FakeDesktop("I has a cat.\r\nTwo.");
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync();
        Assert.Equal(CaptureScope.WholeField, capture.Scope);
        Assert.Equal("I has a cat.\nTwo.", capture.Text);
        Assert.Equal(0, desktop.SelectAlls);
        await session.ReplaceAsync(capture, "I have a cat.\nTwo.");
        Assert.Equal("I have a cat.\nTwo.", desktop.Text);
    }

    [Fact]
    public async Task SelectionOnlyChangesTheSelection()
    {
        var desktop = new FakeDesktop("teh start, teh end") { Start = 11, Length = 7 };
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync();
        Assert.Equal("teh end", capture.Text);
        await session.ReplaceAsync(capture, "the end");
        Assert.Equal("teh start, the end", desktop.Text);
    }

    [Fact]
    public async Task ChangedTextIsLeftAlone()
    {
        var desktop = new FakeDesktop("teh cat");
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync();
        desktop.Text = "teh cat sat";
        await ReplaceFails(session, capture, ReplaceProblem.TextChanged);
        Assert.Equal("teh cat sat", desktop.Text);
        Assert.Empty(desktop.Pastes);
    }

    [Fact]
    public async Task ChangedSelectionIsLeftAlone()
    {
        var desktop = new FakeDesktop("say teh word") { Start = 4, Length = 3 };
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync();
        desktop.Start = 0;
        await ReplaceFails(session, capture, ReplaceProblem.TextChanged);
        desktop.Length = 0;
        await ReplaceFails(session, capture, ReplaceProblem.TextChanged);
        Assert.Empty(desktop.Pastes);
    }

    [Fact]
    public async Task OtherFieldsAndMissingAppsChangeNothing()
    {
        var desktop = new FakeDesktop("teh cat");
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync();
        desktop.Id = "2";
        desktop.CanFocus = false;
        await ReplaceFails(session, capture, ReplaceProblem.FocusMoved);
        desktop.Password = true;
        await ReplaceFails(session, capture, ReplaceProblem.PasswordField);
        desktop.CanActivate = false;
        await ReplaceFails(session, capture, ReplaceProblem.AppUnavailable);
        Assert.Empty(desktop.Pastes);
    }

    [Fact]
    public async Task UnreadableTextBoxIsSelectedCopiedAndDeselected()
    {
        var desktop = new FakeDesktop("teh cat") { Readable = false };
        var session = new TextSession(desktop);
        var capture = await session.CaptureAsync();
        Assert.Equal(CaptureScope.CopiedAll, capture.Scope);
        Assert.Equal(0, desktop.Length);
        await session.ReplaceAsync(capture, "the cat");
        Assert.Equal("the cat", desktop.Text);
    }

    [Fact]
    public async Task UnchangedTextDoesNothing()
    {
        var desktop = new FakeDesktop("fine");
        var session = new TextSession(desktop);
        await session.ReplaceAsync(await session.CaptureAsync(), "fine");
        Assert.Empty(desktop.Pastes);
    }
}
