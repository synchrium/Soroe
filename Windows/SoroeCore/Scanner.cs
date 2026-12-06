//
//  Scanner.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  片側のフォルダーの中身を調べる。名前は NFC で引き、実際の名前（NFD のこともある）も覚えておく。
//  フォルダーごとに中身をまとめて受け取る（Windows の FindFirstFile は大きさ・日時も一緒に返すので、SMB でも速い）。
//  読めなかったフォルダーは覚えておき、その中は何も判断しない
//

using System.Security.Cryptography;

namespace Soroe.Core;

/// <summary>1 つのファイル</summary>
/// <param name="Real">実際の相対パス（「/」区切り、NFD のこともある）</param>
public sealed record FileEntry(string Real, long Size, double MTime);

public static class Defaults
{
    public static readonly string[] Excludes =
    [
        ".DS_Store", "._*", "Thumbs.db", "desktop.ini", "@Recycle", "#recycle", "@eaDir",
        ".soroe-tmp-*", Runner.BackupDirName, ".sync.ffs_db", "*.ffs_tmp", ".Trashes", ".fseventsd",
        ".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100", "$RECYCLE.BIN", "System Volume Information",
    ];
}

/// <summary>片側の中身</summary>
public sealed class SideScan
{
    public SideId Side { get; }
    public string Root { get; }
    /// <summary>NFC の相対パス → ファイル</summary>
    public Dictionary<string, FileEntry> Files { get; } = new(StringComparer.Ordinal);
    /// <summary>NFC の相対パス → 実際の相対パス</summary>
    public Dictionary<string, string> Dirs { get; } = new(StringComparer.Ordinal);
    /// <summary>読めなかったフォルダー（NFC の相対パス、"" は一番上）。この中は何も分からないので、何も判断しない</summary>
    public List<string> Unreadable { get; } = [];
    readonly Dictionary<string, string> shaCache = new(StringComparer.Ordinal);
    readonly List<string> excludes;
    readonly object gate = new();

    public SideScan(Pair pair, SideId side)
    {
        Side = side;
        Root = pair.PathOf(side);
        excludes = [.. Defaults.Excludes, .. pair.Exclude ?? []];
    }

    internal bool Excluded(string rel, string name) => excludes.Any(p => Paths.Glob(p, name) || Paths.Glob(p, rel));

    /// <summary>フォルダーの中を全部調べる。シンボリックリンク・ジャンクションはたどらない。
    /// progress には見つけたファイルの数を、ときどき知らせる</summary>
    public SideScan Scan(StopFlag? stop = null, Action<int>? progress = null)
    {
        var stack = new Stack<string>();
        stack.Push("");
        var lastTold = 0;
        while (stack.Count > 0)
        {
            if (stop?.IsStopped == true) break;
            var dir = stack.Pop();
            var entries = DirLister.List(Paths.Full(Root, dir), dir);
            if (entries == null)
            {
                Unreadable.Add(Paths.Nfc(dir));
                continue;
            }
            foreach (var e in entries)
            {
                var key = Paths.Nfc(e.Rel);
                if (Excluded(key, Paths.Name(e.Rel))) continue;
                switch (e.Kind)
                {
                    case EntryKind.Dir:
                        Dirs[key] = e.Rel;
                        stack.Push(e.Rel);
                        break;
                    case EntryKind.File:
                        Files[key] = new FileEntry(e.Rel, e.Size, e.MTime);
                        break;
                }
            }
            if (progress != null && Files.Count - lastTold >= 200)
            {
                lastTold = Files.Count;
                progress(Files.Count);
            }
        }
        progress?.Invoke(Files.Count);
        return this;
    }

    /// <summary>p が読めなかったフォルダーの中か</summary>
    public bool InUnreadable(string p) => Unreadable.Any(u => u.Length == 0 || p == u || p.StartsWith(u + "/", StringComparison.Ordinal));

    public string? FullPath(string p) => Files.TryGetValue(p, out var f) ? Paths.Full(Root, f.Real) : null;

    /// <summary>中身の SHA-256（一度計算したら覚えておく）</summary>
    public string? Sha(string p)
    {
        lock (gate) if (shaCache.TryGetValue(p, out var s)) return s;
        var path = FullPath(p);
        if (path == null) return null;
        try
        {
            var s = Hashing.Sha256(path);
            lock (gate) shaCache[p] = s;
            return s;
        }
        catch { return null; }
    }

    // ---------------------------------------------------------------- そろえるときに使う

    /// <summary>計算済みの SHA-256 だけ（無ければ計算しない）</summary>
    internal string? KnownSha(string p) { lock (gate) return shaCache.TryGetValue(p, out var s) ? s : null; }

    internal void SetSha(string p, string s) { lock (gate) shaCache[p] = s; }

    /// <summary>こちら側にある今の名前に合わせたフォルダーのパス（無い部分は NFC で作る）</summary>
    internal string RealDir(string nfcDir)
    {
        if (nfcDir.Length == 0) return Root;
        var parts = nfcDir.Split('/');
        var real = new List<string>();
        for (var i = 0; i < parts.Length; i++)
        {
            var key = string.Join('/', parts[..(i + 1)]);
            real.Add(Dirs.TryGetValue(key, out var r) ? Paths.Name(r) : parts[i]);
        }
        return Paths.Full(Root, string.Join('/', real));
    }

    /// <summary>p を書くときの実際のパス（既にあればその名前、無ければ NFC）</summary>
    internal string Target(string p) => FullPath(p) ?? Path.Combine(RealDir(Paths.Parent(p)), Paths.Name(p));

    /// <summary>書いたあとの実際のファイルで覚え直す</summary>
    internal void Refresh(string p, string full)
    {
        var rel = Path.GetRelativePath(Root, full).Replace(Path.DirectorySeparatorChar, '/');
        var st = FileStat.Get(full);
        Files[p] = new FileEntry(rel, st.Size, st.MTime);
    }

    internal void Drop(string p)
    {
        Files.Remove(p);
        lock (gate) shaCache.Remove(p);
    }
}

// ---------------------------------------------------------------- フォルダー 1 つ分を読む

public enum EntryKind { File, Dir, Other }

public sealed record DirEntry(string Rel, EntryKind Kind, long Size = 0, double MTime = 0);

public static class DirLister
{
    static readonly EnumerationOptions options = new()
    {
        AttributesToSkip = 0,          // 隠しファイルも数える（Mac・CLI と同じ）
        IgnoreInaccessible = false,    // 読めないときは、読めないと分かるように
        RecurseSubdirectories = false,
        ReturnSpecialDirectories = false,
    };

    /// <summary>フォルダー 1 つ分。読めなければ null</summary>
    public static List<DirEntry>? List(string path, string parent)
    {
        try
        {
            var o = new List<DirEntry>();
            foreach (var fsi in new DirectoryInfo(path).EnumerateFileSystemInfos("*", options))
            {
                var rel = Paths.Join(parent, fsi.Name);
                // シンボリックリンク・ジャンクションはたどらない（.NET は Mac・Linux のシンボリックリンクにも ReparsePoint を付ける）。
                // LinkTarget は 1 個ずつ問い合わせになって SMB で遅いので使わない
                if (fsi.Attributes.HasFlag(FileAttributes.ReparsePoint))
                {
                    o.Add(new DirEntry(rel, EntryKind.Other));
                    continue;
                }
                var m = FileStat.Unix(fsi.LastWriteTimeUtc);
                if (fsi is DirectoryInfo) o.Add(new DirEntry(rel, EntryKind.Dir, 0, m));
                else if (fsi is FileInfo fi) o.Add(new DirEntry(rel, EntryKind.File, fi.Length, m));
            }
            return o;
        }
        catch (Exception e) when (e is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            return null;
        }
    }
}

/// <summary>大きさと日時</summary>
public readonly record struct FileStat(long Size, double MTime)
{
    public static double Unix(DateTime utc) => (utc - DateTime.UnixEpoch).Ticks / (double)TimeSpan.TicksPerSecond;

    public static DateTime FromUnix(double t) => DateTime.UnixEpoch.AddTicks((long)Math.Round(t * TimeSpan.TicksPerSecond));

    public static FileStat Get(string path)
    {
        var fi = new FileInfo(path);
        if (!fi.Exists) throw new FileNotFoundException(Loc.T("見つかりません"), path);
        return new FileStat(fi.Length, Unix(fi.LastWriteTimeUtc));
    }

    public static void SetMTime(string path, double t) => File.SetLastWriteTimeUtc(path, FromUnix(t));
}

public static class Hashing
{
    const int Chunk = 1 << 20;

    /// <summary>読むときは、ほかのアプリが開いていても読めるように（変わったかどうかは大きさ・日時で確かめる）</summary>
    internal static FileStream OpenRead(string path) =>
        new(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, Chunk, FileOptions.SequentialScan);

    /// <summary>中身の SHA-256（1 MB ずつ読む）。onRead には読んだ大きさを知らせる</summary>
    public static string Sha256(string path, Action<long>? onRead = null)
    {
        using var s = OpenRead(path);
        using var h = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buf = new byte[Chunk];
        long read = 0;
        int n;
        while ((n = s.Read(buf, 0, buf.Length)) > 0)
        {
            h.AppendData(buf, 0, n);
            read += n;
            onRead?.Invoke(read);
        }
        return Convert.ToHexStringLower(h.GetHashAndReset());
    }

    /// <summary>読みながら SHA-256 を計算して書く。最後にディスクへ書き切る</summary>
    public static string CopyHashing(string src, string dst, Action<long>? onWrite = null)
    {
        using var input = OpenRead(src);
        using var output = new FileStream(dst, FileMode.CreateNew, FileAccess.Write, FileShare.None, Chunk);
        using var h = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var buf = new byte[Chunk];
        long written = 0;
        int n;
        while ((n = input.Read(buf, 0, buf.Length)) > 0)
        {
            h.AppendData(buf, 0, n);
            output.Write(buf, 0, n);
            written += n;
            onWrite?.Invoke(written);
        }
        output.Flush(true);
        return Convert.ToHexStringLower(h.GetHashAndReset());
    }
}
