using System;
using System.IO;

namespace Spellify.Core;

/// <summary>What to check when nothing is selected, kept next to the word list.</summary>
public sealed class ScopeSetting(string? filePath = null)
{
    private readonly string _path = filePath
        ?? Path.Combine(Path.GetDirectoryName(PersonalDictionary.DefaultPath)!, "scope.txt");

    public CheckScope Load()
    {
        try
        {
            return Enum.TryParse<CheckScope>(File.ReadAllText(_path).Trim(), out var scope) && Enum.IsDefined(scope)
                ? scope : CheckScope.WholeText;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return CheckScope.WholeText;
        }
    }

    public void Save(CheckScope scope)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
        File.WriteAllText(_path, scope.ToString());
    }
}
