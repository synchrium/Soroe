//
//  Transfer.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  設定の書き出し・読み込み（組とルール）。Mac 版と同じ形の 1 つの JSON なので、どちらで書き出してもどちらでも読める。
//  前回の記録（その PC での状態）と履歴は入れない：別の PC で使うと間違った判断になるため。
//  読み込むときは今の組を上書きしない（同じ名前なら「名前 (2)」）
//

using System.Text.Json;
using System.Text.Json.Serialization;

namespace Soroe.Core;

public sealed class SettingsFile
{
    /// <summary>「settings」（Soroe の設定のファイルのしるし。読むときはこれが無ければ断る）</summary>
    [JsonPropertyName("soroe")] public string Kind { get; set; } = "";
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    [JsonPropertyName("exported_at")] public string ExportedAt { get; set; } = "";
    [JsonPropertyName("pairs")] public Dictionary<string, Pair> Pairs { get; set; } = [];
    [JsonPropertyName("rules")] public Dictionary<string, List<Rule>> Rules { get; set; } = [];
}

/// <summary>読み込んだ 1 つの組（どの名前で入れたか・場所が見つかるか）</summary>
public sealed record ImportedPair(string Original, string Name, bool Renamed, bool Found, int Rules);

public static class Transfer
{
    /// <summary>組とルールを 1 つの JSON にする（names が null なら全部）</summary>
    public static string Export(this Store store, IEnumerable<string>? names = null)
    {
        var dict = store.PairDict();
        var pick = names?.ToHashSet() ?? dict.Keys.ToHashSet();
        var f = new SettingsFile { Kind = "settings", ExportedAt = Time.Text(DateTime.Now, "yyyy-MM-dd'T'HH:mm:ss") };
        foreach (var (n, p) in dict.Where(kv => pick.Contains(kv.Key)).OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            f.Pairs[n] = p;
            var r = store.RulesOf(n);
            if (r.Count > 0) f.Rules[n] = r;
        }
        return JsonSerializer.Serialize(f, Json.Options);
    }

    /// <summary>書き出したものを読む（Soroe の設定でなければ例外）</summary>
    public static SettingsFile Parse(string json)
    {
        SettingsFile? f;
        try { f = JsonSerializer.Deserialize<SettingsFile>(json, Json.Options); }
        catch (JsonException) { f = null; }
        if (f == null || f.Kind != "settings" || f.Pairs == null)
            throw new RunError(RunError.Kinds.NotAllowed, Loc.T("Soroe の設定のファイルではありません"));
        if (f.Version > 1) throw new RunError(RunError.Kinds.NotAllowed, Loc.T("新しい版の Soroe で書き出した設定です。Soroe を新しくしてから読み込んでください"));
        return f;
    }

    /// <summary>読み込む。今の組は上書きしない（同じ名前なら「名前 (2)」）。履歴に残す</summary>
    public static List<ImportedPair> Import(this Store store, SettingsFile f)
    {
        var dict = store.PairDict();
        var o = new List<ImportedPair>();
        foreach (var (orig, p0) in f.Pairs.OrderBy(kv => kv.Key, StringComparer.Ordinal))
        {
            var p = p0.Copy();
            var name = orig;
            for (var n = 2; dict.ContainsKey(name); n++) name = $"{orig} ({n})";
            p.Name = name;
            // 片方がもう片方の中にあるなど、作れない組は入れない
            var problems = Paths.PairProblems(name, p.Left, p.Right, dict.Keys);
            if (problems.Count > 0 && !problems.All(x => x.Contains(Loc.T("既にあります")))) continue;
            dict[name] = p;
            var rules = f.Rules.GetValueOrDefault(orig) ?? [];
            if (rules.Count > 0) store.SaveRules(name, rules);
            var found = Directory.Exists(p.Left) && Directory.Exists(p.Right);
            o.Add(new ImportedPair(orig, name, name != orig, found, rules.Count));
        }
        store.Save(dict, "pairs.json");
        foreach (var x in o)
            store.AppendLog(x.Name, "組を読み込んだ", "", (x.Renamed ? Loc.F("「{0}」と同じ名前があったので「{1}」で、", x.Original, x.Name) : "")
                + Loc.F("ルール {0} 個", x.Rules) + (x.Found ? "" : Loc.T("、この PC では場所が見つかりません（設定で場所を変えてください）")));
        return o;
    }
}
