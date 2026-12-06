//
//  PlannerTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  Mac の PlannerTests.swift と同じ場面で、同じ判断になるかを確かめる
//

using System.Text;
using Soroe.Core;
using Xunit;
using static Soroe.Tests.Sandbox;

namespace Soroe.Tests;

public class BothTests
{
    [Fact]
    public void 初回で中身が同じなら記録だけ()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        var plan = new Planner(s.Pair()).MakePlan(new SyncState(), []);
        Assert.True(plan.IsFirst);
        Assert.Equal(FileAction.Record, Actions(plan)["a.txt"]);
    }

    [Fact]
    public void 初回で片方にだけあるものは聞く()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "only.txt", "M");
        var plan = new Planner(s.Pair()).MakePlan(new SyncState(), []);
        Assert.Equal(FileAction.Ask(Question.Only, SideId.Left), Actions(plan)["only.txt"]);
    }

    [Fact]
    public void 初回に飛ばしたものは次も聞く()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        s.Put(s.Nas, "only.txt", "N");
        var state = s.RecordAll(s.Pair());
        state.Undecided = ["only.txt"];
        var plan = new Planner(s.Pair()).MakePlan(state, []);
        Assert.Equal(FileAction.Ask(Question.Only, SideId.Right), Actions(plan)["only.txt"]);
    }

    [Fact]
    public void 片方で変わった増えたは相手へ()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        var state = s.RecordAll(s.Pair());
        s.Put(s.Mac, "a.txt", "A2");
        s.Put(s.Nas, "new.txt", "N");
        var a = Actions(new Planner(s.Pair()).MakePlan(state, []));
        Assert.Equal(FileAction.Copy(SideId.Left), a["a.txt"]);
        Assert.Equal(FileAction.Copy(SideId.Right), a["new.txt"]);
    }

    [Fact]
    public void 両方で変わったら衝突()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        var state = s.RecordAll(s.Pair());
        s.Put(s.Mac, "a.txt", "from mac");
        s.Put(s.Nas, "a.txt", "from nas");
        Assert.Equal(FileAction.Ask(Question.Conflict, null), Actions(new Planner(s.Pair()).MakePlan(state, []))["a.txt"]);
    }

    [Fact]
    public void 片方で消えたら聞く()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "A");
        var state = s.RecordAll(s.Pair());
        s.Remove(s.Mac, "a.txt");
        Assert.Equal(FileAction.Ask(Question.Gone, SideId.Left), Actions(new Planner(s.Pair()).MakePlan(state, []))["a.txt"]);
    }

    [Fact]
    public void 日時だけずれても変わったとは見ない()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        var state = s.RecordAll(s.Pair());
        s.SetTime(s.Nas, "a.txt", DateTime.UtcNow.AddHours(1));
        var plan = new Planner(s.Pair()).MakePlan(state, []);
        Assert.Equal(FileAction.Record, Actions(plan)["a.txt"]);
        Assert.Empty(plan.Copies);
    }

    [Fact]
    public void NFDの名前は同じファイル()
    {
        using var s = new Sandbox();
        var name = "自動保存.txt";
        s.Put(s.Mac, name.Normalize(NormalizationForm.FormC), "X");
        s.Put(s.Nas, name.Normalize(NormalizationForm.FormD), "X");
        var plan = new Planner(s.Pair()).MakePlan(new SyncState(), []);
        Assert.Single(plan.Items);
        Assert.Equal(FileAction.Record, plan.Items[0].Action);
    }

    [Fact]
    public void NASが見つからなければ止める()
    {
        using var s = new Sandbox();
        Directory.Delete(s.Nas, true);
        Assert.Throws<PlanStop>(() => new Planner(s.Pair()).MakePlan(new SyncState(), []));
    }

    [Fact]
    public void 前回10個以上あった側が空っぽなら止める()
    {
        using var s = new Sandbox();
        for (var i = 0; i < 12; i++)
        {
            s.Put(s.Mac, $"f{i}.txt", $"{i}");
            s.Put(s.Nas, $"f{i}.txt", $"{i}");
        }
        var state = s.RecordAll(s.Pair());
        Directory.Delete(s.Nas, true);
        Directory.CreateDirectory(s.Nas);
        Assert.Throws<PlanStop>(() => new Planner(s.Pair()).MakePlan(state, []));
    }

    [Fact]
    public void 近いフォルダーのルールが勝つ()
    {
        Rule R(string f, Question q, string a) => new() { Folder = f, Q = q, A = a };
        var rules = new[] { R("", Question.Conflict, "s"), R("Reports", Question.Conflict, "n"),
            R("Reports/PSP", Question.Conflict, "b"), R("Reports", Question.Gone, "r") };
        Assert.Equal("b", Rules.Match(rules, "Reports/PSP/x/State", Question.Conflict)?.A);
        Assert.Equal("n", Rules.Match(rules, "Reports/NES/x/State", Question.Conflict)?.A);
        Assert.Equal("s", Rules.Match(rules, "BIOS/a.bin", Question.Conflict)?.A);
        Assert.Null(Rules.Match(rules, "Reportsx/a", Question.Gone));   // 名前の途中は別のフォルダー
    }
}

public class FavAddTests
{
    [Fact]
    public void お気に入りは正にだけあるものを流さず外しても正は消さない()
    {
        using var s = new Sandbox();
        s.Put(s.Nas, "lib/a.csv", "a");
        s.Put(s.Nas, "lib/b.csv", "b");
        s.Put(s.Mac, "lib/a.csv", "a");
        var pair = s.Pair(PairKind.Fav, SideId.Right);
        var state = s.RecordAll(pair);
        Assert.False(Actions(new Planner(pair).MakePlan(state, [])).ContainsKey("lib/b.csv"));
        s.Remove(s.Mac, "lib/a.csv");
        Assert.Equal(FileAction.Forget, Actions(new Planner(pair).MakePlan(state, []))["lib/a.csv"]);
    }

    [Fact]
    public void 足すだけは増えたものを足し上書きは聞く()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Nas, "a.txt", "A", age: 100);
        var pair = s.Pair(PairKind.Add, SideId.Right);
        var state = s.RecordAll(pair);
        s.Put(s.Mac, "new.txt", "N");
        s.Put(s.Mac, "a.txt", "A2");
        var a = Actions(new Planner(pair).MakePlan(state, []));
        Assert.Equal(FileAction.Copy(SideId.Left), a["new.txt"]);
        Assert.Equal(FileAction.Ask(Question.Overwrite, null), a["a.txt"]);
    }
}

public class FormatTests
{
    [Fact]
    public void Macと同じ形の記録を読み書きできる()
    {
        // Mac（Swift）・CLI（Python）が書いた形
        const string pairs = """
        {
          "Documents" : {
            "allow_delete" : [ "left" ],
            "backup" : "side",
            "exclude" : [ "Cores", "PPSSPP/cache" ],
            "kind" : "fav",
            "left" : "/Users/x/Documents",
            "main" : "right",
            "mounts" : { "right" : "/Volumes/MacBookAir" },
            "names" : [ "Mac", "NAS" ],
            "right" : "/Volumes/MacBookAir/Documents"
          }
        }
        """;
        const string state = """
        { "files" : { "Reports/a.pkg/State" : { "left" : { "m" : 1763700000.25, "sha" : "ab", "size" : 10 },
                                                           "right" : { "m" : 1763700001.5, "size" : 10 } } },
          "synced_at" : "2026-11-21T13:34:31" }
        """;
        using var s = new Sandbox();
        Directory.CreateDirectory(Path.Combine(s.Home, "state"));
        File.WriteAllText(Path.Combine(s.Home, "pairs.json"), pairs);
        File.WriteAllText(Path.Combine(s.Home, "state", "Documents.json"), state);
        var p = Assert.Single(s.Store.Pairs());
        Assert.Equal(("Documents", PairKind.Fav, SideId.Right), (p.Name, p.Kind, p.MainSide));
        Assert.Equal([SideId.Left], p.AllowDelete);
        Assert.Equal("/Volumes/MacBookAir", p.Mount(SideId.Right));
        var st = s.Store.State("Documents");
        var r = st.Files["Reports/a.pkg/State"];
        Assert.Equal((10L, 1763700000.25, "ab"), (r.Left.Size, r.Left.M, r.Left.Sha));
        Assert.Null(r.Right.Sha);
        // 書いても同じ形（null は書かない・鍵の名前も同じ）
        s.Store.SaveState("Documents", st);
        var text = File.ReadAllText(Path.Combine(s.Home, "state", "Documents.json"));
        Assert.Contains("\"synced_at\"", text);
        Assert.DoesNotContain("null", text);
        Assert.Contains("Reports/a.pkg/State", text);   // 「/」をエスケープしない
    }

    [Fact]
    public void 拡張子の分け方はPythonと同じ()
    {
        Assert.Equal(("a.tar", ".gz"), Runner.SplitExt("a.tar.gz"));
        Assert.Equal((".bashrc", ""), Runner.SplitExt(".bashrc"));
        Assert.Equal(("State", ""), Runner.SplitExt("State"));
    }

    [Fact]
    public void ワイルドカードはfnmatchと同じ()
    {
        Assert.True(Paths.Glob("._*", "._a.txt"));
        Assert.True(Paths.Glob("*.ffs_tmp", "dir/x.ffs_tmp"));   // * は / もまたぐ
        Assert.True(Paths.Glob("PPSSPP/cache", "PPSSPP/cache"));
        Assert.False(Paths.Glob("Cores", "Cores2"));
        Assert.True(Paths.Glob("f?.txt", "f1.txt"));
        Assert.True(Paths.Glob("[ab].txt", "a.txt"));
        Assert.True(Paths.Glob("[!ab].txt", "c.txt"));
    }
}
