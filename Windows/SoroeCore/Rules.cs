//
//  Rules.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  聞くことへの答え（記号と言葉）と「今後もこうする」のルール。記号は Mac・CLI と同じなので、ルールを共有できる。
//  組を作る・変える・外す（Mac の Pairs.swift と同じ決まり）
//

namespace Soroe.Core;

/// <summary>答え 1 つ（記号と、画面に出す言葉）</summary>
public sealed record Answer(string Key, string Text);

public static class Rules
{
    /// <summary>{L}・{R} は左右、{X} は起きた側、{Y} はその相手、{M} は正の側の名前に置きかえる</summary>
    static readonly Dictionary<Question, (string Key, string Text)[]> templates = new()
    {
        [Question.Conflict] = [("l", "{L} を使う"), ("r", "{R} を使う"), ("n", "新しい方を使う"), ("b", "両方残す"), ("s", "今回は飛ばす")],
        [Question.Only] = [("c", "{Y} にもコピー"), ("d", "{X} から消す（古い版へ）"), ("s", "今回は飛ばす")],
        [Question.Gone] = [("d", "{Y} からも消す（古い版へ）"), ("r", "{X} に戻す"), ("s", "今回は飛ばす")],
        [Question.Overwrite] = [("o", "{M} を上書き"), ("k", "{M} の今のままにする"), ("b", "両方残す"), ("s", "今回は飛ばす")],
    };

    /// <summary>答えの記号を言葉にする（「PC にもコピー」など）</summary>
    public static string AnswerText(this Pair pair, Question q, SideId? on, string key)
    {
        var t = templates[q].FirstOrDefault(x => x.Key == key).Text;
        if (t == null) return key;
        t = Loc.T(t);   // 表は日本語のまま持ち、使うときに訳す（言語を決める前に表ができても困らないように）
        return t.Replace("{L}", pair.Label(SideId.Left)).Replace("{R}", pair.Label(SideId.Right))
            .Replace("{X}", on is { } x ? pair.Label(x) : "").Replace("{Y}", on is { } y ? pair.Label(y.Other()) : "")
            .Replace("{M}", pair.Label(pair.MainSide));
    }

    /// <summary>ルールの答えの言葉。片方だけ・消えたは、どちらの側でも当てはまる言い方にする（Mac 版のルールの木と同じ）</summary>
    public static string RuleText(this Pair pair, Question q, string a) => (q, a) switch
    {
        (Question.Only, "c") => Loc.T("相手にもコピー"),
        (Question.Only, "d") => Loc.T("ある側から消す（古い版へ）"),
        (Question.Gone, "d") => Loc.T("もう片方からも消す（古い版へ）"),
        (Question.Gone, "r") => Loc.T("消えた側に戻す"),
        _ => pair.AnswerText(q, null, a),
    };

    /// <summary>選べる答え。消してはいけない側（ネットワーク上の場所など）を消す答えは出さない</summary>
    public static List<Answer> Answers(this Pair pair, Question q, SideId? on)
    {
        var o = new List<Answer>();
        foreach (var (key, _) in templates[q])
        {
            if (key == "d" && q == Question.Only && on is { } a && !pair.CanDelete(a)) continue;
            if (key == "d" && q == Question.Gone && on is { } b && !pair.CanDelete(b.Other())) continue;
            o.Add(new Answer(key, pair.AnswerText(q, on, key)));
        }
        return o;
    }

    /// <summary>ルールにできるフォルダー（近い順、最後は全体の ""）</summary>
    public static List<string> FoldersFor(string path)
    {
        var dir = Paths.Parent(path);
        var parts = dir.Length == 0 ? [] : dir.Split('/');
        var o = new List<string>();
        for (var n = parts.Length; n > 0; n--) o.Add(string.Join('/', parts[..n]));
        o.Add("");
        return o;
    }

    /// <summary>いちばん近い（深い）フォルダーのルールが勝つ</summary>
    public static Rule? Match(IEnumerable<Rule> rules, string path, Question q) =>
        rules.Where(r => r.Q == q && (r.Folder.Length == 0 || path == r.Folder || path.StartsWith(r.Folder + "/", StringComparison.Ordinal)))
            .OrderByDescending(r => r.Folder.Length).FirstOrDefault();

    /// <summary>「今後もこうする」：ルールを足して保存し、履歴に残す（同じフォルダー・同じ種類のルールは置きかえる）</summary>
    public static Rule AddRule(this Store store, Pair pair, PlanItem item, string answer, string folder)
    {
        if (item.Question is not { } q) throw new RunError(RunError.Kinds.BadAnswer, Loc.F("分からない答え {0}: {1}", answer, item.Path));
        var r = new Rule { Folder = folder, Q = q, A = answer };
        var rules = store.RulesOf(pair.Name);
        rules.RemoveAll(x => x.Folder == r.Folder && x.Q == r.Q);
        rules.Add(r);
        store.SaveRules(pair.Name, rules);
        store.AppendLog(pair.Name, "ルールを作った", folder.Length == 0 ? Loc.T("全体") : folder,
            Loc.F("{0}とき → {1}（{2} で）", q.Label(), pair.AnswerText(q, item.On, answer), item.Path));
        return r;
    }

    /// <summary>ルールを消す（次からはまた聞く）。履歴に残す</summary>
    public static void RemoveRule(this Store store, Pair pair, Rule rule)
    {
        var rules = store.RulesOf(pair.Name);
        rules.RemoveAll(x => x == rule);
        store.SaveRules(pair.Name, rules);
        store.AppendLog(pair.Name, "ルールを消した", rule.Folder.Length == 0 ? Loc.T("全体") : rule.Folder,
            Loc.F("{0}とき → {1}（次からはまた聞きます）", rule.Q.Label(), pair.RuleText(rule.Q, rule.A)));
    }
}

public static class PairStore
{
    /// <summary>新しい組（Mac・CLI と同じ初めの値）</summary>
    public static Pair Make(string name, string left, string right, PairKind kind, SideId main = SideId.Right,
        List<string>? names = null, List<SideId>? allowDelete = null, string backup = "side", List<string>? exclude = null)
    {
        var l = Paths.Standardize(left);
        var r = Paths.Standardize(right);
        var mounts = new Dictionary<string, string>();
        if (Paths.FindMount(l) is { } ml) mounts["left"] = ml;
        if (Paths.FindMount(r) is { } mr) mounts["right"] = mr;
        var allow = allowDelete ?? EnumText.Sides.Where(s => !Paths.IsNetworkPath(s == SideId.Left ? l : r)).ToList();
        return new Pair
        {
            Name = name.Trim(), Left = l, Right = r, Kind = kind, Main = main,
            Names = names ?? Paths.DefaultNames(l, r), AllowDelete = allow, Backup = backup,
            Exclude = exclude is { Count: > 0 } ? exclude : null, Mounts = mounts,
        };
    }

    /// <summary>本当に消してよい側（ミラーは保存した値ではなく「相手側だけ」。12-02：ミラーで変えていない「消してよい側」が履歴に出ていた）</summary>
    static List<SideId> Deletable(Pair p) => new[] { SideId.Left, SideId.Right }.Where(p.CanDelete).ToList();

    static string DeleteText(Pair p) => Deletable(p) is { Count: > 0 } d ? string.Join(Loc.T("・"), d.Select(p.Label)) : Loc.T("なし");

    /// <summary>組を足す（同じ名前があれば作らない）。履歴に残す</summary>
    public static void AddPair(this Store store, Pair pair)
    {
        var dict = store.PairDict();
        var problems = Paths.PairProblems(pair.Name, pair.Left, pair.Right, dict.Keys);
        if (problems.Count > 0) throw new RunError(RunError.Kinds.NotAllowed, problems[0]);
        dict[pair.Name] = pair;
        store.Save(dict, "pairs.json");
        store.AppendLog(pair.Name, "組を作った", "",
            Loc.F("{0}：{1} {2} ⇄ {3} {4}、消してよい側 {5}", pair.Kind.Label(), pair.Label(SideId.Left), pair.Left, pair.Label(SideId.Right), pair.Right, DeleteText(pair)));
    }

    /// <summary>組の設定を変える（左右の場所は変えない。名前を変えたら記録・ルール・履歴も付け替える）。
    /// そろえている途中なら止める</summary>
    public static void UpdatePair(this Store store, string oldName, Pair pair)
    {
        var dict = store.PairDict();
        if (!dict.TryGetValue(oldName, out var before)) throw new RunError(RunError.Kinds.Missing, Loc.F("組「{0}」が見つかりません", oldName));
        var moved = before.Left != pair.Left || before.Right != pair.Right;
        // そろえたことのある組は、記録が今の場所のものなので場所は変えない（読み込んだ組・作ったばかりの組は変えられる）
        if (moved && !store.State(oldName).IsFirst)
            throw new RunError(RunError.Kinds.NotAllowed, Loc.T("一度そろえた組は、左右の場所を変えられません。新しい組を作ってください"));
        if (moved)
        {
            pair.Left = Paths.Standardize(pair.Left);
            pair.Right = Paths.Standardize(pair.Right);
            var mounts = new Dictionary<string, string>();
            if (Paths.FindMount(pair.Left) is { } ml) mounts["left"] = ml;
            if (Paths.FindMount(pair.Right) is { } mr) mounts["right"] = mr;
            pair.Mounts = mounts;
        }
        var problems = Paths.PairProblems(pair.Name, pair.Left, pair.Right, dict.Keys.Where(k => k != oldName));
        if (problems.Count > 0) throw new RunError(RunError.Kinds.NotAllowed, problems[0]);
        PairLock lk;
        try { lk = store.LockPair(oldName); }
        catch (PlanStop e) { throw new RunError(RunError.Kinds.NotAllowed, e.Message); }
        using (lk)
        {
            if (pair.Name != oldName)
            {
                foreach (var rel in new[] { "state/{0}.json", "rules/{0}.json", "logs/{0}.log" })
                {
                    var from = store.Url(string.Format(rel, oldName));
                    if (File.Exists(from)) File.Move(from, store.Url(string.Format(rel, pair.Name)));
                }
            }
            before.Name = oldName;
            dict.Remove(oldName);
            dict[pair.Name] = pair;
            store.Save(dict, "pairs.json");
        }
        var changes = Changes(before, pair, oldName);
        store.AppendLog(pair.Name, "組を変えた", "", changes.Count == 0 ? Loc.T("変わったところなし") : string.Join("、", changes));
    }

    /// <summary>組を外す（フォルダーの中身には触らない。前回の記録とルールは消す、履歴は残す）</summary>
    public static void RemovePair(this Store store, string name)
    {
        var dict = store.PairDict();
        dict.Remove(name);
        store.Save(dict, "pairs.json");
        foreach (var rel in new[] { $"state/{name}.json", $"rules/{name}.json" })
            try { File.Delete(store.Url(rel)); } catch { }
        store.AppendLog(name, "組を外した", "", Loc.T("フォルダーの中身には触っていません"));
    }

    /// <summary>何を変えたか（履歴に書く）</summary>
    internal static List<string> Changes(Pair a, Pair b, string oldName)
    {
        var o = new List<string>();
        if (oldName != b.Name) o.Add(Loc.F("名前 {0} → {1}", oldName, b.Name));
        if (a.Left != b.Left) o.Add(Loc.F("{0} の場所 {1} → {2}", b.Label(SideId.Left), a.Left, b.Left));
        if (a.Right != b.Right) o.Add(Loc.F("{0} の場所 {1} → {2}", b.Label(SideId.Right), a.Right, b.Right));
        if (!a.Names.SequenceEqual(b.Names)) o.Add(Loc.F("表示名 {0} → {1}", string.Join(Loc.T("・"), a.Names), string.Join(Loc.T("・"), b.Names)));
        if (a.Kind != b.Kind) o.Add(Loc.F("種類 {0} → {1}", a.Kind.Label(), b.Kind.Label()));
        if ((a.Kind != PairKind.Both || b.Kind != PairKind.Both) && a.MainSide != b.MainSide)
            o.Add(Loc.F("正 {0} → {1}", a.Label(a.MainSide), b.Label(b.MainSide)));
        if (!Deletable(a).ToHashSet().SetEquals(Deletable(b))) o.Add(Loc.F("消してよい側 {0} → {1}", DeleteText(a), DeleteText(b)));
        string Bk(string? x) => x == "local" ? Loc.T("この PC") : Loc.T("それぞれの側");
        if ((a.Backup ?? "side") != (b.Backup ?? "side")) o.Add(Loc.F("古い版の置き場所 {0} → {1}", Bk(a.Backup), Bk(b.Backup)));
        var ea = a.Exclude ?? [];
        var eb = b.Exclude ?? [];
        var added = eb.Where(x => !ea.Contains(x)).ToList();
        var removed = ea.Where(x => !eb.Contains(x)).ToList();
        if (added.Count > 0) o.Add(Loc.F("外すものを足した {0}", string.Join(Loc.T("・"), added)));
        if (removed.Count > 0) o.Add(Loc.F("外すものから戻した {0}", string.Join(Loc.T("・"), removed)));
        var ca = a.CloseApps ?? [];
        var cb = b.CloseApps ?? [];
        var appsAdded = cb.Where(x => !ca.Contains(x, StringComparer.OrdinalIgnoreCase)).ToList();
        var appsRemoved = ca.Where(x => !cb.Contains(x, StringComparer.OrdinalIgnoreCase)).ToList();
        if (appsAdded.Count > 0) o.Add(Loc.F("閉じておくアプリを足した {0}", string.Join(Loc.T("・"), appsAdded)));
        if (appsRemoved.Count > 0) o.Add(Loc.F("閉じておくアプリから外した {0}", string.Join(Loc.T("・"), appsRemoved)));
        return o;
    }
}
