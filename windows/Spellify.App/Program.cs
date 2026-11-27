using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;
using Spellify.Core;

namespace Spellify.App;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        if (args.Length == 2 && args[0] == "--self-test") return SelfTest(args[1]);

        using var single = new Mutex(true, @"Local\Spellify.SingleInstance", out var first);
        if (!first) return 0;
        Application.Run(new TrayApp());
        return 0;
    }

    /// <summary>Checks that the app can load its rules, correct text and register the shortcut.</summary>
    private static int SelfTest(string report)
    {
        var lines = new List<string>();
        var passed = false;
        try
        {
            var rules = RuleEngine.LoadBuiltIn();
            var spelling = new SpellChecker();
            var words = new PersonalDictionary(Path.Combine(Path.GetTempPath(), Guid.NewGuid() + ".txt"));
            const string text = "I has teh cat.";
            var issues = new CheckEngine(rules, spelling, words).Check(text);
            var result = Corrector.Apply(issues, Corrector.DefaultChoices(issues), text);
            using var hotKey = new HotKey();
            lines.Add($"rules loaded: {rules.Count}");
            lines.Add($"Windows spell checker: {(spelling.IsAvailable ? spelling.Language : "not available")}");
            lines.Add($"correction: {text} -> {result}");
            lines.Add($"Control+Shift+S registered: {(hotKey.IsRegistered ? "yes" : "no")}");
            passed = result.StartsWith("I have ", StringComparison.Ordinal) && hotKey.IsRegistered;
        }
        catch (Exception error)
        {
            lines.Add("self-test failed: " + error);
        }
        File.WriteAllLines(report, lines.Append(passed ? "passed" : "failed"));
        return passed ? 0 : 1;
    }
}
