//
//  Runner.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  そろえる（Mac の Runner.swift と同じ動き）
//  コピーは一時ファイルに書いて中身を確かめてから入れ替える。上書き・削除の前の版は必ず退避する。
//  見なおしたあとに変わったものには触らない。何をしたかは全部履歴に残す。前回の記録は途中でエラーがあっても保存する
//

namespace Soroe.Core;

/// <summary>そろえる途中のエラー（そのファイルだけ飛ばして続ける）</summary>
public sealed class RunError(RunError.Kinds kind, string message) : Exception(message)
{
    public enum Kinds { Io, Mismatch, Exists, NotAllowed, BadAnswer, Missing, ChangedSince, ChangedDuring }

    public Kinds Kind { get; } = kind;

    public static RunError ChangedSince(string p, string label) =>
        new(Kinds.ChangedSince, Loc.F("見なおしたあとに {0} で変わったので、触りませんでした。もう一度見なおしてください: {1}", label, p));

    public static RunError ChangedDuring(string p) =>
        new(Kinds.ChangedDuring, Loc.F("コピーしている間に元が書き換わったので、やめました（アプリで開いたままかもしれません）: {0}", p));

    public static RunError Mismatch(string p) => new(Kinds.Mismatch, Loc.F("コピーしたものが元と一致しません: {0}", p));
}

/// <summary>実行する前の確かめ：消す・上書きがどれだけあるか</summary>
public sealed record RunReview(int Count, int Risky, int Total, bool QuietOnly)
{
    /// <summary>消す・上書きがこれ以上なら止める</summary>
    public const int MassCount = 50;
    /// <summary>または、記録している数の 1 割以上（10 個以上のとき）</summary>
    public const double MassRatio = 0.10;

    /// <summary>思っていたより多くないか、強く確かめるべき</summary>
    public bool IsMass => Risky >= MassCount || (Risky >= 10 && Risky > Total * MassRatio);

    public int Percent => Risky * 100 / Math.Max(Total, 1);
}

/// <summary>やったことの数</summary>
public sealed class RunSummary
{
    public int Copy, Delete, Keep, Record;
    public List<(string Path, string Message)> Errors { get; } = [];
    /// <summary>前の版を退避した数と、その場所（「NAS の _Soroe_古い版/2026-11-19_222129」など）</summary>
    public int BackedUp;
    public List<string> BackupPlaces { get; } = [];
    /// <summary>途中で止めたとき、その理由（あなたが止めた・つながりが切れた）</summary>
    public string? Stopped;
    /// <summary>そろえたあとの、それぞれの側の数（「そろいました」に出す）</summary>
    public Dictionary<SideId, int> Counts { get; } = [];

    public string Text => Loc.F("コピー {0}・削除 {1}・両方残す {2}・記録 {3}・エラー {4}", Copy, Delete, Keep, Record, Errors.Count);
}

/// <summary>そろえる進み具合</summary>
public sealed record RunProgress(int Done, int Total, string Path)
{
    /// <summary>今のファイルの、コピーした大きさ・全体の大きさ（大きいファイルのときに出す）</summary>
    public long FileDone { get; init; }
    public long FileSize { get; init; }
    /// <summary>今していること（コピー・確かめ）</summary>
    public string Step { get; init; } = "";
}

/// <summary>一覧と答えから、実際にそろえる</summary>
public sealed class Runner
{
    /// <summary>古い版のフォルダーの名前（ディスクに残る名前なので訳さない。Mac 版と同じ）</summary>
    public const string BackupDirName = "_Soroe_古い版";

    public Pair Pair { get; }
    public Store Store { get; }
    public SyncState State { get; }
    readonly Dictionary<SideId, SideScan> sides;
    readonly Plan plan;
    readonly IReadOnlyDictionary<string, string> answers;
    readonly string stamp = Time.Text(DateTime.Now, "yyyy-MM-dd_HHmmss");
    readonly RunSummary done = new();
    string reason = "";
    RunProgress current = new(0, 0, "");

    /// <summary>画面の「止める」</summary>
    public StopFlag? StopFlag { get; set; }
    /// <summary>進み具合（裏のスレッドから呼ぶ。間引くのは受け取る側で）</summary>
    public Action<RunProgress>? Progress { get; set; }

    /// <summary>answers は「パス → 答えの記号」。答えが無くてルールで決まっているものはルールの答えを使う</summary>
    public Runner(Pair pair, Plan plan, SyncState state, IReadOnlyDictionary<string, string>? answers, Store store)
    {
        Pair = pair;
        this.plan = plan;
        State = state;
        this.answers = answers ?? new Dictionary<string, string>();
        Store = store;
        sides = plan.Sides;
    }

    void Tell(string step, long d, long size)
    {
        if (Progress == null) return;
        Progress(current with { Step = step, FileDone = d, FileSize = size });
    }

    /// <summary>このファイルの答え（あなたが選んだもの → ルール → 無し）</summary>
    string? AnswerOf(PlanItem it) => answers.TryGetValue(it.Path, out var a) ? a : it.Rule?.A;

    /// <summary>実際にやるもの。聞くことで「飛ばす」（または答え無し）は入れない。ただし初回の片方だけは、飛ばしたことを覚えるので入れる</summary>
    internal List<PlanItem> Work => plan.Items.Where(it =>
    {
        if (it.Question is not { } q) return true;
        return (AnswerOf(it) ?? "s") != "s" || q == Question.Only;
    }).ToList();

    /// <summary>消す・上書きする（前の版を退避する）かどうか</summary>
    bool Destructive(PlanItem it)
    {
        switch (it.Action.Kind)
        {
            case ActionKind.Copy: return sides[it.Action.From!.Value.Other()].Files.ContainsKey(it.Path);
            case ActionKind.Delete: return true;
            case ActionKind.Record or ActionKind.Forget: return false;
            default:
                var a = AnswerOf(it) ?? "s";
                return (it.Action.Q, a) switch
                {
                    (Question.Conflict, "l" or "r" or "n") => true,
                    (Question.Only or Question.Gone, "d") => true,
                    (Question.Overwrite, "o") => true,
                    _ => false,
                };
        }
    }

    /// <summary>実行する前の確かめ</summary>
    public RunReview Review()
    {
        var w = Work;
        var shown = w.Count(it => !(it.Question != null && (AnswerOf(it) ?? "s") == "s"));
        var quiet = w.All(it => it.Action.Kind switch
        {
            ActionKind.Record or ActionKind.Forget => true,
            ActionKind.Copy or ActionKind.Delete => false,
            _ => (AnswerOf(it) ?? "s") is "k" or "s",
        });
        var total = new[] { State.Files.Count, plan.Counts.GetValueOrDefault(SideId.Left), plan.Counts.GetValueOrDefault(SideId.Right), 1 }.Max();
        return new RunReview(shown, w.Count(Destructive), total, quiet);
    }

    /// <summary>そろえる。相手が見つからないときは何もしないで止める。1 つのファイルのエラーは記録して続ける</summary>
    public RunSummary Run()
    {
        var planner = new Planner(Pair);
        planner.CheckReachable();
        // 同じ組を 2 か所（アプリを 2 つ）で同時にそろえない（Mac の鍵とも同じ）
        using var lk = Store.LockPair(Pair.Name);
        var rv = Review();
        var items = Work;
        if (items.Count > 0) Store.AppendLog(Pair.Name, "同期を始めた", "", Loc.F("{0} 件（消す・上書き {1} 件）", rv.Count, rv.Risky));
        var lastSave = DateTime.UtcNow;
        for (var i = 0; i < items.Count; i++)
        {
            var it = items[i];
            current = new RunProgress(i, items.Count, it.Path);
            Progress?.Invoke(current);
            if (StopFlag?.IsStopped == true)
            {
                done.Stopped = Loc.F("あなたが止めました（残り {0} 件はそのまま）", items.Count - i);
                Store.AppendLog(Pair.Name, "止めた", "", Loc.F("残り {0} 件はそのまま", items.Count - i));
                break;
            }
            try
            {
                Apply(it);
            }
            catch (Exception e)
            {
                var msg = e.Message;
                done.Errors.Add((it.Path, msg));
                Store.AppendLog(Pair.Name, "エラー", it.Path, msg);
                // つながりが切れたなら、残りを 1 つずつ試さずに止める
                try { planner.CheckReachable(); }
                catch (PlanStop s)
                {
                    done.Stopped = Loc.F("{0}（残り {1} 件はそのまま）", s.Message, items.Count - i - 1);
                    Store.AppendLog(Pair.Name, "止めた", "", Loc.F("つながりが切れた。残り {0} 件はそのまま", items.Count - i - 1));
                    break;
                }
            }
            // 途中で落ちても、そこまでの記録が残るように、ときどき保存する
            if ((DateTime.UtcNow - lastSave).TotalSeconds > 15)
            {
                try { Store.SaveState(Pair.Name, State); } catch { }
                lastSave = DateTime.UtcNow;
            }
        }
        Progress?.Invoke(new RunProgress(items.Count, items.Count, ""));
        foreach (var side in EnumText.Sides) done.Counts[side] = sides[side].Files.Count;
        State.SyncedAt = Time.Text(DateTime.Now, "yyyy-MM-dd'T'HH:mm:ss");
        try { Store.SaveState(Pair.Name, State); }
        catch (Exception e)
        {
            done.Errors.Add(("", Loc.F("前回の記録を保存できませんでした: {0}", e.Message)));
            Store.AppendLog(Pair.Name, "エラー", "", Loc.T("前回の記録を保存できませんでした"));
        }
        if (items.Count > 0)
            Store.AppendLog(Pair.Name, done.Stopped != null ? "同期を途中で止めた"
                : done.Errors.Count == 0 ? "同期が終わった" : "同期が終わった（エラーあり）", "", done.Text);
        return done;
    }

    // ---------------------------------------------------------------- 1 つずつ

    void Apply(PlanItem it)
    {
        var p = it.Path;
        var a = AnswerOf(it);
        if (it.Question is { } q0)
        {
            var key = a ?? "s";
            var who = a == null ? Loc.T("答え無し")
                : !answers.ContainsKey(p) && it.Rule != null ? Loc.F("ルール「{0}」で自動", (it.Rule.Folder.Length == 0 ? Loc.T("全体") : it.Rule.Folder)) : Loc.T("あなたが選んだ");
            reason = Loc.F("（{0} → {1}、{2}）", it.Why, Pair.AnswerText(q0, it.On, key), who);
            if (key is "s" or "k")
                Store.AppendLog(Pair.Name, key == "s" ? "飛ばした" : "今のままにした", p, reason[1..^1]);
        }
        else reason = Loc.F("（{0}）", it.Why);

        var und = State.Undecided ?? [];
        var hadUndecided = State.Undecided != null;
        try
        {
            if (it.Question == Question.Only)
            {
                if ((a ?? "s") == "s")
                {
                    if (!und.Contains(p)) und.Add(p);
                    return;
                }
                und.Remove(p);
            }

            switch (it.Action.Kind)
            {
                case ActionKind.Copy: DoCopy(it.Action.From!.Value, p); return;
                case ActionKind.Delete: DoDelete(it.Action.On!.Value, p); return;
                case ActionKind.Record: Accept(p); return;
                case ActionKind.Forget: State.Files.Remove(p); return;
            }
            var q = it.Action.Q!.Value;
            var on = it.Action.On;
            if (a == null || a == "s") return;
            if (!Pair.Answers(q, on).Any(x => x.Key == a))
            {
                if (a == "d") throw new RunError(RunError.Kinds.NotAllowed, Loc.F("消さない設定の側です: {0}", p));
                throw new RunError(RunError.Kinds.BadAnswer, Loc.F("分からない答え {0}: {1}", a, p));
            }
            var L = sides[SideId.Left];
            var R = sides[SideId.Right];
            SideId Newer() => (L.Files.GetValueOrDefault(p)?.MTime ?? 0) >= (R.Files.GetValueOrDefault(p)?.MTime ?? 0) ? SideId.Left : SideId.Right;
            switch (q, a)
            {
                case (Question.Conflict, "l"): DoCopy(SideId.Left, p); break;
                case (Question.Conflict, "r"): DoCopy(SideId.Right, p); break;
                case (Question.Conflict, "n"): DoCopy(Newer(), p); break;
                case (Question.Conflict, "b"): KeepBoth(p, Newer()); break;
                case (Question.Only, "c"): DoCopy(on!.Value, p); break;
                case (Question.Only, "d"): DoDelete(on!.Value, p); break;
                case (Question.Gone, "d"): DoDelete(on!.Value.Other(), p); break;
                case (Question.Gone, "r"): DoCopy(on!.Value.Other(), p); break;
                case (Question.Overwrite, "o"): DoCopy(Pair.MainSide.Other(), p); break;
                case (Question.Overwrite, "k"): Accept(p); break;
                case (Question.Overwrite, "b"): KeepBoth(p, Pair.MainSide.Other(), altToOther: false); break;
                default: throw new RunError(RunError.Kinds.BadAnswer, Loc.F("分からない答え {0}: {1}", a, p));
            }
        }
        finally
        {
            State.Undecided = und.Count == 0 && !hadUndecided ? null : und;
        }
    }

    // ---------------------------------------------------------------- ファイルを動かす

    /// <summary>記録に書く短い場所：「NAS の _Soroe_古い版/…」</summary>
    string WhereText(SideId side, string path)
    {
        var root = Pair.PathOf(side);
        if (Paths.IsInside(path, root)) return Loc.F("{0} の {1}", Pair.Label(side), path[(root.TrimEnd('/', '\\').Length + 1)..].Replace('\\', '/'));
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return path.Replace(home, "~");
    }

    /// <summary>見なおしたときから変わっていないか確かめる（変わっていたら触らない）。見なおしで無かったものは、今も無いこと</summary>
    void EnsureUnchanged(SideId side, string p)
    {
        var S = sides[side];
        if (!S.Files.TryGetValue(p, out var f))
        {
            if (File.Exists(S.Target(p)) || Directory.Exists(S.Target(p))) throw RunError.ChangedSince(p, Pair.Label(side));
            return;
        }
        FileStat st;
        try { st = FileStat.Get(S.FullPath(p)!); }
        catch { throw RunError.ChangedSince(p, Pair.Label(side)); }
        if (st.Size != f.Size || Math.Abs(st.MTime - f.MTime) > 0.01) throw RunError.ChangedSince(p, Pair.Label(side));
    }

    /// <summary>上書き・削除の前の版を退避する（その側の _Soroe_古い版、またはこの PC）</summary>
    string Backup(SideId side, string p)
    {
        var S = sides[side];
        var src = S.FullPath(p);
        if (src == null || !S.Files.TryGetValue(p, out var ent)) throw new RunError(RunError.Kinds.Missing, Loc.F("ファイルが見つかりません: {0}", p));
        if (Pair.Backup == "local")
        {
            var dst = Path.Combine(Store.Home, "backups", Pair.Name, stamp, Pair.Label(side), p.Replace('/', Path.DirectorySeparatorChar));
            Directory.CreateDirectory(Path.GetDirectoryName(dst)!);
            File.Copy(src, dst);
            var want = S.Sha(p);
            if (want == null || Hashing.Sha256(dst) != want) throw RunError.Mismatch(dst);
            File.Delete(src);
            NoteBackup(WhereText(side, Path.Combine(Store.Home, "backups", Pair.Name, stamp)));
            return dst;
        }
        var bdst = Paths.Full(Path.Combine(Pair.PathOf(side), BackupDirName, stamp), ent.Real);
        Directory.CreateDirectory(Path.GetDirectoryName(bdst)!);
        try { File.Move(src, bdst); }
        catch (Exception e) { throw new RunError(RunError.Kinds.Io, Loc.F("退避できませんでした: {0}（{1}）", p, e.Message)); }
        NoteBackup(Loc.F("{0} の {1}/{2}", Pair.Label(side), BackupDirName, stamp));
        return bdst;
    }

    void NoteBackup(string place)
    {
        done.BackedUp++;
        if (!done.BackupPlaces.Contains(place)) done.BackupPlaces.Add(place);
    }

    /// <summary>一時ファイルに書く → 中身を確かめる → 日時を付ける → 前の版を退避 → 入れ替える</summary>
    (string Target, string Digest) CopyFile(SideId from, string p, string? destName = null)
    {
        var to = from.Other();
        // ミラーの正には何も書かない（どんな答え・ルールでも）
        if (!Pair.CanWrite(to)) throw new RunError(RunError.Kinds.NotAllowed, Loc.F("{0} は正なので書きません: {1}", Pair.Label(to), p));
        var S = sides[from];
        var D = sides[to];
        var src = S.FullPath(p) ?? throw new RunError(RunError.Kinds.Missing, Loc.F("ファイルが見つかりません: {0}", p));
        // 元も行き先も、見なおしたときのままか（別名で残すときの行き先は、空いている名前を選んである）
        EnsureUnchanged(from, p);
        if (destName == null) EnsureUnchanged(to, p);
        var before = FileStat.Get(src);
        var target = destName != null ? Path.Combine(D.RealDir(Paths.Parent(p)), destName) : D.Target(p);
        var dir = Path.GetDirectoryName(target)!;
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".soroe-tmp-{Environment.ProcessId}-{Path.GetFileName(target)}");
        var placed = false;
        try
        {
            if (File.Exists(tmp)) File.Delete(tmp);
            var digest = Hashing.CopyHashing(src, tmp, d => Tell(Loc.T("コピー"), d, before.Size));
            var after = FileStat.Get(src);
            if (after.Size != before.Size || after.MTime != before.MTime) throw RunError.ChangedDuring(p);
            var srcTime = after.MTime;
            FileStat.SetMTime(tmp, srcTime);   // ファイルを閉じたあとで日時を付ける
            if (Hashing.Sha256(tmp, d => Tell(Loc.T("確かめ"), d, before.Size)) != digest) throw RunError.Mismatch(target);
            string? bk = null;
            var noBackup = destName == null && D.Files.ContainsKey(p) && Pair.KeepsNoBackup;
            if (destName == null && D.Files.ContainsKey(p) && !noBackup) bk = Backup(to, p);
            try { File.Move(tmp, target, overwrite: noBackup); }
            catch (Exception e) { throw new RunError(RunError.Kinds.Io, Loc.F("入れ替えられませんでした: {0}（{1}）", p, e.Message)); }
            placed = true;
            if (Math.Abs(FileStat.Get(target).MTime - srcTime) > Planner.MTimeSlack) FileStat.SetMTime(target, srcTime);
            Store.AppendLog(Pair.Name, "コピー", p, $"{Pair.Label(from)} → {Pair.Label(to)}"
                + (bk != null ? Loc.F("、前の版は {0}", WhereText(to, bk)) : "") + reason);
            done.Copy++;
            return (target, digest);
        }
        finally
        {
            if (!placed) try { File.Delete(tmp); } catch { }
        }
    }

    /// <summary>前回の状態として、左右それぞれのサイズ・日時・中身（分かっていれば）を覚える。
    /// 見なおしで調べた大きさ・日時を使う（コピーしたものは Refresh で書き直してある）</summary>
    void Remember(string p)
    {
        SideRecord Rec(SideId side)
        {
            var S = sides[side];
            if (S.Files.TryGetValue(p, out var f)) return new SideRecord { Size = f.Size, M = f.MTime, Sha = S.KnownSha(p) };
            var st = FileStat.Get(S.Target(p));
            return new SideRecord { Size = st.Size, M = st.MTime, Sha = S.KnownSha(p) };
        }
        State.Files[p] = new Recorded { Left = Rec(SideId.Left), Right = Rec(SideId.Right) };
    }

    void DoCopy(SideId from, string p)
    {
        var (target, digest) = CopyFile(from, p);
        sides[from.Other()].Refresh(p, target);
        sides[SideId.Left].SetSha(p, digest);
        sides[SideId.Right].SetSha(p, digest);
        Remember(p);
    }

    void DoDelete(SideId side, string p)
    {
        if (!Pair.CanDelete(side)) throw new RunError(RunError.Kinds.NotAllowed, Loc.F("{0} では消さない設定です: {1}", Pair.Label(side), p));
        EnsureUnchanged(side, p);
        if (Pair.KeepsNoBackup)
        {
            var full = sides[side].FullPath(p) ?? throw new RunError(RunError.Kinds.Missing, Loc.F("ファイルが見つかりません: {0}", p));
            File.Delete(full);
            sides[side].Drop(p);
            State.Files.Remove(p);
            Store.AppendLog(Pair.Name, "削除", p, Loc.F("{0} から（古い版は残さない設定）", Pair.Label(side)) + reason);
            done.Delete++;
            return;
        }
        var bk = Backup(side, p);
        sides[side].Drop(p);
        State.Files.Remove(p);
        Store.AppendLog(Pair.Name, "削除", p, Loc.F("{0} から、古い版は {1}", Pair.Label(side), WhereText(side, bk)) + reason);
        done.Delete++;
    }

    /// <summary>勝った方を元の名前に、負けた方は「名前 (PC 2026-11-18).拡張子」で両側に残す</summary>
    void KeepBoth(string p, SideId winner, bool altToOther = true)
    {
        var loser = winner.Other();
        var LS = sides[loser];
        var src = LS.FullPath(p);
        if (src == null || !LS.Files.TryGetValue(p, out var ent)) throw new RunError(RunError.Kinds.Missing, Loc.F("ファイルが見つかりません: {0}", p));
        EnsureUnchanged(loser, p);
        EnsureUnchanged(winner, p);
        var (stem, ext) = SplitExt(Paths.Name(p));
        var day = Time.Text(FileStat.FromUnix(ent.MTime).ToLocalTime(), "yyyy-MM-dd");
        var dir = Paths.Parent(p);
        // 同じ日に同じファイルで 2 回「両方残す」と名前がぶつかるので、両側で空いている名前になるまで番号を足す
        string alt = "", altP = "", altFull = "";
        for (var n = 1; n <= 999; n++)
        {
            alt = $"{stem} ({Pair.Label(loser)} {day}{(n == 1 ? "" : $" {n}")}){ext}";
            altP = Paths.Join(dir, alt);
            altFull = Path.Combine(Path.GetDirectoryName(src)!, alt);
            if (!File.Exists(altFull) && !File.Exists(sides[winner].Target(altP))
                && !LS.Files.ContainsKey(altP) && !sides[winner].Files.ContainsKey(altP)) break;
            if (n == 999) throw new RunError(RunError.Kinds.Exists, Loc.F("同じ名前が既にあります: {0}", altFull));
        }
        try { File.Move(src, altFull, overwrite: false); }
        catch (Exception e) { throw new RunError(RunError.Kinds.Io, Loc.F("名前を変えられませんでした: {0}（{1}）", p, e.Message)); }
        LS.Drop(p);
        LS.Refresh(altP, altFull);
        Store.AppendLog(Pair.Name, "別名で残す", p, Loc.F("{0} の版を {1}", Pair.Label(loser), alt) + reason);
        DoCopy(winner, p);                      // 勝った方を相手へ
        if (altToOther) DoCopy(loser, altP);    // 別名の版も相手へ（足すだけのときは正の側だけに残す）
        done.Keep++;
    }

    void Accept(string p)
    {
        Remember(p);
        done.Record++;
    }

    /// <summary>「a.tar.gz」→（"a.tar", ".gz"）、「.bashrc」→（".bashrc", ""）。Python の os.path.splitext と同じ</summary>
    internal static (string Stem, string Ext) SplitExt(string name)
    {
        var lead = 0;
        while (lead < name.Length && name[lead] == '.') lead++;
        var dot = name.LastIndexOf('.');
        if (dot <= lead) return (name, "");
        return (name[..dot], name[dot..]);
    }
}
