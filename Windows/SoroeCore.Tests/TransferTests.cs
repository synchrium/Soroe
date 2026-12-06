//
//  TransferTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  設定の書き出し・読み込み：組とルールが入る・記録は入らない・今の組を上書きしない・場所を直せる
//

using Soroe.Core;
using Xunit;

namespace Soroe.Tests;

public class TransferTests
{
    [Fact]
    public void 書き出して別の場所に読み込める()
    {
        using var s = new Sandbox();
        s.Put(s.Mac, "Work/a.dat", "A", age: 100);
        s.Put(s.Nas, "Work/a.dat", "A", age: 100);
        var p = s.Pair();
        p.Exclude = ["cache"];
        s.Store.AddPair(p);
        s.Sync(p);
        s.Store.SaveRules("t", [new Rule { Folder = "Work", Q = Question.Conflict, A = "n" }]);
        var json = s.Store.Export();
        Assert.DoesNotContain("synced_at", json);   // 前回の記録は入れない
        Assert.Contains("\"cache\"", json);

        // 別の PC（別の置き場所）に読み込む。同じ名前の組が先にあっても上書きしない
        using var other = new Sandbox();
        var mine = other.Pair();
        other.Store.AddPair(mine);
        var got = other.Store.Import(Transfer.Parse(json));
        var x = Assert.Single(got);
        Assert.Equal(("t (2)", true, true, 1), (x.Name, x.Renamed, x.Found, x.Rules));
        Assert.Equal(["t", "t (2)"], other.Store.Pairs().Select(q => q.Name));
        Assert.Equal(other.Mac, other.Store.Pairs()[0].Left);                 // 前からの組はそのまま
        Assert.Equal("n", Assert.Single(other.Store.RulesOf("t (2)")).A);
        Assert.True(other.Store.State("t (2)").IsFirst);                       // 記録は持ってこない
        Assert.Contains(other.Store.Log("t (2)"), l => l.What == "組を読み込んだ");
    }

    [Fact]
    public void 読み込んだ組の場所を直せる()
    {
        using var s = new Sandbox();
        var f = new SettingsFile { Kind = "settings" };
        f.Pairs["Documents"] = new Pair { Left = "/Users/someone/Documents", Right = "/Volumes/NAS/Documents", Kind = PairKind.Fav, Names = ["Mac", "NAS"] };
        var got = Assert.Single(s.Store.Import(f));
        Assert.False(got.Found);
        var p = s.Store.Pairs()[0].Copy();
        p.Left = s.Mac;
        p.Right = s.Nas;
        p.Names = ["PC", "NAS"];
        s.Store.UpdatePair("Documents", p);                                       // まだそろえていないので変えられる
        Assert.Equal(Paths.Standardize(s.Nas), s.Store.Pairs()[0].Right);
        Assert.Contains(s.Store.Log("Documents"), l => l.What == "組を変えた" && l.Detail.Contains("の場所"));
    }

    [Fact]
    public void Soroeの設定でないファイルは読まない()
    {
        Assert.Throws<RunError>(() => Transfer.Parse("{\"hello\": 1}"));
        Assert.Throws<RunError>(() => Transfer.Parse("これは JSON ではない"));
    }
}
