using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using Spellify.Core;

namespace Spellify.App;

/// <summary>The spell checker built in to Windows. Runs entirely on this computer.</summary>
internal sealed class SpellChecker
{
    private readonly ISpellChecker? _checker;

    public string? Language { get; }
    public bool IsAvailable => _checker != null;

    public SpellChecker()
    {
        try
        {
            var factory = (ISpellCheckerFactory)new SpellCheckerFactoryClass();
            foreach (var language in new[] { CultureInfo.CurrentUICulture.Name, CultureInfo.CurrentCulture.Name, "en-US", "en-GB" })
            {
                if (language.Length == 0 || !factory.IsSupported(language)) continue;
                _checker = factory.CreateSpellChecker(language);
                Language = language;
                break;
            }
        }
        catch (Exception error) when (error is COMException or InvalidCastException or ArgumentException)
        {
            _checker = null;
        }
    }

    public List<Issue> Check(string text)
    {
        var issues = new List<Issue>();
        if (_checker == null || text.Length == 0) return issues;
        var errors = _checker.ComprehensiveCheck(text);
        while (errors.Next(out var error) == 0 && error != null)
        {
            var start = (int)error.GetStartIndex();
            var length = (int)error.GetLength();
            if (start < 0 || length <= 0 || start + length > text.Length) continue;
            var word = text.Substring(start, length);
            switch (error.GetCorrectiveAction())
            {
                case CorrectiveAction.GetSuggestions:
                    issues.Add(new Issue(start, length, word, Suggest(word), "Spelling",
                        "Not found in the dictionary.", IssueSource.Spelling));
                    break;
                case CorrectiveAction.Replace:
                    var replacement = error.GetReplacement();
                    var suggestions = new List<string> { replacement };
                    foreach (var other in Suggest(word))
                        if (!suggestions.Contains(other)) suggestions.Add(other);
                    issues.Add(new Issue(start, length, word, suggestions, "Spelling",
                        "Suggested by Windows autocorrect.", IssueSource.Spelling));
                    break;
                case CorrectiveAction.Delete:
                    // Take the space before the repeated word with it.
                    while (start > 0 && text[start - 1] == ' ') { start--; length++; }
                    issues.Add(new Issue(start, length, text.Substring(start, length), new[] { "" }, "Grammar",
                        "This word is repeated.", IssueSource.Spelling));
                    break;
            }
        }
        return issues;
    }

    private List<string> Suggest(string word)
    {
        var result = new List<string>();
        var list = _checker!.Suggest(word);
        var item = new string[1];
        while (result.Count < 6 && list.Next(1, item, IntPtr.Zero) == 0) result.Add(item[0]);
        return result;
    }

    // Interfaces from spellcheck.h. Method order must match the header.

    [ComImport, Guid("7AB36653-1796-484B-BDFA-E74F1DB7C1DC")]
    private class SpellCheckerFactoryClass { }

    [ComImport, Guid("8E018A9D-2415-4677-BF08-794EA61F94BB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISpellCheckerFactory
    {
        IEnumString GetSupportedLanguages();
        [return: MarshalAs(UnmanagedType.Bool)]
        bool IsSupported([MarshalAs(UnmanagedType.LPWStr)] string languageTag);
        ISpellChecker CreateSpellChecker([MarshalAs(UnmanagedType.LPWStr)] string languageTag);
    }

    [ComImport, Guid("B6FD0B71-E2BC-4653-8D05-F197E412770B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISpellChecker
    {
        [return: MarshalAs(UnmanagedType.LPWStr)]
        string GetLanguageTag();
        IEnumSpellingError Check([MarshalAs(UnmanagedType.LPWStr)] string text);
        IEnumString Suggest([MarshalAs(UnmanagedType.LPWStr)] string word);
        void Add([MarshalAs(UnmanagedType.LPWStr)] string word);
        void Ignore([MarshalAs(UnmanagedType.LPWStr)] string word);
        void AutoCorrect([MarshalAs(UnmanagedType.LPWStr)] string from, [MarshalAs(UnmanagedType.LPWStr)] string to);
        byte GetOptionValue([MarshalAs(UnmanagedType.LPWStr)] string optionId);
        IEnumString GetOptionIds();
        [return: MarshalAs(UnmanagedType.LPWStr)]
        string GetId();
        [return: MarshalAs(UnmanagedType.LPWStr)]
        string GetLocalizedName();
        uint AddSpellCheckerChanged(IntPtr handler);
        void RemoveSpellCheckerChanged(uint cookie);
        IntPtr GetOptionDescription([MarshalAs(UnmanagedType.LPWStr)] string optionId);
        IEnumSpellingError ComprehensiveCheck([MarshalAs(UnmanagedType.LPWStr)] string text);
    }

    [ComImport, Guid("803E3BD4-2828-4410-8290-418D1D73C762"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IEnumSpellingError
    {
        [PreserveSig]
        int Next([MarshalAs(UnmanagedType.Interface)] out ISpellingError? error);
    }

    [ComImport, Guid("B7C82D61-FBE8-4B47-9B27-6C0D2E0DE0A3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISpellingError
    {
        uint GetStartIndex();
        uint GetLength();
        CorrectiveAction GetCorrectiveAction();
        [return: MarshalAs(UnmanagedType.LPWStr)]
        string GetReplacement();
    }

    private enum CorrectiveAction { None = 0, GetSuggestions = 1, Replace = 2, Delete = 3 }
}
