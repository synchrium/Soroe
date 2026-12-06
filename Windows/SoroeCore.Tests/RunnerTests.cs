//
//  RunnerTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  Mac の RunnerTests.swift と同じ場面で、本当にファイルを動かして確かめる
//

using System.Text;
using Soroe.Core;
using Xunit;
using static Soroe.Tests.Sandbox;

namespace Soroe.Tests;

public class RunnerBothTests
{
    static Dictionary<string, string> A(params (string, string)[] x) => x.ToDictionary(t => t.Item1, t => t.Item2);

    [Fact]
    public void 初回に片方だけのものをコピーすると次はそろっている()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "only.txt", "M");
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        var (state, sum) = s.Sync(s.Pair(), A(("only.txt", "c")));
        Assert.Equal("M", s.Read(s.Nas, "only.txt"));
        Assert.True(sum.Copy == 1 && sum.Record == 1 && sum.Errors.Count == 0);
        Assert.Equal((2, 2), (sum.Counts[SideId.Left], sum.Counts[SideId.Right]));   // そろえたあとの数
        Assert.True(state.Files.Count == 2 && state.SyncedAt != null);
        Assert.Empty(s.Plan(s.Pair()).Items);
    }

    [Fact]
    public void 初回に飛ばしたものは覚えて次も聞く()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        s.Put(s.Nas, "only.txt", "N");
        var (state, _) = s.Sync(s.Pair(), A(("only.txt", "s")));
        Assert.Equal(["only.txt"], state.Undecided!);
        Assert.False(s.Exists(s.Mac, "only.txt"));
        Assert.Equal(FileAction.Ask(Question.Only, SideId.Right), Actions(s.Plan(s.Pair()))["only.txt"]);
        // 答えが無いときも飛ばしたのと同じ（勝手にコピーしない）
        s.Sync(s.Pair());
        Assert.False(s.Exists(s.Mac, "only.txt"));
        var (after, _) = s.Sync(s.Pair(), A(("only.txt", "c")));
        Assert.Equal("N", s.Read(s.Mac, "only.txt"));
        Assert.Empty(after.Undecided!);
    }

    [Fact]
    public void 片方で変わったら相手へ流れて前の版は退避()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "dir/a.txt", "A", age: 100);
        s.Put(s.Nas, "dir/a.txt", "A", age: 100);
        s.Sync(s.Pair());
        s.Put(s.Mac, "dir/a.txt", "A2");
        var (_, sum) = s.Sync(s.Pair());
        Assert.Equal("A2", s.Read(s.Nas, "dir/a.txt"));
        Assert.Equal(["dir/a.txt"], s.Backups(s.Nas));
        Assert.Equal(1, sum.Copy);
        // 日時も元と同じにしてある → 次はそろっている
        Assert.Empty(s.Plan(s.Pair()).Items);
        // 一時ファイルは残らない
        Assert.DoesNotContain(Directory.EnumerateFiles(Path.Combine(s.Nas, "dir")), f => Path.GetFileName(f).StartsWith(".soroe-tmp-"));
    }

    [Fact]
    public void 衝突で両方残すと両側に新しい方と別名の版()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 1000);
        s.Put(s.Nas, "a.txt", "A", age: 1000);
        s.Sync(s.Pair());
        s.Put(s.Mac, "a.txt", "from mac", age: 10);
        s.Put(s.Nas, "a.txt", "from nas", age: 500);
        var (_, sum) = s.Sync(s.Pair(), A(("a.txt", "b")));
        Assert.True(sum.Keep == 1 && sum.Errors.Count == 0);
        foreach (var side in new[] { s.Mac, s.Nas })
        {
            Assert.Equal("from mac", s.Read(side, "a.txt"));
            var alt = Assert.Single(Directory.EnumerateFiles(side).Select(Path.GetFileName), n => n!.StartsWith("a (NAS "));
            Assert.Equal("from nas", s.Read(side, alt!));
        }
        Assert.Empty(s.Plan(s.Pair()).Items);
    }

    [Fact]
    public void 消えたものは飛ばせば残り消すなら古い版へ()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        s.Sync(s.Pair());
        s.Remove(s.Mac, "a.txt");
        s.Sync(s.Pair(), A(("a.txt", "s")));
        Assert.True(s.Exists(s.Nas, "a.txt"));
        var (state, sum) = s.Sync(s.Pair(), A(("a.txt", "d")));
        Assert.False(s.Exists(s.Nas, "a.txt"));
        Assert.Equal(["a.txt"], s.Backups(s.Nas));
        Assert.True(sum.Delete == 1 && !state.Files.ContainsKey("a.txt"));
    }

    [Fact]
    public void 消えたものを戻す()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        s.Sync(s.Pair());
        s.Remove(s.Nas, "a.txt");
        s.Sync(s.Pair(), A(("a.txt", "r")));
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
    }

    [Fact]
    public void 消さない側は消す答えを出さず渡されても消さない()
    {
        using var s = new Sandbox();
        var pair = s.Pair();
        pair.AllowDelete = [SideId.Left];
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        s.Sync(pair);
        s.Remove(s.Mac, "a.txt");
        Assert.DoesNotContain(pair.Answers(Question.Gone, SideId.Left), x => x.Key == "d");
        var (_, sum) = s.Sync(pair, A(("a.txt", "d")));
        Assert.True(s.Exists(s.Nas, "a.txt"));
        Assert.Single(sum.Errors);
    }

    [Fact]
    public void 古い版を自分のPCに置くとNASに隠しフォルダーを作らない()
    {
        using var s = new Sandbox();
        var pair = s.Pair();
        pair.Backup = "local";
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        s.Sync(pair);
        s.Put(s.Mac, "a.txt", "A2");
        s.Sync(pair);
        Assert.Equal("A2", s.Read(s.Nas, "a.txt"));
        Assert.False(s.Exists(s.Nas, Runner.BackupDirName));
        var saved = Directory.EnumerateFiles(Path.Combine(s.Home, "backups", "t"), "*", SearchOption.AllDirectories)
            .Select(f => f.Replace('\\', '/'));
        Assert.Contains(saved, f => f.EndsWith("NAS/a.txt"));
    }

    [Fact]
    public void ルールで決まったものは聞かずにそろえて履歴に残す()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "Work/x.dat", "1", age: 1000);
        s.Put(s.Nas, "Work/x.dat", "1", age: 1000);
        s.Sync(s.Pair());
        s.Put(s.Mac, "Work/x.dat", "mac", age: 10);
        s.Put(s.Nas, "Work/x.dat", "nas", age: 500);
        var it = s.Plan(s.Pair()).Items[0];
        Assert.Equal(["Work", ""], Rules.FoldersFor(it.Path));
        s.Store.AddRule(s.Pair(), it, "n", "Work");
        var plan = s.Plan(s.Pair());
        Assert.True(plan.ByRule.Count() == 1 && !plan.Asks.Any());
        s.Sync(s.Pair());
        Assert.Equal("mac", s.Read(s.Nas, "Work/x.dat"));
        var log = s.Store.Log("t").Select(l => l.What).ToList();
        Assert.Contains("ルールを作った", log);
        Assert.Contains("コピー", log);
        Assert.Contains("同期が終わった", log);
        Assert.Contains("ルール「Work」で自動", s.Store.Log("t").First(l => l.What == "コピー").Detail);
    }

    [Fact]
    public void 消す上書きが多いときは強く確かめる()
    {
        using var s = new Sandbox();
        for (var i = 0; i < 20; i++)
        {
            s.Put(s.Mac, $"f{i}.txt", $"{i}");
            s.Put(s.Nas, $"f{i}.txt", $"{i}");
        }
        s.Sync(s.Pair());
        for (var i = 0; i < 12; i++) s.Remove(s.Mac, $"f{i}.txt");
        var state = s.Store.State("t");
        var plan = s.Plan(s.Pair());
        var answers = Enumerable.Range(0, 12).ToDictionary(i => $"f{i}.txt", _ => "d");
        var rv = new Runner(s.Pair(), plan, state, answers, s.Store).Review();
        Assert.True(rv.Risky == 12 && rv.IsMass);
        // 飛ばすなら何も消さないので強く確かめなくてよい
        var skip = new Runner(s.Pair(), plan, state, null, s.Store).Review();
        Assert.True(skip.Risky == 0 && !skip.IsMass && skip.Count == 0);
    }

    [Fact]
    public void 衝突でNASの方を使うのも上書きに数える()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 1000);
        s.Put(s.Nas, "a.txt", "A", age: 1000);
        s.Sync(s.Pair());
        s.Put(s.Mac, "a.txt", "mac");
        s.Put(s.Nas, "a.txt", "nas");
        var plan = s.Plan(s.Pair());
        var state = s.Store.State("t");
        foreach (var a in new[] { "l", "r", "n" })
            Assert.Equal(1, new Runner(s.Pair(), plan, state, A(("a.txt", a)), s.Store).Review().Risky);
        Assert.Equal(0, new Runner(s.Pair(), plan, state, A(("a.txt", "b")), s.Store).Review().Risky);
    }

    [Fact]
    public void NFDのフォルダーには同じフォルダーへ入れる()
    {
        using var s = new Sandbox();
        var dir = "自動保存";
        s.Put(s.Mac, dir.Normalize(NormalizationForm.FormC) + "/a.txt", "A");
        s.Put(s.Nas, dir.Normalize(NormalizationForm.FormD) + "/a.txt", "A");
        s.Sync(s.Pair());
        s.Put(s.Mac, dir.Normalize(NormalizationForm.FormC) + "/b.txt", "B");
        s.Sync(s.Pair());
        Assert.Single(Directory.EnumerateFileSystemEntries(s.Nas));
        Assert.Empty(s.Plan(s.Pair()).Items);
    }

    [Fact]
    public void NASが外れていたら何もしない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        var state = s.Store.State("t");
        var plan = s.Plan(s.Pair());
        Directory.Delete(s.Nas, true);
        Assert.Throws<PlanStop>(() => new Runner(s.Pair(), plan, state, null, s.Store).Run());
        Assert.False(File.Exists(Path.Combine(s.Home, "state", "t.json")));
    }
}

public class RunnerFavAddTests
{
    [Fact]
    public void 足すだけで両方残すと別名は正の側だけ()
    {
        using var s = new Sandbox();
        var pair = s.Pair(PairKind.Add, SideId.Right);
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        s.Sync(pair);
        s.Put(s.Mac, "a.txt", "A2");
        s.Put(s.Mac, "new.txt", "N");
        var (_, sum) = s.Sync(pair, new() { ["a.txt"] = "b" });
        Assert.Empty(sum.Errors);
        Assert.Equal("A2", s.Read(s.Nas, "a.txt"));
        Assert.Equal("N", s.Read(s.Nas, "new.txt"));
        Assert.Contains(Directory.EnumerateFiles(s.Nas), f => Path.GetFileName(f).StartsWith("a (NAS "));
        Assert.DoesNotContain(Directory.EnumerateFiles(s.Mac), f => Path.GetFileName(f).StartsWith("a ("));
    }

    [Fact]
    public void お気に入りから外しても正は消さない()
    {
        using var s = new Sandbox();
        var pair = s.Pair(PairKind.Fav, SideId.Right);
        s.Put(s.Mac, "a.csv", "a");
        s.Put(s.Nas, "a.csv", "a");
        s.Put(s.Nas, "b.csv", "b");
        s.Sync(pair);
        Assert.False(s.Exists(s.Mac, "b.csv"));
        s.Remove(s.Mac, "a.csv");
        var (state, _) = s.Sync(pair);
        Assert.True(s.Exists(s.Nas, "a.csv") && !state.Files.ContainsKey("a.csv"));
    }
}

public class KeepBothTwiceTests
{
    [Fact]
    public void 同じ日に2回両方残しても名前がぶつからない()
    {
        using var s = new Sandbox();
        var day = FileStat.FromUnix(1_763_500_000);
        void Both(string m, string n, double dm, double dn)
        {
            s.Put(s.Mac, "a.dat", m);
            s.Put(s.Nas, "a.dat", n);
            s.SetTime(s.Mac, "a.dat", day.AddSeconds(dm));
            s.SetTime(s.Nas, "a.dat", day.AddSeconds(dn));
        }
        Both("A", "A", -100, -100);
        s.Sync(s.Pair());
        Both("mac1", "nas1", 10, 20);
        var (_, first) = s.Sync(s.Pair(), new() { ["a.dat"] = "b" });
        Both("mac2", "nas2", 30, 40);
        var (_, second) = s.Sync(s.Pair(), new() { ["a.dat"] = "b" });
        Assert.Empty(first.Errors);
        Assert.Empty(second.Errors);
        foreach (var side in new[] { s.Mac, s.Nas })
        {
            var alts = Directory.EnumerateFiles(side).Select(Path.GetFileName).Where(n => n!.StartsWith("a (Mac ")).ToList();
            Assert.Equal(2, alts.Count);
            Assert.Contains(alts, n => n!.EndsWith(" 2).dat"));
            Assert.Equal("nas2", s.Read(side, "a.dat"));
        }
        Assert.Empty(s.Plan(s.Pair()).Items);
    }
}

public class PairTests
{
    [Fact]
    public void 組を作って同じ形で保存し外せる()
    {
        using var s = new Sandbox();
        var p = PairStore.Make("t", s.Mac, s.Nas, PairKind.Both);
        Assert.Equal(["左", "右"], p.Names);   // どちらも本体のディスク
        Assert.Equal([SideId.Left, SideId.Right], p.AllowDelete);
        s.Store.AddPair(p);
        Assert.Equal(["t"], s.Store.Pairs().Select(x => x.Name));
        Assert.Throws<RunError>(() => s.Store.AddPair(p));   // 同じ名前は作らない
        s.Put(s.Mac, "a.txt", "A");
        s.Sync(s.Store.Pairs()[0], new() { ["a.txt"] = "c" });
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
        s.Store.RemovePair("t");
        Assert.Empty(s.Store.Pairs());
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));   // 中身には触らない
        Assert.False(File.Exists(Path.Combine(s.Home, "state", "t.json")));
        Assert.Contains(s.Store.Log("t"), l => l.What == "組を作った");
    }

    [Fact]
    public void ネットワーク上の側は最初から消さない()
    {
        if (OperatingSystem.IsWindows())
        {
            var p = PairStore.Make("Documents", @"C:\Users\x\Documents", @"\\NAS\share\Library\Documents", PairKind.Both);
            Assert.Equal(["PC", "NAS"], p.Names);
            Assert.Equal([SideId.Left], p.AllowDelete);
            Assert.Equal(@"\\NAS\share", p.Mount(SideId.Right));
            Assert.Null(p.Mount(SideId.Left));
        }
        else
        {
            var p = PairStore.Make("Documents", "/Users/x/Documents", "/Volumes/NAS/Library/Documents", PairKind.Both);
            Assert.Equal(["Mac", "NAS"], p.Names);
            Assert.Equal([SideId.Left], p.AllowDelete);
            Assert.Equal("/Volumes/NAS", p.Mount(SideId.Right));
            Assert.Null(p.Mount(SideId.Left));
        }
    }

    [Fact]
    public void 片方がもう片方の中にある組は作れない()
    {
        var r = Path.GetPathRoot(Path.GetTempPath())!;
        string P(string x) => Path.Combine(r, x);
        Assert.NotEmpty(Paths.PairProblems("a", P("x/A"), P("x/A/B"), []));
        Assert.NotEmpty(Paths.PairProblems("a", P("x/A/B"), P("x/A"), []));
        Assert.NotEmpty(Paths.PairProblems("a", P("x/A"), P("x/A"), []));
        Assert.Empty(Paths.PairProblems("a", P("x/A"), P("x/AB"), []));   // 名前の途中は別のフォルダー
        Assert.NotEmpty(Paths.PairProblems("", P("x/A"), P("y"), []));
        Assert.NotEmpty(Paths.PairProblems("a", P("x/A"), P("y"), ["a"]));
        Assert.NotEmpty(Paths.PairProblems("a:b", P("x/A"), P("y"), []));   // Windows のファイル名に使えない文字
    }
}
