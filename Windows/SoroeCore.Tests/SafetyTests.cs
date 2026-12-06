//
//  SafetyTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  安全装置のテスト（Mac の SafetyTests.swift と同じ）：見なおしたあとに変わったものには触らない・止める・
//  同時にそろえない・組の設定を変える・古い版・読めないフォルダー・大文字小文字だけ違う名前
//

using Soroe.Core;
using Xunit;

namespace Soroe.Tests;

public class SafetyTests
{
    /// <summary>一覧を作ってから、そろえる前に何かする</summary>
    static RunSummary SyncAfter(Sandbox s, Pair pair, Dictionary<string, string>? answers, Action between)
    {
        var state = s.Store.State(pair.Name);
        var plan = new Planner(pair).MakePlan(state, s.Store.RulesOf(pair.Name));
        between();
        return new Runner(pair, plan, state, answers, s.Store).Run();
    }

    [Fact]
    public void 見なおしたあとに相手で変わったものは上書きしない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        s.Sync(s.Pair());
        s.Put(s.Mac, "a.txt", "Mac の新しい版", age: 50);
        var sum = SyncAfter(s, s.Pair(), null, () => s.Put(s.Nas, "a.txt", "NAS でも書いた"));
        Assert.Equal("NAS でも書いた", s.Read(s.Nas, "a.txt"));
        Assert.Equal(0, sum.Copy);
        Assert.Contains("見なおしたあとに NAS で変わった", sum.Errors[0].Message);
        // 次の見なおしでは、両方で変わった（聞く）になる
        Assert.Equal(["a.txt"], s.Plan(s.Pair()).Asks.Select(i => i.Path));
    }

    [Fact]
    public void 見なおしたあとに相手にできたものは上書きしない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "keep.txt", "K", age: 100);
        s.Put(s.Nas, "keep.txt", "K", age: 100);
        s.Sync(s.Pair());
        s.Put(s.Mac, "new.txt", "Mac");
        var sum = SyncAfter(s, s.Pair(), null, () => s.Put(s.Nas, "new.txt", "NAS で先に作った"));
        Assert.Equal("NAS で先に作った", s.Read(s.Nas, "new.txt"));
        Assert.Single(sum.Errors);
    }

    [Fact]
    public void 見なおしたあとに変わったものは消さない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        s.Sync(s.Pair());
        s.Remove(s.Mac, "a.txt");   // Mac で消えた → NAS でも消す？
        var sum = SyncAfter(s, s.Pair(), new() { ["a.txt"] = "d" }, () => s.Put(s.Nas, "a.txt", "NAS で書き直した"));
        Assert.Equal("NAS で書き直した", s.Read(s.Nas, "a.txt"));
        Assert.Equal(0, sum.Delete);
        Assert.Empty(s.Backups(s.Nas));
    }

    [Fact]
    public void 止めると残りはそのままで記録はそこまで()
    {
        using var s = new Sandbox();
        for (var i = 0; i < 5; i++) s.Put(s.Mac, $"f{i}.txt", $"{i}");
        s.Put(s.Mac, "x.txt", "X", age: 100);
        s.Put(s.Nas, "x.txt", "X", age: 100);
        s.Sync(s.Pair(), Enumerable.Range(0, 5).ToDictionary(i => $"f{i}.txt", _ => "s"));
        var state = s.Store.State("t");
        var plan = new Planner(s.Pair()).MakePlan(state, []);
        var r = new Runner(s.Pair(), plan, state, Enumerable.Range(0, 5).ToDictionary(i => $"f{i}.txt", _ => "c"), s.Store);
        var flag = new StopFlag();
        r.StopFlag = flag;
        r.Progress = p => { if (p.Done == 2 && p.Step == "") flag.Stop(); };
        var sum = r.Run();
        Assert.NotNull(sum.Stopped);
        Assert.Equal(2, sum.Copy);
        Assert.Equal(2, Enumerable.Range(0, 5).Count(i => s.Exists(s.Nas, $"f{i}.txt")));
    }

    [Fact]
    public void 同じ組を同時にそろえない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        using (s.Store.LockPair("t"))
        {
            var e = Assert.Throws<PlanStop>(() => s.Sync(s.Pair(), new() { ["a.txt"] = "c" }));
            Assert.Equal(PlanStop.Kinds.Busy, e.Kind);
        }
        s.Sync(s.Pair(), new() { ["a.txt"] = "c" });
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
    }

    [Fact]
    public void 見なおしを止める()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        var flag = new StopFlag();
        flag.Stop();
        var e = Assert.Throws<PlanStop>(() => new Planner(s.Pair()).MakePlan(new SyncState(), [], stop: flag));
        Assert.Equal(PlanStop.Kinds.Cancelled, e.Kind);
    }

    [Fact]
    public void シンボリックリンクはたどらず外したフォルダーの中は見ない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Mac, "dir/b.txt", "BB");
        s.Put(s.Mac, "ディレクトリ/が.txt", "濁点");
        s.Put(s.Mac, "skip/c.txt", "C");
        try { Directory.CreateSymbolicLink(Path.Combine(s.Mac, "link"), Path.Combine(s.Mac, "dir")); }
        catch (Exception) when (OperatingSystem.IsWindows()) { /* 開発者モードでないと作れない */ }
        var p = s.Pair();
        p.Exclude = ["skip"];
        var scan = new SideScan(p, SideId.Left).Scan();
        Assert.Equal(new[] { "a.txt", "dir/b.txt", Paths.Nfc("ディレクトリ/が.txt") }.Order(StringComparer.Ordinal),
            scan.Files.Keys.Order(StringComparer.Ordinal));
        Assert.Equal(2L, scan.Files["dir/b.txt"].Size);
    }

    [Fact]
    public void ミラーで閉じておくアプリを足すと履歴にはそれだけが出る()
    {
        using var s = new Sandbox();
        // 作ったときの「消してよい側」は両方（ミラーでは使わない値）。画面で保存すると相手側だけに整う
        var old = s.Pair(PairKind.Mirror, SideId.Left);
        s.Store.AddPair(old);
        Assert.Contains(s.Store.Log("t"), l => l.Detail.Contains("消してよい側 NAS") && !l.Detail.Contains("Mac・NAS"));
        var p = old.Copy();
        p.AllowDelete = [SideId.Right];
        p.CloseApps = ["betterbird"];
        s.Store.UpdatePair(old.Name, p);
        var last = s.Store.Log("t").Last(l => l.What == "組を変えた");
        Assert.Equal("閉じておくアプリを足した betterbird", last.Detail);
        Assert.Equal(["betterbird"], s.Store.Pairs().Single().CloseApps!);
    }

    [Fact]
    public void 組の設定を変えると名前と一緒に記録とルールと履歴も付け替える()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        s.Put(s.Mac, "cache/x.tmp", "X");
        var old = s.Pair();
        s.Store.AddPair(old);
        s.Sync(old, new() { ["cache/x.tmp"] = "s" });
        var p = old.Copy();
        p.Name = "新しい名前";
        p.Exclude = ["cache"];
        s.Store.UpdatePair(old.Name, p);
        Assert.Equal(["新しい名前"], s.Store.Pairs().Select(x => x.Name));
        Assert.True(s.Store.State("新しい名前").Files.ContainsKey("a.txt"));
        Assert.Contains(s.Store.Log("新しい名前"), l => l.What == "組を変えた" && l.Detail.Contains("外すものを足した cache"));
        // 外したものは聞かれなくなる
        Assert.Empty(s.Plan(p).Asks);
        // 一度そろえた組は、左右の場所は変えられない
        var moved = p.Copy();
        moved.Right = Path.Combine(s.Root, "elsewhere");
        Assert.Throws<RunError>(() => s.Store.UpdatePair("新しい名前", moved));
    }
}

public class BackupTests
{
    [Fact]
    public void 古い版の一覧と片付け()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        s.Sync(s.Pair());
        s.Put(s.Mac, "a.txt", "A2");
        s.Sync(s.Pair());
        var list = s.Store.List(s.Pair());
        var b = Assert.Single(list);
        Assert.Equal((SideId.Right, 1), (b.Side, b.Files));
        Assert.Equal(["a.txt"], b.Sample);
        s.Store.Remove(s.Pair(), b, useTrash: false);   // テストでは本物のごみ箱を使わない
        Assert.Empty(s.Store.List(s.Pair()));
        Assert.Equal("A2", s.Read(s.Nas, "a.txt"));   // 本物は無事
        Assert.Contains(s.Store.Log("t"), l => l.What == "古い版を片付けた");
        // 古い版の置き場所でないところは消さない
        var fake = b with { Path = s.Nas };
        Assert.Throws<RunError>(() => s.Store.Remove(s.Pair(), fake, useTrash: false));
        Assert.True(s.Exists(s.Nas, "a.txt"));
    }
}

public class UnreadableTests
{
    [Fact]
    public void 読めないフォルダーの中は消えたと見ない()
    {
        if (OperatingSystem.IsWindows()) return;   // Windows では権限の付け方が違う（画面ができたら Windows で確かめる）
        using var s = new Sandbox();
        s.Put(s.Mac, "ok/a.txt", "A", age: 100);
        s.Put(s.Nas, "ok/a.txt", "A", age: 100);
        s.Put(s.Mac, "locked/b.txt", "B", age: 100);
        s.Put(s.Nas, "locked/b.txt", "B", age: 100);
        s.Sync(s.Pair());
        var locked = Path.Combine(s.Nas, "locked");
        File.SetUnixFileMode(locked, UnixFileMode.None);
        try
        {
            s.Put(s.Mac, "ok/a.txt", "A2");
            var plan = s.Plan(s.Pair());
            Assert.Equal(["locked"], plan.Unreadable[SideId.Right]);
            Assert.Equal(1, plan.Skipped);
            Assert.Empty(plan.Asks);                                         //「locked/b.txt が NAS で消えた」と聞かない
            Assert.Equal(["ok/a.txt"], plan.Copies.Select(i => i.Path));     // ほかは今までどおり
            var (state, _) = s.Sync(s.Pair());
            Assert.True(state.Files.ContainsKey("locked/b.txt"));            // そろえても記録は残る
        }
        finally
        {
            File.SetUnixFileMode(locked, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        }
    }
}

public class CaseClashTests
{
    [Fact]
    public void 大文字小文字だけが違う名前は何もしないで知らせる()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "ok.txt", "O", age: 100);
        s.Put(s.Nas, "ok.txt", "O", age: 100);
        s.Sync(s.Pair());
        s.Put(s.Mac, "dir/Note.dat", "Mac の版");
        s.Put(s.Nas, "DIR/note.dat", "NAS の版");
        var plan = s.Plan(s.Pair());
        Assert.Single(plan.CaseClash);
        Assert.All(plan.Items, i => Assert.False(i.Path.ToLowerInvariant().StartsWith("dir/")));
        s.Sync(s.Pair());
        Assert.Equal("NAS の版", s.Read(s.Nas, "DIR/note.dat"));
        Assert.Equal("Mac の版", s.Read(s.Mac, "dir/Note.dat"));
    }
}
