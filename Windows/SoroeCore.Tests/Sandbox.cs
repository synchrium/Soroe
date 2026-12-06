//
//  Sandbox.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  毎回、一時フォルダーに client（PC 役）と server（NAS 役）を作る（Mac のテストと同じ）
//

using System.Text;
using Soroe.Core;

namespace Soroe.Tests;

public sealed class Sandbox : IDisposable
{
    public string Root { get; }
    public string Mac { get; }
    public string Nas { get; }
    public string Home => Path.Combine(Root, "home");
    public Store Store => new(Home);

    public Sandbox()
    {
        Root = Path.Combine(Path.GetTempPath(), "soroe-core-" + Guid.NewGuid());
        Mac = Path.Combine(Root, "client");
        Nas = Path.Combine(Root, "server");
        Directory.CreateDirectory(Mac);
        Directory.CreateDirectory(Nas);
    }

    public void Dispose()
    {
        try
        {
            if (!OperatingSystem.IsWindows())
                foreach (var d in Directory.EnumerateDirectories(Root, "*", SearchOption.AllDirectories))
                    try { File.SetUnixFileMode(d, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute); } catch { }
            Directory.Delete(Root, true);
        }
        catch { }
    }

    public static string F(string baseDir, string rel) => Paths.Full(baseDir, rel);

    public void Put(string baseDir, string rel, string text, double age = 0)
    {
        var p = F(baseDir, rel);
        Directory.CreateDirectory(Path.GetDirectoryName(p)!);
        File.WriteAllText(p, text, new UTF8Encoding(false));
        File.SetLastWriteTimeUtc(p, DateTime.UtcNow.AddSeconds(-age));
    }

    public void SetTime(string baseDir, string rel, DateTime utc) => File.SetLastWriteTimeUtc(F(baseDir, rel), utc);

    public string? Read(string baseDir, string rel) => File.Exists(F(baseDir, rel)) ? File.ReadAllText(F(baseDir, rel)) : null;

    public bool Exists(string baseDir, string rel) => File.Exists(F(baseDir, rel)) || Directory.Exists(F(baseDir, rel));

    public void Remove(string baseDir, string rel) => File.Delete(F(baseDir, rel));

    public Pair Pair(PairKind kind = PairKind.Both, SideId main = SideId.Right) =>
        new() { Name = "t", Left = Mac, Right = Nas, Kind = kind, Main = main, Names = ["Mac", "NAS"] };

    /// <summary>今の両側を「そろえた」状態として記録する</summary>
    public SyncState RecordAll(Pair pair)
    {
        var L = new SideScan(pair, SideId.Left).Scan();
        var R = new SideScan(pair, SideId.Right).Scan();
        var s = new SyncState { SyncedAt = "2026-11-18T00:00:00" };
        foreach (var (p, l) in L.Files)
        {
            if (!R.Files.TryGetValue(p, out var r)) continue;
            s.Files[p] = new Recorded
            {
                Left = new SideRecord { Size = l.Size, M = l.MTime, Sha = L.Sha(p) },
                Right = new SideRecord { Size = r.Size, M = r.MTime, Sha = R.Sha(p) },
            };
        }
        return s;
    }

    /// <summary>古い版の置き場所の中のファイル（日時のフォルダーは問わない）</summary>
    public List<string> Backups(string baseDir)
    {
        var dir = Path.Combine(baseDir, Runner.BackupDirName);
        if (!Directory.Exists(dir)) return [];
        return Directory.EnumerateFiles(dir, "*", SearchOption.AllDirectories)
            .Where(f => !f.EndsWith(".DS_Store"))
            .Select(f => string.Join('/', Path.GetRelativePath(dir, f).Replace('\\', '/').Split('/').Skip(1)))
            .ToList();
    }

    public Plan Plan(Pair pair) => new Planner(pair).MakePlan(Store.State(pair.Name), Store.RulesOf(pair.Name));

    /// <summary>一覧を作って、答えを付けてそろえる。終わったあとの記録を返す</summary>
    public (SyncState State, RunSummary Sum) Sync(Pair pair, Dictionary<string, string>? answers = null)
    {
        var state = Store.State(pair.Name);
        var plan = new Planner(pair).MakePlan(state, Store.RulesOf(pair.Name));
        var sum = new Runner(pair, plan, state, answers, Store).Run();
        return (Store.State(pair.Name), sum);
    }

    public static Dictionary<string, FileAction> Actions(Plan plan) => plan.Items.ToDictionary(i => i.Path, i => i.Action);
}
