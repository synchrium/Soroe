//
//  LogExport.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  名前を伏せて履歴を書き出す（会社などから、困ったことの「形」だけを持ち帰るため）。
//  ファイル・フォルダー・サーバー・共有・ユーザーの名前は「ファイル12.xlsx」「フォルダー3」のような仮の名前にする。
//  残すのは、時刻・何をした・拡張子・エラーの理由・数だけ。同じ名前はいつも同じ仮の名前になるので、流れは追える
//

using System.Text;
using System.Text.RegularExpressions;

namespace Soroe.Core;

public sealed class NameMasker
{
    readonly Dictionary<string, string> map = new(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, int> counters = [];
    Regex? pattern;

    /// <summary>伏せない言葉（Soroe が自分で書くもの）</summary>
    static readonly HashSet<string> keep = new(StringComparer.OrdinalIgnoreCase)
    {
        Runner.BackupDirName, "PC", "NAS", "Mac", "左", "右", "Left", "Right", "backups", "Users", "home", "Volumes", "mnt",
    };

    static string Kind(string name, bool isFile) => isFile ? Loc.T("ファイル") : Loc.T("フォルダー");

    /// <summary>名前を 1 つ覚える（ファイルなら拡張子は残す）</summary>
    public void Add(string name, bool isFile, string? kind = null)
    {
        name = name.Trim();
        if (name.Length == 0 || keep.Contains(name) || map.ContainsKey(name)) return;
        if (Regex.IsMatch(name, @"^\d{4}-\d{2}-\d{2}_\d{6}$")) return;   // 古い版の日時のフォルダー
        if (Regex.IsMatch(name, @"^[A-Za-z]:$")) return;                 // ドライブ文字
        var k = kind ?? Kind(name, isFile);
        counters[k] = counters.GetValueOrDefault(k) + 1;
        var ext = isFile ? Path.GetExtension(name) : "";
        if (ext.Length > 8 || ext.Contains(' ')) ext = "";
        map[name] = $"{k}{counters[k]}{ext}";
        // 拡張子を取った名前も（「両方残す」の別名「議事録 (NAS 2026-11-25).docx」に出てくる）
        if (ext.Length > 0 && name.Length > ext.Length && !map.ContainsKey(name[..^ext.Length]) && !keep.Contains(name[..^ext.Length]))
            map[name[..^ext.Length]] = $"{k}{counters[k]}";
        pattern = null;
    }

    /// <summary>「a/b/c.txt」のような相対パスの名前を全部覚える（最後はファイル）</summary>
    public void AddPath(string rel, bool lastIsFile = true)
    {
        var parts = rel.Split(['/', '\\'], StringSplitOptions.RemoveEmptyEntries);
        for (var i = 0; i < parts.Length; i++) Add(parts[i], lastIsFile && i == parts.Length - 1);
    }

    /// <summary>組の場所（C:\Users\名前\…・\\サーバー\共有\…）の名前を覚える</summary>
    public void AddRoot(string root)
    {
        var p = root.Replace('/', '\\');
        if (p.StartsWith(@"\\"))
        {
            var parts = p.TrimStart('\\').Split('\\', StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length > 0) Add(parts[0], false, Loc.T("サーバー"));
            if (parts.Length > 1) Add(parts[1], false, Loc.T("共有"));
            foreach (var x in parts.Skip(2)) Add(x, false);
        }
        else
        {
            var parts = p.Split('\\', StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length >= 2 && parts[0] == "Volumes")   // Mac の /Volumes/<共有>（Mac 版と同じ）
            {
                Add(parts[1], false, Loc.T("共有"));
                foreach (var x in parts.Skip(2)) Add(x, false);
            }
            else foreach (var x in parts) Add(x, false);
        }
    }

    /// <summary>覚えた名前を仮の名前にする（名前の区切りで、長いものから）</summary>
    public string Mask(string text)
    {
        if (map.Count == 0 || text.Length == 0) return text;
        pattern ??= new Regex(
            @"(?<=^|[/\\\s（(「『、,:：→⇄=])(" + string.Join("|", map.Keys.OrderByDescending(k => k.Length).Select(Regex.Escape)) + @")(?=$|[/\\\s（(）)」』、,.:：→⇄ ])",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        return pattern.Replace(text, m => map.TryGetValue(m.Value, out var v) ? v : m.Value);
    }
}

public static class LogExport
{
    /// <summary>名前を伏せた履歴（と、あれば落ちたときの記録）を文字にする</summary>
    public static string Masked(Pair pair, IReadOnlyList<LogLine> lines, string? crashLog = null, string appVersion = "")
    {
        var m = new NameMasker();
        m.Add(pair.Name, false, Loc.T("組"));
        m.AddRoot(pair.Left);
        m.AddRoot(pair.Right);
        foreach (var n in pair.Names) if (!new[] { "PC", "NAS", "Mac", "左", "右", Loc.T("左"), Loc.T("右") }.Contains(n)) m.Add(n, false, Loc.T("側"));
        m.Add(Environment.MachineName, false, Loc.T("PC名"));
        m.Add(Environment.UserName, false, Loc.T("ユーザー"));
        foreach (var l in lines)
        {
            m.Add(l.Host, false, Loc.T("PC名"));
            if (l.Path.Length > 0 && l.Path != "全体" && l.Path != Loc.T("全体")) m.AddPath(l.Path, l.What is not ("ルールを作った" or "ルールを消した"));
        }
        foreach (var x in pair.Exclude ?? []) if (!x.Contains('*') && !x.Contains('?')) m.AddPath(x, false);

        var sb = new StringBuilder();
        sb.AppendLine(Loc.T("Soroe の履歴（名前を伏せたもの）"));
        sb.AppendLine(Loc.F("書き出した日時: {0:yyyy-MM-dd HH:mm}　Soroe {1}　{2}", DateTime.Now, appVersion, Environment.OSVersion.VersionString));
        sb.AppendLine(Loc.T("ファイル・フォルダー・サーバー・共有・ユーザー・PC の名前は、仮の名前（ファイル12.xlsx など）にしてあります。同じ名前はいつも同じ仮の名前です。"));
        sb.AppendLine();
        sb.AppendLine(Loc.F("組: {0}（{1}）", m.Mask(pair.Name), pair.Kind.Label()));
        sb.AppendLine($"  {pair.Label(SideId.Left)}: {m.Mask(pair.Left)}");
        sb.AppendLine($"  {pair.Label(SideId.Right)}: {m.Mask(pair.Right)}");
        sb.AppendLine(Loc.F("  消してよい側: {0}", (pair.AllowDelete.Count == 0 ? Loc.T("なし") : string.Join(Loc.T("・"), pair.AllowDelete.Select(pair.Label))))
            + Loc.F("　古い版の置き場所: {0}", (pair.Backup == "local" ? Loc.T("この PC") : Loc.T("それぞれの側")))
            + Loc.F("　外すもの: {0} 個", (pair.Exclude?.Count ?? 0)));
        sb.AppendLine();
        sb.AppendLine(Loc.F("履歴（古い順、{0} 行）", lines.Count));
        foreach (var l in lines.Reverse())
            sb.AppendLine(string.Join("\t", l.Time, m.Mask(l.Host), Loc.T(l.What), m.Mask(l.Path), m.Mask(l.Detail)));
        if (!string.IsNullOrWhiteSpace(crashLog))
        {
            sb.AppendLine();
            sb.AppendLine(Loc.T("落ちたときの記録（crash.log）"));
            sb.AppendLine(m.Mask(crashLog));
        }
        return sb.ToString();
    }
}
