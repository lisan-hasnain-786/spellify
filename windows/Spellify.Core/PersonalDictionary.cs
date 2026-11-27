using System.Text;

namespace Spellify.Core;

/// <summary>The user's own word list. Words in it are never flagged. One word per line.</summary>
public sealed class PersonalDictionary
{
    private List<string> _words = new();

    public IReadOnlyList<string> Words => _words;

    public string FilePath { get; }

    public static string DefaultPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Spellify", "words.txt");

    /// <summary>Comparison form of a word: case and apostrophe style do not matter.</summary>
    public static string Key(string word) => word.Trim().Replace('’', '\'').ToLowerInvariant();

    public HashSet<string> Keys => _words.Select(Key).ToHashSet();

    public PersonalDictionary(string? filePath = null)
    {
        FilePath = filePath ?? DefaultPath;
        Load();
    }

    public void Load()
    {
        _words = new List<string>();
        if (!File.Exists(FilePath)) return;
        foreach (var line in File.ReadAllLines(FilePath, Encoding.UTF8)) Insert(line);
    }

    /// <summary>Returns false if the word is empty or already listed.</summary>
    public bool Add(string word)
    {
        if (!Insert(word)) return false;
        Save();
        return true;
    }

    public void Remove(string word)
    {
        _words.RemoveAll(w => Key(w) == Key(word));
        Save();
    }

    private bool Insert(string word)
    {
        var trimmed = word.Trim();
        if (trimmed.Length == 0 || Keys.Contains(Key(trimmed))) return false;
        _words.Add(trimmed);
        _words.Sort(StringComparer.CurrentCultureIgnoreCase);
        return true;
    }

    private void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(FilePath))!);
        File.WriteAllLines(FilePath, _words, new UTF8Encoding(false));
    }
}
