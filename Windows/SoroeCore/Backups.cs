//
//  Backups.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  古い版（上書き・削除の前に退避したもの）の一覧と片付け（Mac の Backups.swift と同じ）。
//  置き場所は、その側の _Soroe_古い版/<日時>/… か、この PC の backups/<組>/<日時>/<表示名>/…
//  片付けるのは人が選んだときだけ。できればごみ箱へ、ごみ箱が無い場所（NAS など）はその場で消す
//

namespace Soroe.Core;

/// <summary>1 回分の古い版（そろえた 1 回 × 1 つの側）</summary>
public sealed record BackupBatch(SideId Side, string Stamp, string Path, bool Local, int Files, long Bytes, List<string> Sample)
{
    /// <summary>日時（Stamp から）</summary>
    public DateTime? Date => DateTime.TryParseExact(Stamp, "yyyy-MM-dd_HHmmss", System.Globalization.CultureInfo.InvariantCulture,
        System.Globalization.DateTimeStyles.AssumeLocal, out var d) ? d : null;
}

public static class Backups
{
    static string LocalDir(Store store, Pair pair) => System.IO.Path.Combine(store.Home, "backups", pair.Name);

    /// <summary>組の古い版を、新しい順に</summary>
    public static List<BackupBatch> List(this Store store, Pair pair)
    {
        var o = new List<BackupBatch>();
        foreach (var side in EnumText.Sides)
        {
            var dir = System.IO.Path.Combine(pair.PathOf(side), Runner.BackupDirName);
            foreach (var stamp in Subdirs(dir)) o.Add(Batch(side, stamp, System.IO.Path.Combine(dir, stamp), false));
        }
        var localDir = LocalDir(store, pair);
        foreach (var stamp in Subdirs(localDir))
            foreach (var side in EnumText.Sides)
            {
                var p = System.IO.Path.Combine(localDir, stamp, pair.Label(side));
                if (Directory.Exists(p)) o.Add(Batch(side, stamp, p, true));
            }
        return o.OrderByDescending(b => b.Stamp, StringComparer.Ordinal).ThenByDescending(b => b.Side.Raw(), StringComparer.Ordinal).ToList();
    }

    static IEnumerable<string> Subdirs(string dir) =>
        (DirLister.List(dir, "") ?? []).Where(e => e.Kind == EntryKind.Dir).Select(e => e.Rel);

    static BackupBatch Batch(SideId side, string stamp, string path, bool local)
    {
        int files = 0;
        long bytes = 0;
        var sample = new List<string>();
        var stack = new Stack<string>();
        stack.Push("");
        while (stack.Count > 0)
        {
            var d = stack.Pop();
            foreach (var e in DirLister.List(Paths.Full(path, d), d) ?? [])
            {
                if (e.Kind == EntryKind.Dir) stack.Push(e.Rel);
                else if (e.Kind == EntryKind.File && !e.Rel.EndsWith(".DS_Store"))
                {
                    files++;
                    bytes += e.Size;
                    if (sample.Count < 5) sample.Add(e.Rel);
                }
            }
        }
        sample.Sort(StringComparer.Ordinal);
        return new BackupBatch(side, stamp, path, local, files, bytes, sample);
    }

    /// <summary>古い版を片付ける。ごみ箱に入れられればごみ箱へ（戻せる）、入れられない場所はその場で消す。
    /// 戻り値は、ごみ箱に入れたかどうか</summary>
    public static bool Remove(this Store store, Pair pair, BackupBatch b, bool useTrash = true)
    {
        // 古い版の置き場所の中だけ（ほかの場所を消さないように）
        var allowed = b.Local ? LocalDir(store, pair) : System.IO.Path.Combine(pair.PathOf(b.Side), Runner.BackupDirName);
        if (!Paths.IsInside(b.Path, allowed) || b.Stamp.Length == 0 || b.Stamp.Contains('/') || b.Stamp.Contains('\\'))
            throw new RunError(RunError.Kinds.NotAllowed, Loc.F("古い版の置き場所ではありません: {0}", b.Path));
        var trashed = useTrash && Trash.TryMove(b.Path);
        if (!trashed) Directory.Delete(b.Path, recursive: true);
        // この PC に置いたものは、日時のフォルダーが空になったら片付ける
        if (b.Local)
        {
            var stampDir = System.IO.Path.GetDirectoryName(b.Path)!;
            try { if (!Directory.EnumerateFileSystemEntries(stampDir).Any(e => !e.EndsWith(".DS_Store"))) Directory.Delete(stampDir, true); }
            catch { }
        }
        store.AppendLog(pair.Name, "古い版を片付けた", "",
            Loc.F("{0} の {1}（{2} 個・{3}）", pair.Label(b.Side), b.Stamp, b.Files, ByteSize.Text(b.Bytes)) + (trashed ? Loc.T("をごみ箱へ") : Loc.T("を消した（ごみ箱の無い場所）")));
        return trashed;
    }
}

/// <summary>ごみ箱（Windows だけ。NAS などごみ箱の無い場所では入れられない）</summary>
public static class Trash
{
    public static bool TryMove(string dir)
    {
        if (!OperatingSystem.IsWindows() || Paths.IsNetworkPath(dir)) return false;
        try
        {
            Microsoft.VisualBasic.FileIO.FileSystem.DeleteDirectory(dir,
                Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
            return !Directory.Exists(dir);
        }
        catch { return false; }
    }
}

public static class ByteSize
{
    /// <summary>10.5 MB のような大きさ（Mac の ByteCountFormatter と同じく 1000 区切り）</summary>
    public static string Text(long n)
    {
        string[] units = [Loc.T("バイト"), "KB", "MB", "GB", "TB"];
        double v = n;
        var i = 0;
        while (v >= 1000 && i < units.Length - 1) { v /= 1000; i++; }
        return i == 0 ? Loc.F("{0} バイト", n) : $"{v:0.#} {units[i]}";
    }
}
