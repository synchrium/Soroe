//
//  OpenCopy.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/12/02
//
//  Copyright (C) 2026  synchrium
//
//  聞くことの版を開いて確かめる：本物ではなく、開くときに写しを一時フォルダーへ作り、読み取り専用にして開く。
//  本物には一切触らないので、開いても判断が変わらない（うっかり保存もできない）。比べるのは WinMerge があれば
//

using System.Diagnostics;
using System.IO;
using System.Windows;
using Microsoft.Win32;
using Soroe.Core;

namespace Soroe;

public static class OpenCopy
{
    /// <summary>写しの置き場所（%TEMP%\Soroe\open）。起動・終了のときに片付ける</summary>
    static string Base => Path.Combine(Path.GetTempPath(), "Soroe", "open");

    /// <summary>写しを全部片付ける（開いたままのものは消せないので、次の起動で）</summary>
    public static void Cleanup()
    {
        try
        {
            if (!Directory.Exists(Base)) return;
            foreach (var f in Directory.EnumerateFiles(Base, "*", SearchOption.AllDirectories))
            {
                try { File.SetAttributes(f, FileAttributes.Normal); } catch { }
            }
            foreach (var d in Directory.EnumerateDirectories(Base))
            {
                try { Directory.Delete(d, true); } catch { }
            }
        }
        catch
        {
            // 片付けられなくても困らない
        }
    }

    /// <summary>その側にこのファイルがあるか（右クリックの項目を出す・出さない）</summary>
    public static bool Has(Dictionary<SideId, SideScan>? sides, SideId side, string rel) =>
        sides != null && sides.TryGetValue(side, out var s) && s.Files.ContainsKey(rel);

    /// <summary>写しを作る。見なおしたあとに本物が変わっていたら changed</summary>
    static (string Path, bool Changed) Make(Pair pair, Dictionary<SideId, SideScan> sides, SideId side, string rel, string dir)
    {
        var scan = sides[side];
        var ent = scan.Files[rel];
        var full = scan.FullPath(rel)!;
        var now = FileStat.Get(full);
        var changed = now.Size != ent.Size || Math.Abs(now.MTime - ent.MTime) > 2;
        var label = string.Concat(pair.Label(side).Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c));
        var name = Path.GetFileNameWithoutExtension(rel) + Loc.F("（{0} の版）", label) + Path.GetExtension(rel);
        var dst = Path.Combine(dir, name);
        File.Copy(full, dst, true);
        File.SetAttributes(dst, File.GetAttributes(dst) | FileAttributes.ReadOnly);
        return (dst, changed);
    }

    static string NewDir()
    {
        var dir = Path.Combine(Base, DateTime.Now.ToString("yyyyMMdd-HHmmss-fff"));
        Directory.CreateDirectory(dir);
        return dir;
    }

    static void Changed(Window owner) =>
        Notice.Show(owner, Loc.T("見なおしたあとに、このファイルは変わっています。開いたのは今の中身です。決める前に、もう一度見なおしてください。"));

    /// <summary>その側の版の写しを、いつものアプリで開く</summary>
    public static void Open(Window owner, Pair pair, Dictionary<SideId, SideScan> sides, SideId side, string rel)
    {
        try
        {
            var (path, changed) = Make(pair, sides, side, rel, NewDir());
            Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
            if (changed) Changed(owner);
        }
        catch (Exception e)
        {
            Notice.Show(owner, Loc.F("開けませんでした：{0}", e.Message));
        }
    }

    /// <summary>WinMerge の場所（入っていなければ null）</summary>
    public static string? WinMerge()
    {
        foreach (var root in new[] { Registry.CurrentUser, Registry.LocalMachine })
        {
            try
            {
                using var k = root.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\WinMergeU.exe");
                if (k?.GetValue(null) is string p && File.Exists(p)) return p;
            }
            catch { }
        }
        foreach (var dir in new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs"),
        })
        {
            var p = Path.Combine(dir, "WinMerge", "WinMergeU.exe");
            if (dir.Length > 0 && File.Exists(p)) return p;
        }
        return null;
    }

    /// <summary>左右の版の写しを WinMerge で並べる</summary>
    public static void Compare(Window owner, Pair pair, Dictionary<SideId, SideScan> sides, string rel)
    {
        if (WinMerge() is not { } wm)
        {
            Notice.Show(owner, Loc.T("WinMerge が見つかりませんでした。それぞれの版を「開く」で見比べてください。"));
            return;
        }
        try
        {
            var dir = NewDir();
            var (l, lc) = Make(pair, sides, SideId.Left, rel, dir);
            var (r, rc) = Make(pair, sides, SideId.Right, rel, dir);
            var psi = new ProcessStartInfo(wm) { UseShellExecute = false };
            // /e：Esc で閉じる、/u：最近使ったものに残さない、/wl /wr：両方とも読み取り専用、/dl /dr：見出し
            foreach (var a in new[] { "/e", "/u", "/wl", "/wr", "/dl", Loc.F("{0} の版", pair.Label(SideId.Left)), "/dr", Loc.F("{0} の版", pair.Label(SideId.Right)), l, r })
                psi.ArgumentList.Add(a);
            Process.Start(psi);
            if (lc || rc) Changed(owner);
        }
        catch (Exception e)
        {
            Notice.Show(owner, Loc.F("比べられませんでした：{0}", e.Message));
        }
    }
}
