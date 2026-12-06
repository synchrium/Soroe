//
//  MirrorTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/29
//
//  Copyright (C) 2026  synchrium
//
//  ミラー（正の写し）のテスト。Mac の MirrorTests.swift と同じ場面。
//  正（ここでは左の Mac）は絶対に変えず、相手（NAS）を正に合わせる。聞かない
//

using Soroe.Core;
using Xunit;

namespace Soroe.Tests;

public class MirrorTests
{
    /// <summary>左（Mac）が正のミラー。AllowDelete は空でも、ミラーは相手でいつも消せる</summary>
    static Pair Mirror(Sandbox s, string backup = "side") =>
        new() { Name = "t", Left = s.Mac, Right = s.Nas, Kind = PairKind.Mirror, Main = SideId.Left, Names = ["Mac", "NAS"], AllowDelete = [], Backup = backup };

    [Fact]
    public void 初回から聞かずに正に合わせる()
    {
        using var s = new Sandbox();
        var pair = Mirror(s);
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Mac, "sub/b.txt", "B");
        s.Put(s.Nas, "a.txt", "old");
        s.Put(s.Nas, "extra.txt", "X");
        var plan = s.Plan(pair);
        Assert.Empty(plan.Asks);
        Assert.Equal(["extra.txt"], plan.Deletes.Select(i => i.Path));
        var (state, sum) = s.Sync(pair);
        Assert.Empty(sum.Errors);
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
        Assert.Equal("B", s.Read(s.Nas, "sub/b.txt"));
        Assert.False(s.Exists(s.Nas, "extra.txt"));
        Assert.Equal(["a.txt", "extra.txt"], s.Backups(s.Nas).OrderBy(x => x));
        Assert.Empty(s.Backups(s.Mac));
        Assert.Equal(2, state.Files.Count);
        Assert.Empty(s.Plan(pair).Items);
    }

    [Fact]
    public void 正は絶対に変えない()
    {
        using var s = new Sandbox();
        var pair = Mirror(s);
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Sync(pair);
        s.Put(s.Nas, "a.txt", "changed on NAS");
        s.Put(s.Nas, "new.txt", "N");
        var before = Directory.GetFileSystemEntries(s.Mac).Order().ToList();
        var (_, sum) = s.Sync(pair);
        Assert.Empty(sum.Errors);
        Assert.Equal("A", s.Read(s.Mac, "a.txt"));
        Assert.Equal(before, Directory.GetFileSystemEntries(s.Mac).Order().ToList());
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
        Assert.False(s.Exists(s.Nas, "new.txt"));
        s.Remove(s.Nas, "a.txt");
        s.Sync(pair);
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
    }

    [Fact]
    public void 正で変えた消したものは相手へ()
    {
        using var s = new Sandbox();
        var pair = Mirror(s);
        s.Put(s.Mac, "a.txt", "A", age: 100);
        s.Put(s.Mac, "b.txt", "B", age: 100);
        s.Sync(pair);
        s.Put(s.Mac, "a.txt", "A2");
        s.Remove(s.Mac, "b.txt");
        var (state, sum) = s.Sync(pair);
        Assert.True(sum.Copy == 1 && sum.Delete == 1 && sum.Errors.Count == 0);
        Assert.Equal("A2", s.Read(s.Nas, "a.txt"));
        Assert.False(s.Exists(s.Nas, "b.txt"));
        Assert.False(state.Files.ContainsKey("b.txt"));
    }

    [Fact]
    public void 古い版を残さない設定なら相手に古い版のフォルダーを作らない()
    {
        using var s = new Sandbox();
        var pair = Mirror(s, backup: "none");
        s.Put(s.Mac, "a.txt", "A");
        s.Put(s.Nas, "a.txt", "old");
        s.Put(s.Nas, "extra.txt", "X");
        var (_, sum) = s.Sync(pair);
        Assert.True(sum.Errors.Count == 0 && sum.BackedUp == 0);
        Assert.Equal("A", s.Read(s.Nas, "a.txt"));
        Assert.False(s.Exists(s.Nas, "extra.txt"));
        Assert.False(s.Exists(s.Nas, Runner.BackupDirName));
    }

    [Fact]
    public void 正が空っぽなら何もしない()
    {
        using var s = new Sandbox();
        var pair = Mirror(s);
        s.Put(s.Nas, "a.txt", "A");
        var e = Assert.Throws<PlanStop>(() => s.Plan(pair));
        Assert.Equal(PlanStop.Kinds.MirrorEmpty, e.Kind);
        Assert.True(s.Exists(s.Nas, "a.txt"));
    }

    [Fact]
    public void 正への書き込みは答えを渡されても断る()
    {
        using var s = new Sandbox();
        var pair = Mirror(s);
        s.Put(s.Nas, "a.txt", "A");
        s.Put(s.Mac, "b.txt", "B");
        var plan = s.Plan(pair);
        plan.Items.Add(new PlanItem("a.txt", FileAction.Copy(SideId.Right), "test"));
        var sum = new Runner(pair, plan, s.Store.State(pair.Name), null, s.Store).Run();
        Assert.False(s.Exists(s.Mac, "a.txt"));
        Assert.Contains(sum.Errors, x => x.Path == "a.txt");
        Assert.True(pair.CanDelete(SideId.Right) && !pair.CanDelete(SideId.Left) && !pair.CanWrite(SideId.Left));
    }

    [Fact]
    public void 消す数は確かめの数に入る()
    {
        using var s = new Sandbox();
        var pair = Mirror(s);
        s.Put(s.Mac, "keep.txt", "K");
        for (var i = 0; i < 5; i++) s.Put(s.Nas, $"x{i}.txt", "x");
        var plan = s.Plan(pair);
        var rv = new Runner(pair, plan, s.Store.State(pair.Name), null, s.Store).Review();
        Assert.True(rv.Risky == 5 && !rv.QuietOnly);
    }
}
