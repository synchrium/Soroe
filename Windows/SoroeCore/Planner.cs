//
//  Planner.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  何をするかを決める（Mac の Planner.swift・Python の試作 CLI と同じ判断）。ファイルは何も変えない
//

namespace Soroe.Core;

public enum ActionKind { Copy, Record, Forget, Ask, Delete }

/// <summary>1 つのファイルについてやること</summary>
/// <param name="From">コピーの元（Copy のとき）</param>
/// <param name="Q">聞くことの種類（Ask のとき）</param>
/// <param name="On">聞くことが起きた側（Ask のとき、無いこともある）</param>
public readonly record struct FileAction(ActionKind Kind, SideId? From = null, Question? Q = null, SideId? On = null)
{
    public static FileAction Copy(SideId from) => new(ActionKind.Copy, From: from);
    public static readonly FileAction Record = new(ActionKind.Record);
    public static readonly FileAction Forget = new(ActionKind.Forget);
    public static FileAction Ask(Question q, SideId? on) => new(ActionKind.Ask, Q: q, On: on);
    /// <summary>消す（ミラーで、正に無いものを相手から。聞かない）</summary>
    public static FileAction Delete(SideId on) => new(ActionKind.Delete, On: on);
}

public sealed record PlanItem(string Path, FileAction Action, string Why)
{
    /// <summary>ルールで答えが決まったとき</summary>
    public Rule? Rule { get; set; }

    /// <summary>聞くことの種類（聞かないものは null）</summary>
    public Question? Question => Action.Kind == ActionKind.Ask ? Action.Q : null;

    /// <summary>聞くことが起きた側</summary>
    public SideId? On => Action.Kind == ActionKind.Ask ? Action.On : null;
}

/// <summary>止める理由（何もしていない）</summary>
public sealed class PlanStop : Exception
{
    public enum Kinds { NotMounted, NotFound, Empty, Busy, Cancelled, MirrorEmpty }

    public Kinds Kind { get; }

    PlanStop(Kinds kind, string message) : base(message) { Kind = kind; }

    /// <summary>画面・履歴に出すときは、ユーザーのフォルダーを ~ に縮める（ユーザー名が、共有するスクリーンショットなどに写らないように）</summary>
    static string Tilde(string path)
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (string.IsNullOrEmpty(home)) return path;
        if (string.Equals(path, home, StringComparison.OrdinalIgnoreCase)) return "~";
        return path.StartsWith(home + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) ? "~" + path[home.Length..] : path;
    }

    public static PlanStop NotMounted(string label, string mount) =>
        new(Kinds.NotMounted, Loc.F("⛔ {0} の {1} がつながっていません。何もしていません", label, mount));

    public static PlanStop NotFound(string label, string path) =>
        new(Kinds.NotFound, Loc.F("⛔ {0}「{1}」が見つかりません。NAS やサーバーがつながっていないかもしれません。何もしていません", label, Tilde(path)));

    public static PlanStop Empty(string label, string path, int before) =>
        new(Kinds.Empty, Loc.F("⛔ {0}「{1}」が空っぽです。前回は {2} 個ありました。つながっていないか、場所が違うかもしれないので止めました。何もしていません", label, Tilde(path), before));

    public static PlanStop Busy(string name) =>
        new(Kinds.Busy, Loc.F("⛔ 組「{0}」は、ほかで（もう 1 つの Soroe で）そろえている途中です。終わってからもう一度。何もしていません", name));

    public static PlanStop MirrorEmpty(string label, string path, string other) =>
        new(Kinds.MirrorEmpty, Loc.F("⛔ 正の {0}「{1}」が空っぽです。このままだと {2} の中身を全部消すことになるので止めました。場所が合っているか確かめてください。何もしていません", label, Tilde(path), other));

    public static PlanStop Cancelled() => new(Kinds.Cancelled, Loc.T("見なおしを止めました。何もしていません"));
}

public sealed class Plan
{
    public List<PlanItem> Items { get; init; } = [];
    public bool IsFirst { get; init; }
    public Dictionary<SideId, int> Counts { get; init; } = [];
    /// <summary>調べた両側の中身（そろえるときに、実際の名前と計算済みの中身を使う）</summary>
    public Dictionary<SideId, SideScan> Sides { get; init; } = [];
    /// <summary>読めなかったフォルダー（側ごと）。この中のファイルは何も判断していない</summary>
    public Dictionary<SideId, List<string>> Unreadable { get; init; } = [];
    /// <summary>読めなかったフォルダーのせいで判断しなかったファイルの数</summary>
    public int Skipped { get; init; }
    /// <summary>大文字・小文字だけが違う名前（Windows・Mac・NAS では同じ名前になるので、何もしていない）</summary>
    public List<List<string>> CaseClash { get; init; } = [];

    public IEnumerable<PlanItem> Copies => Items.Where(i => i.Action.Kind == ActionKind.Copy);
    public IEnumerable<PlanItem> ByRule => Items.Where(i => i.Rule != null);
    public IEnumerable<PlanItem> Asks => Items.Where(i => i.Action.Kind == ActionKind.Ask && i.Rule == null);
    public IEnumerable<PlanItem> Deletes => Items.Where(i => i.Action.Kind == ActionKind.Delete);
    public IEnumerable<PlanItem> Quiet => Items.Where(i => i.Action.Kind is ActionKind.Record or ActionKind.Forget);
}

public enum Status { None, New, Same, Touched, Changed, Gone }

/// <summary>見なおしの進み具合</summary>
public abstract record PlanProgress
{
    /// <summary>両側のファイルを数えている</summary>
    public sealed record Scanning(int Left, int Right, bool LeftDone, bool RightDone) : PlanProgress;
    /// <summary>前回と比べている（何個目か・全部で何個か・今のファイル）</summary>
    public sealed record Comparing(int Done, int Total, string Path) : PlanProgress;
}

public sealed class Planner(Pair pair)
{
    /// <summary>前回の記録が無いのに、両方にあって中身が違うときの理由（カードの説明もこれで分ける）</summary>
    public static string BothDiffer => Loc.T("両方にあって中身が違う");
    /// <summary>日時の差がこれ以下なら同じ（FAT・SMB の丸め）</summary>
    public const double MTimeSlack = 2.0;
    /// <summary>前回これ以上あった側が空っぽなら止める</summary>
    public const int EmptyMin = 10;

    /// <summary>ミラー：正（main）は絶対に変えず、相手（sub）を正に合わせる。聞かない</summary>
    PlanItem? DecideMirror(string p, SideScan L, SideScan R, Dictionary<SideId, Status> st, Recorded? s, Func<FileAction, string, PlanItem> Item)
    {
        var main = Pair.MainSide;
        var sub = main.Other();
        string Lb(SideId x) => Pair.Label(x);
        switch (Present(st[main]), Present(st[sub]))
        {
            case (true, true):
                var changed = st[main] is Status.New or Status.Changed || st[sub] is Status.New or Status.Changed;
                if (!changed) return st.Values.Contains(Status.Touched) ? Item(FileAction.Record, Loc.T("中身は同じ（日時だけ違った）")) : null;
                if (SameContent(L, R, p)) return Item(FileAction.Record, Loc.T("両方にあって中身は同じ"));
                return Item(FileAction.Copy(main), Loc.F("{0} に合わせる（{1} と中身が違う）", Lb(main), Lb(sub)));
            case (true, false):
                return Item(FileAction.Copy(main), s == null ? Loc.F("{0} にだけある", Lb(main))
                    : Loc.F("{0} で消えていたので、{1} からコピーし直す", Lb(sub), Lb(main)));
            case (false, true):
                return Item(FileAction.Delete(sub), s == null ? Loc.F("{0} に無い", Lb(main)) : Loc.F("{0} で消えた", Lb(main)));
            default:
                return null;
        }
    }

    public Pair Pair { get; } = pair;

    /// <summary>相手が見つからない・マウントが外れているときは止める</summary>
    public void CheckReachable()
    {
        foreach (var side in EnumText.Sides)
        {
            var m = Pair.Mount(side);
            if (m != null && !Paths.IsMountPoint(m)) throw PlanStop.NotMounted(Pair.Label(side), m);
            if (!Directory.Exists(Pair.PathOf(side))) throw PlanStop.NotFound(Pair.Label(side), Pair.PathOf(side));
        }
    }

    internal static Status StatusOf(SideScan scan, string p, Recorded? s)
    {
        if (!scan.Files.TryGetValue(p, out var ent)) return s == null ? Status.None : Status.Gone;
        if (s == null) return Status.New;
        var e = s[scan.Side];
        if (ent.Size != e.Size) return Status.Changed;
        if (Math.Abs(ent.MTime - e.M) <= MTimeSlack) return Status.Same;
        // サイズが同じで日時だけ違う → 中身で確かめる（SMB で日時がずれることがある）
        if (e.Sha != null && scan.Sha(p) == e.Sha) return Status.Touched;
        return Status.Changed;
    }

    static bool Present(Status s) => s is not (Status.None or Status.Gone);

    static bool SameContent(SideScan l, SideScan r, string p) =>
        l.Files.TryGetValue(p, out var a) && r.Files.TryGetValue(p, out var b) && a.Size == b.Size && l.Sha(p) is { } x && x == r.Sha(p);

    internal PlanItem? Decide(string p, Dictionary<SideId, SideScan> sides, Recorded? s, bool first)
    {
        var L = sides[SideId.Left];
        var R = sides[SideId.Right];
        var st = new Dictionary<SideId, Status> { [SideId.Left] = StatusOf(L, p, s), [SideId.Right] = StatusOf(R, p, s) };
        var main = Pair.MainSide;
        var sub = main.Other();
        string Lb(SideId x) => Pair.Label(x);
        PlanItem Item(FileAction a, string why) => new(p, a, why);

        if (!Present(st[SideId.Left]) && !Present(st[SideId.Right]))
            return s == null ? null : Item(FileAction.Forget, Loc.T("両方で消えた"));
        if (Pair.Kind == PairKind.Mirror) return DecideMirror(p, L, R, st, s, Item);

        // 両方にある
        if (Present(st[SideId.Left]) && Present(st[SideId.Right]))
        {
            var changed = EnumText.Sides.Where(x => st[x] is Status.New or Status.Changed).ToList();
            if (changed.Count == 0)
                return st.Values.Contains(Status.Touched) ? Item(FileAction.Record, Loc.T("中身は同じ（日時だけ違った）")) : null;
            if (changed.Count == 2 || s == null)
            {
                if (SameContent(L, R, p)) return Item(FileAction.Record, Loc.T("両方にあって中身は同じ"));
                if (Pair.Kind == PairKind.Add)
                    return Item(FileAction.Ask(Question.Overwrite, null), Loc.F("{0} と {1} で中身が違う", Lb(sub), Lb(main)));
                // 前回の記録が無い（初めての同期・両方で新しく作った）なら「変わった」ではない
                return Item(FileAction.Ask(Question.Conflict, null), s == null ? BothDiffer : Loc.T("両方で変わった"));
            }
            var x0 = changed[0];
            if (Pair.Kind == PairKind.Add)
            {
                if (x0 == main) return Item(FileAction.Record, Loc.F("{0} だけで変わった（足すだけなので戻さない）", Lb(main)));
                return Item(FileAction.Ask(Question.Overwrite, null), Loc.F("{0} で変わった（上書きは聞く）", Lb(sub)));
            }
            return Item(FileAction.Copy(x0), Loc.F("{0} で変わった", Lb(x0)));
        }

        // 片方にだけある
        var has = Present(st[SideId.Left]) ? SideId.Left : SideId.Right;
        var lost = has.Other();
        if (st[lost] == Status.None)
        {
            // 前回の記録が無い → 新しく増えた
            if (Pair.Kind == PairKind.Fav && has == main) return null;   // 正にだけあるものは流さない
            if (Pair.Kind == PairKind.Add)
                return has == main ? null : Item(FileAction.Copy(has), Loc.F("{0} で増えた", Lb(has)));
            if (first) return Item(FileAction.Ask(Question.Only, has), Loc.F("初めての同期で、{0} にだけある", Lb(has)));
            return Item(FileAction.Copy(has), Loc.F("{0} で増えた", Lb(has)));
        }
        // 前回はあったのに、lost の側で消えた
        if (Pair.Kind == PairKind.Fav && lost == sub)
            return Item(FileAction.Forget, Loc.F("{0} から外した（{1} は消さない）", Lb(sub), Lb(main)));
        if (Pair.Kind == PairKind.Add && lost == sub)
            return Item(FileAction.Forget, Loc.F("{0} で消えた（足すだけなので {1} は消さない）", Lb(sub), Lb(main)));
        var why = Loc.F("{0} で消えた", Lb(lost)) + (st[has] == Status.Changed ? Loc.T("（もう片方では変わっている）") : "");
        return Item(FileAction.Ask(Question.Gone, lost), why);
    }

    /// <summary>両側を調べて、何をするかの一覧を作る（何も変えない）。
    /// progress は裏のスレッドから呼ぶので、画面に出すときは画面のスレッドへ移すこと</summary>
    public Plan MakePlan(SyncState state, IReadOnlyList<Rule> rules, Action<PlanProgress>? progress = null, StopFlag? stop = null)
    {
        CheckReachable();
        // 両側を同時に調べる（片方が NAS でも、もう片方を待たせない）
        var left = new SideScan(Pair, SideId.Left);
        var right = new SideScan(Pair, SideId.Right);
        var counter = new ScanCounter(progress);
        Parallel.Invoke(
            () => { left.Scan(stop, n => counter.Set(SideId.Left, n)); counter.Done(SideId.Left); },
            () => { right.Scan(stop, n => counter.Set(SideId.Right, n)); counter.Done(SideId.Right); });
        if (stop?.IsStopped == true) throw PlanStop.Cancelled();
        var sides = new Dictionary<SideId, SideScan> { [SideId.Left] = left, [SideId.Right] = right };
        // ミラー：正が空っぽなのに相手にはある → 選び間違いかつながっていない。相手を全部消してしまうので止める
        if (Pair.Kind == PairKind.Mirror && sides[Pair.MainSide].Files.Count == 0 && sides[Pair.MainSide.Other()].Files.Count > 0)
            throw PlanStop.MirrorEmpty(Pair.Label(Pair.MainSide), Pair.PathOf(Pair.MainSide), Pair.Label(Pair.MainSide.Other()));
        if (state.Files.Count >= EmptyMin)
            foreach (var side in EnumText.Sides)
                if (sides[side].Files.Count == 0)
                    throw PlanStop.Empty(Pair.Label(side), Pair.PathOf(side), state.Files.Count);
        var undecided = new HashSet<string>(state.Undecided ?? [], StringComparer.Ordinal);
        var paths = new SortedSet<string>(left.Files.Keys, StringComparer.Ordinal);
        paths.UnionWith(right.Files.Keys);
        paths.UnionWith(state.Files.Keys);
        var sorted = paths.ToList();
        // 大文字・小文字だけが違う名前は、どちらがどちらか決められないので何もしない（上書きの事故を防ぐ）
        var clashes = sorted.GroupBy(p => p.ToLowerInvariant()).Where(g => g.Count() > 1)
            .Select(g => g.OrderBy(x => x, StringComparer.Ordinal).ToList()).OrderBy(g => g[0], StringComparer.Ordinal).ToList();
        var clashSet = clashes.SelectMany(x => x).ToHashSet(StringComparer.Ordinal);
        var items = new List<PlanItem>();
        var skipped = 0;
        var lastTold = DateTime.MinValue;
        for (var i = 0; i < sorted.Count; i++)
        {
            var p = sorted[i];
            if (stop?.IsStopped == true) throw PlanStop.Cancelled();
            // 読めなかったフォルダーの中は、あるのか無いのか分からない →「消えた」と見ないよう、何もしない
            if (left.InUnreadable(p) || right.InUnreadable(p)) { skipped++; continue; }
            if (clashSet.Contains(p)) continue;
            if (progress != null && (DateTime.UtcNow - lastTold).TotalSeconds > 0.2)
            {
                lastTold = DateTime.UtcNow;
                progress(new PlanProgress.Comparing(i, sorted.Count, p));
            }
            state.Files.TryGetValue(p, out var rec);
            var it = Decide(p, sides, rec, state.IsFirst || undecided.Contains(p));
            if (it == null) continue;
            if (it.Question is { } q) it.Rule = Rules.Match(rules, p, q);
            items.Add(it);
        }
        return new Plan
        {
            Items = items,
            IsFirst = state.IsFirst,
            Counts = new() { [SideId.Left] = left.Files.Count, [SideId.Right] = right.Files.Count },
            Sides = sides,
            Unreadable = new[] { (SideId.Left, left.Unreadable), (SideId.Right, right.Unreadable) }
                .Where(x => x.Item2.Count > 0).ToDictionary(x => x.Item1, x => x.Item2),
            Skipped = skipped,
            CaseClash = clashes,
        };
    }
}

/// <summary>両側の数をまとめて知らせる（2 つのスレッドから呼ばれる）</summary>
sealed class ScanCounter(Action<PlanProgress>? progress)
{
    readonly object gate = new();
    int left, right;
    bool leftDone, rightDone;

    public void Set(SideId side, int n)
    {
        PlanProgress p;
        lock (gate) { if (side == SideId.Left) left = n; else right = n; p = Snapshot(); }
        progress?.Invoke(p);
    }

    public void Done(SideId side)
    {
        PlanProgress p;
        lock (gate) { if (side == SideId.Left) leftDone = true; else rightDone = true; p = Snapshot(); }
        progress?.Invoke(p);
    }

    PlanProgress Snapshot() => new PlanProgress.Scanning(left, right, leftDone, rightDone);
}

/// <summary>「止める」の合図（画面から押す。そろえるときは 1 つのファイルを終えたところで止まる）</summary>
public sealed class StopFlag
{
    volatile bool on;
    public void Stop() => on = true;
    public bool IsStopped => on;
}
