//
//  Store.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  組・前回の記録・ルール・履歴を読み書きする。形は Mac・CLI と同じ。
//  置き場所：Windows は %LOCALAPPDATA%\Soroe、Mac は ~/Library/Application Support/Soroe（SOROE_HOME で変えられる）
//

using System.Text;
using System.Text.Json;

namespace Soroe.Core;

public sealed class Store
{
    public string Home { get; }

    public Store(string? home = null)
    {
        if (home != null) Home = home;
        else if (Environment.GetEnvironmentVariable("SOROE_HOME") is { Length: > 0 } env) Home = env;
        else if (OperatingSystem.IsWindows())
            Home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Soroe");
        else
            Home = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Library", "Application Support", "Soroe");
    }

    /// <summary>「state/仕事.json」のような相対の場所 → 本当の場所</summary>
    public string Url(string rel) => Paths.Full(Home, rel);

    internal T? Load<T>(string rel) where T : class
    {
        var u = Url(rel);
        if (!File.Exists(u)) return null;
        using var s = File.OpenRead(u);
        return JsonSerializer.Deserialize<T>(s, Json.Options);
    }

    /// <summary>一時ファイルに書いてから入れ替える（途中で落ちても前の版が残る）</summary>
    internal void Save<T>(T value, string rel)
    {
        var u = Url(rel);
        Directory.CreateDirectory(Path.GetDirectoryName(u)!);
        var tmp = u + ".tmp";
        File.WriteAllBytes(tmp, JsonSerializer.SerializeToUtf8Bytes(value, Json.Options));
        File.Move(tmp, u, overwrite: true);
    }

    internal Dictionary<string, Pair> PairDict() => Load<Dictionary<string, Pair>>("pairs.json") ?? new();

    /// <summary>組の一覧（名前の順）</summary>
    public List<Pair> Pairs() =>
        PairDict().Select(kv => { var p = kv.Value; p.Name = kv.Key; return p; })
            .OrderBy(p => p.Name, StringComparer.CurrentCultureIgnoreCase).ToList();

    public SyncState State(string name)
    {
        var s = Load<SyncState>($"state/{name}.json") ?? new SyncState();
        // 鍵は大文字・小文字を区別して持つ（Windows でも記録の鍵は Mac と同じ）
        if (s.Files.Comparer != StringComparer.Ordinal) s.Files = new(s.Files, StringComparer.Ordinal);
        return s;
    }

    public List<Rule> RulesOf(string name) => Load<List<Rule>>($"rules/{name}.json") ?? [];

    public void SaveState(string name, SyncState state) => Save(state, $"state/{name}.json");

    public void SaveRules(string name, List<Rule> rules) => Save(rules, $"rules/{name}.json");

    // ---------------------------------------------------------------- 鍵

    /// <summary>組ごとの鍵（そろえている間だけ持つ）。ほかで持っていたら止める</summary>
    public PairLock LockPair(string name)
    {
        var u = Url($"locks/{name}.lock");
        Directory.CreateDirectory(Path.GetDirectoryName(u)!);
        try
        {
            return new PairLock(new FileStream(u, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None));
        }
        catch (IOException)
        {
            throw PlanStop.Busy(name);
        }
    }

    // ---------------------------------------------------------------- 履歴

    static readonly object logGate = new();

    /// <summary>履歴に 1 行足す（時刻・PC・何をした・どれ・くわしく）。Mac・CLI と同じ形（タブ区切り・UTF-8）</summary>
    public void AppendLog(string name, string what, string path = "", string detail = "")
    {
        try
        {
            var u = Url($"logs/{name}.log");
            Directory.CreateDirectory(Path.GetDirectoryName(u)!);
            var line = $"{Time.Text(DateTime.Now, "yyyy-MM-dd HH:mm:ss")}\t{Environment.MachineName}\t{what}\t{path}\t{detail}\n";
            lock (logGate) File.AppendAllText(u, line, new UTF8Encoding(false));
        }
        catch { /* 履歴が書けなくても、そろえることは続ける */ }
    }

    /// <summary>履歴（logs/&lt;組&gt;.log）の新しい方から limit 件</summary>
    public List<LogLine> Log(string name, int limit = 50)
    {
        var u = Url($"logs/{name}.log");
        if (!File.Exists(u)) return [];
        string[] lines;
        try { lines = File.ReadAllLines(u, Encoding.UTF8); } catch { return []; }
        return lines.Where(l => l.Length > 0).TakeLast(limit).Select(LogLine.Parse).OfType<LogLine>().Reverse().ToList();
    }
}

/// <summary>組の鍵。Dispose で放す（プロセスが落ちたら OS が放す）</summary>
public sealed class PairLock(FileStream fs) : IDisposable
{
    FileStream? fs = fs;

    public void Dispose()
    {
        fs?.Dispose();
        fs = null;
    }
}

/// <summary>履歴の 1 行（時刻・PC・何をした・どれ・くわしく）</summary>
public sealed record LogLine(string Time, string Host, string What, string Path, string Detail)
{
    public static LogLine? Parse(string tsv)
    {
        var f = tsv.TrimEnd('\r').Split('\t');
        return f.Length >= 5 ? new LogLine(f[0], f[1], f[2], f[3], string.Join('\t', f[4..])) : null;
    }
}

public static class Time
{
    /// <summary>時刻を決まった形の文字にする（この PC の時間帯で）</summary>
    public static string Text(DateTime d, string format) =>
        d.ToString(format, System.Globalization.CultureInfo.InvariantCulture);
}
