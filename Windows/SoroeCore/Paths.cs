//
//  Paths.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  場所の決まり。中ではいつも「/」区切りの相対パス（Mac・CLI と同じ記録の鍵）で持ち、
//  ファイルに触るときだけ、その OS の区切りにする。
//  Windows：\\server\share・ネットワークドライブ（Z:）・USB は「外の場所」＝初めから消さない
//

using System.Text;
using System.Text.RegularExpressions;

namespace Soroe.Core;

public static class Paths
{
    /// <summary>NFC にそろえる（NAS では濁点が分かれた NFD の名前があるため）</summary>
    public static string Nfc(string s) => s.Normalize(NormalizationForm.FormC);

    /// <summary>この OS で、名前の大文字・小文字を区別しないか（Windows・Mac はしない）</summary>
    public static readonly StringComparison PathCompare =
        OperatingSystem.IsWindows() || OperatingSystem.IsMacOS() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;

    /// <summary>「/」区切りの相対パスを、root の下の本当の場所にする</summary>
    public static string Full(string root, string rel) =>
        rel.Length == 0 ? root : Path.Combine(root, rel.Replace('/', Path.DirectorySeparatorChar));

    /// <summary>相対パスの親（"a/b/c.txt" → "a/b"、"c.txt" → ""）</summary>
    public static string Parent(string rel)
    {
        var i = rel.LastIndexOf('/');
        return i < 0 ? "" : rel[..i];
    }

    /// <summary>相対パスの最後の名前</summary>
    public static string Name(string rel)
    {
        var i = rel.LastIndexOf('/');
        return i < 0 ? rel : rel[(i + 1)..];
    }

    public static string Join(string dir, string name) => dir.Length == 0 ? name : dir + "/" + name;

    /// <summary>場所をそろえる（絶対パスに、最後の区切りを取る。ドライブの一番上「C:\」はそのまま）</summary>
    public static string Standardize(string path)
    {
        if (path.Length == 0) return path;
        var p = Path.GetFullPath(path);
        var root = Path.GetPathRoot(p) ?? "";
        return p.Length > root.Length ? p.TrimEnd('/', '\\') : p;
    }

    /// <summary>a が b の中（b 自身は含まない）</summary>
    public static bool IsInside(string a, string b)
    {
        var bb = b.TrimEnd('/', '\\');
        return a.Length > bb.Length + 1 && a.StartsWith(bb, PathCompare) && (a[bb.Length] == '/' || a[bb.Length] == '\\');
    }

    // ---------------------------------------------------------------- fnmatch（Python・Mac と同じ）

    static readonly Dictionary<string, Regex> globCache = new();

    /// <summary>* ? [abc] を使える（* は / もまたぐ。Python の fnmatch・Mac の fnmatch(…, 0) と同じ）</summary>
    public static bool Glob(string pattern, string text)
    {
        Regex? re;
        lock (globCache)
        {
            if (!globCache.TryGetValue(pattern, out re))
            {
                var sb = new StringBuilder("^");
                for (var i = 0; i < pattern.Length; i++)
                {
                    var c = pattern[i];
                    if (c == '*') sb.Append(".*");
                    else if (c == '?') sb.Append('.');
                    else if (c == '[')
                    {
                        var j = pattern.IndexOf(']', i + 2 <= pattern.Length ? i + 2 : i + 1);
                        if (j < 0) { sb.Append(@"\["); continue; }
                        var body = pattern[(i + 1)..j];
                        if (body.StartsWith('!')) body = "^" + body[1..];
                        sb.Append('[').Append(body.Replace(@"\", @"\\")).Append(']');
                        i = j;
                    }
                    else sb.Append(Regex.Escape(c.ToString()));
                }
                sb.Append('$');
                re = new Regex(sb.ToString(), RegexOptions.Singleline | RegexOptions.CultureInvariant);
                globCache[pattern] = re;
            }
        }
        return re.IsMatch(text);
    }

    // ---------------------------------------------------------------- 外の場所・マウント

    static bool IsUnc(string p) => p.StartsWith(@"\\") || p.StartsWith("//");

    /// <summary>外付け・ネットワークの場所か（そこでは最初から消さない）</summary>
    public static bool IsNetworkPath(string path)
    {
        if (path.Length == 0) return false;
        if (OperatingSystem.IsWindows())
        {
            if (IsUnc(path)) return true;
            try
            {
                var root = Path.GetPathRoot(Path.GetFullPath(path));
                if (string.IsNullOrEmpty(root)) return false;
                var t = new DriveInfo(root).DriveType;
                return t is DriveType.Network or DriveType.Removable;
            }
            catch { return false; }
        }
        var s = Standardize(path);
        return new[] { "/Volumes/", "/mnt/", "/media/", "//" }.Any(s.StartsWith);
    }

    /// <summary>path が乗っている外付け・ネットワークのマウント（/Volumes/NAS・\\server\share・Z:\ など）。本体のディスクなら null。
    /// /Volumes・/media・/mnt の下と \\server\share は、つながっていなくても名前で分かる</summary>
    public static string? FindMount(string path)
    {
        if (path.Length == 0) return null;
        if (OperatingSystem.IsWindows())
        {
            if (IsUnc(path))
            {
                var parts = path.Replace('/', '\\').TrimStart('\\').Split('\\', StringSplitOptions.RemoveEmptyEntries);
                return parts.Length >= 2 ? $@"\\{parts[0]}\{parts[1]}" : null;
            }
            return IsNetworkPath(path) ? Path.GetPathRoot(Path.GetFullPath(path)) : null;
        }
        var p = Standardize(path);
        var ps = p.Split('/', StringSplitOptions.RemoveEmptyEntries);
        if (ps.Length >= 2 && ps[0] is "Volumes" or "media" or "mnt") return $"/{ps[0]}/{ps[1]}";
        while (!IsMountPoint(p))
        {
            var parent = Path.GetDirectoryName(p);
            if (string.IsNullOrEmpty(parent) || parent == p) return null;
            p = parent;
        }
        return p is "/" or "/System/Volumes/Data" ? null : p;
    }

    /// <summary>そこがマウントされているか（つながっているか）</summary>
    public static bool IsMountPoint(string path)
    {
        try
        {
            if (OperatingSystem.IsWindows())
            {
                if (IsUnc(path)) return Directory.Exists(path);
                var root = Path.GetPathRoot(path);
                return !string.IsNullOrEmpty(root) && new DriveInfo(root).IsReady && Directory.Exists(path);
            }
            var p = path.TrimEnd('/');
            if (p.Length == 0) p = "/";
            return DriveInfo.GetDrives().Any(d => d.Name.TrimEnd('/') == p || (p == "/" && d.Name == "/"));
        }
        catch { return false; }
    }

    /// <summary>表示名の初め：外付け・ネットワークなら NAS、ほかは PC（Mac では Mac）。両方同じなら 左・右</summary>
    public static List<string> DefaultNames(string left, string right)
    {
        var here = OperatingSystem.IsWindows() ? "PC" : "Mac";
        string Nm(string p) => IsNetworkPath(p) && !p.StartsWith("/mnt/") ? "NAS" : here;
        var a = Nm(left);
        var b = Nm(right);
        return a == b ? [Loc.T("左"), Loc.T("右")] : [a, b];
    }

    /// <summary>組を作る前の確かめ（だめな理由。問題なければ空）</summary>
    public static List<string> PairProblems(string name, string left, string right, IEnumerable<string> existing)
    {
        var o = new List<string>();
        var n = name.Trim();
        if (n.Length == 0) o.Add(Loc.T("名前を入れてください"));
        if (n.Contains('/') || n.Contains('\\') || n.StartsWith('.') || n.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0
            || n.IndexOfAny(['<', '>', ':', '"', '|', '?', '*']) >= 0)
            o.Add(Loc.T("名前に「/ \\ : * ? \" < > |」は使えません（先頭の「.」も）"));
        if (existing.Contains(n)) o.Add(Loc.F("「{0}」という組は既にあります", n));
        if (left.Length == 0 || right.Length == 0) o.Add(Loc.T("左右のフォルダーを選んでください"));
        if (left.Length > 0 && right.Length > 0)
        {
            var l = Standardize(left);
            var r = Standardize(right);
            if (string.Equals(l, r, PathCompare)) o.Add(Loc.T("左右が同じフォルダーです"));
            // 片方がもう片方の中にあると、そろえるたびに自分の中へコピーが増えていく
            else if (IsInside(l, r) || IsInside(r, l)) o.Add(Loc.T("片方のフォルダーが、もう片方の中にあります。別々の場所を選んでください"));
        }
        return o;
    }
}
