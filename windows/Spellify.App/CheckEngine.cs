using System.Collections.Generic;
using System.Linq;
using Spellify.Core;

namespace Spellify.App;

/// <summary>Runs every checker over a piece of text.</summary>
internal sealed class CheckEngine(RuleEngine rules, SpellChecker spelling, PersonalDictionary dictionary)
{
    public List<Issue> Check(string text, bool startsSentence = true) =>
        Corrector.Merge(rules.Check(text, startsSentence).Concat(spelling.Check(text)), text, dictionary.Keys);
}
