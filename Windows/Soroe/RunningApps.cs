//
//  RunningApps.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/12/02
//
//  Copyright (C) 2026  synchrium
//
//  「そろえる前に閉じておくアプリ」：起動しているかを調べる・選ぶための一覧・フォルダーからのおすすめ
//

using System.Diagnostics;
using System.IO;

namespace Soroe;

public static class RunningApps
{
    /// <summary>names のうち、いま起動しているもの（タスクトレイに隠れているだけのものも）</summary>
    public static List<string> Running(IEnumerable<string>? names)
    {
        if (names == null) return [];
        var running = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var p in Process.GetProcesses())
        {
            try { running.Add(p.ProcessName); }
            catch { /* 終わりかけのプロセス */ }
            finally { p.Dispose(); }
        }
        return names.Where(n => running.Contains(Normalize(n))).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
    }

    /// <summary>
    /// 人に見せる名前（betterbird → Betterbird）。起動しているプログラムに書き込まれた製品名を使い、読めなければ頭を大文字に
    /// </summary>
    public static string DisplayName(string name)
    {
        var n = Normalize(name);
        foreach (var p in Process.GetProcessesByName(n))
        {
            try
            {
                var info = p.MainModule?.FileVersionInfo;
                var product = info?.ProductName?.Trim();
                if (!string.IsNullOrEmpty(product) && product.Length <= 40) return product;
                var desc = info?.FileDescription?.Trim();
                if (!string.IsNullOrEmpty(desc) && desc.Length <= 40) return desc;
            }
            catch
            {
                // 場所を読めないプロセス
            }
            finally { p.Dispose(); }
        }
        return n.Length == 0 ? n : char.ToUpperInvariant(n[0]) + n[1..];
    }

    /// <summary>選ぶための一覧：この PC のユーザーが起動しているアプリ（Windows の部品は除く）。名前の順</summary>
    public static List<string> UserApps()
    {
        var session = Process.GetCurrentProcess().SessionId;
        var windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        var self = Process.GetCurrentProcess().ProcessName;
        var names = new SortedSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var p in Process.GetProcesses())
        {
            try
            {
                if (p.SessionId != session || p.ProcessName.Equals(self, StringComparison.OrdinalIgnoreCase)) continue;
                var path = p.MainModule?.FileName;
                if (string.IsNullOrEmpty(path) || path.StartsWith(windows, StringComparison.OrdinalIgnoreCase)) continue;
                names.Add(p.ProcessName);
            }
            catch
            {
                // 管理者のプロセスなどは場所を読めないので出さない
            }
            finally { p.Dispose(); }
        }
        return [.. names];
    }

    /// <summary>「Betterbird.exe」→「Betterbird」（打ったときに .exe を付けても効くように）</summary>
    public static string Normalize(string name)
    {
        var n = name.Trim();
        return n.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? n[..^4] : n;
    }

    /// <summary>
    /// フォルダーからのおすすめ（よく知られた場所だけ）。開いたまま写すと壊れやすいアプリのデータ。
    /// 起動しているものがあればそれを、なければ候補を全部
    /// </summary>
    public static List<string> Suggest(params string[] folders)
    {
        var found = new List<string>();
        foreach (var f in folders.Where(x => x.Length > 0))
        {
            var parts = f.Replace('/', '\\').Split('\\', StringSplitOptions.RemoveEmptyEntries);
            bool Has(string s) => parts.Any(x => x.Equals(s, StringComparison.OrdinalIgnoreCase));
            if (Has("Thunderbird") || Has("Betterbird") || File.Exists(Path.Combine(f, "profiles.ini")))
                found.AddRange(["betterbird", "thunderbird"]);
            if (Has("Firefox")) found.Add("firefox");
            if (Has("OneNote")) found.Add("onenote");
            if (Has("Outlook")) found.Add("outlook");
        }
        var unique = found.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        var running = Running(unique);
        return running.Count > 0 ? running : unique;
    }
}
