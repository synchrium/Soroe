//
//  Models.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  組・前回の記録・ルール。保存の形は Mac（Swift）・Python の試作 CLI と同じなので、
//  どれで作った組・記録・ルールもそのまま読める
//

using System.Text.Json;
using System.Text.Json.Serialization;

namespace Soroe.Core;

/// <summary>組の種類</summary>
[JsonConverter(typeof(JsonStringEnumConverter<PairKind>))]
public enum PairKind
{
    /// <summary>両側がほぼ同じ中身（作業フォルダー ⇄ NAS）</summary>
    [JsonStringEnumMemberName("both")] Both,
    /// <summary>片方（正）が全部、もう片方はその一部（NAS の資料 ⇄ 持ち出す分）</summary>
    [JsonStringEnumMemberName("fav")] Fav,
    /// <summary>片方から正へ足していく（PC → NAS）</summary>
    [JsonStringEnumMemberName("add")] Add,
    /// <summary>正の写し（PC → OneDrive）。正は絶対に変えず、相手を正に合わせる（上書き・削除も聞かない）</summary>
    [JsonStringEnumMemberName("mirror")] Mirror,
}

/// <summary>左右どちらの側か</summary>
[JsonConverter(typeof(JsonStringEnumConverter<SideId>))]
public enum SideId
{
    [JsonStringEnumMemberName("left")] Left,
    [JsonStringEnumMemberName("right")] Right,
}

/// <summary>聞くことの種類</summary>
[JsonConverter(typeof(JsonStringEnumConverter<Question>))]
public enum Question
{
    /// <summary>両方で変わった</summary>
    [JsonStringEnumMemberName("conflict")] Conflict,
    /// <summary>初回で片方にだけある</summary>
    [JsonStringEnumMemberName("only")] Only,
    /// <summary>片方で消えた</summary>
    [JsonStringEnumMemberName("gone")] Gone,
    /// <summary>足すだけで、上書きするか</summary>
    [JsonStringEnumMemberName("overwrite")] Overwrite,
}

public static class EnumText
{
    public static string Label(this PairKind k) => k switch
    {
        PairKind.Both => Loc.T("双方向"),
        PairKind.Fav => Loc.T("お気に入り"),
        PairKind.Mirror => Loc.T("ミラー"),
        _ => Loc.T("足すだけ"),
    };

    public static SideId Other(this SideId s) => s == SideId.Left ? SideId.Right : SideId.Left;

    public static string Raw(this SideId s) => s == SideId.Left ? "left" : "right";

    public static readonly SideId[] Sides = [SideId.Left, SideId.Right];

    public static string Label(this Question q) => q switch
    {
        Question.Conflict => Loc.T("両方で変わった"),
        Question.Only => Loc.T("初回で片方にだけある"),
        Question.Gone => Loc.T("片方で消えた"),
        _ => Loc.T("上書き"),
    };
}

/// <summary>2 か所の組（pairs.json の 1 件。名前は pairs.json の鍵）</summary>
public sealed record Pair
{
    [JsonIgnore] public string Name { get; set; } = "";
    [JsonPropertyName("left")] public string Left { get; set; } = "";
    [JsonPropertyName("right")] public string Right { get; set; } = "";
    [JsonPropertyName("kind")] public PairKind Kind { get; set; }
    [JsonPropertyName("main")] public SideId? Main { get; set; } = SideId.Right;
    [JsonPropertyName("names")] public List<string> Names { get; set; } = [Loc.T("左"), Loc.T("右")];
    [JsonPropertyName("allow_delete")] public List<SideId> AllowDelete { get; set; } = [SideId.Left, SideId.Right];
    [JsonPropertyName("backup")] public string? Backup { get; set; } = "side";
    [JsonPropertyName("exclude")] public List<string>? Exclude { get; set; }
    [JsonPropertyName("mounts")] public Dictionary<string, string>? Mounts { get; set; }
    /// <summary>そろえる前に閉じておくアプリ（例：Betterbird）。起動していたら、見なおす・そろえるの前に止めて知らせる。
    /// 名前はプログラムの名前（Windows は .exe を除いた名前、大文字小文字は区別しない）</summary>
    [JsonPropertyName("close_apps")] public List<string>? CloseApps { get; set; }

    /// <summary>正の側（お気に入り・足すだけ）</summary>
    [JsonIgnore] public SideId MainSide => Main ?? SideId.Right;

    public string PathOf(SideId side) => side == SideId.Left ? Left : Right;

    public string Label(SideId side)
    {
        var i = side == SideId.Left ? 0 : 1;
        return i < Names.Count ? Names[i] : (side == SideId.Left ? Loc.T("左") : Loc.T("右"));
    }

    /// <summary>消してよいか。ミラーは正では絶対に消さず、相手では（正に合わせるので）いつも消す</summary>
    public bool CanDelete(SideId side) => Kind == PairKind.Mirror ? side != MainSide : AllowDelete.Contains(side);

    /// <summary>その側に書いてよいか（ミラーの正には何も書かない）</summary>
    public bool CanWrite(SideId side) => Kind != PairKind.Mirror || side != MainSide;

    /// <summary>古い版を残さない（ミラーだけ選べる。OneDrive の版の履歴などに任せる）</summary>
    [JsonIgnore] public bool KeepsNoBackup => Kind == PairKind.Mirror && Backup == "none";

    public string? Mount(SideId side) => Mounts != null && Mounts.TryGetValue(side.Raw(), out var m) ? m : null;

    /// <summary>深い写し（画面で設定を変えるとき、元を変えないように）</summary>
    public Pair Copy() => this with
    {
        Names = [.. Names],
        AllowDelete = [.. AllowDelete],
        Exclude = Exclude == null ? null : [.. Exclude],
        Mounts = Mounts == null ? null : new(Mounts),
        CloseApps = CloseApps == null ? null : [.. CloseApps],
    };
}

/// <summary>前回そろえたときの、片側のファイルの状態</summary>
public sealed record SideRecord
{
    [JsonPropertyName("size")] public long Size { get; set; }
    /// <summary>日時（1970 年からの秒）</summary>
    [JsonPropertyName("m")] public double M { get; set; }
    /// <summary>中身（SHA-256）。分かっているときだけ</summary>
    [JsonPropertyName("sha")] public string? Sha { get; set; }
}

/// <summary>前回そろえたときの、1 つのファイルの左右の状態</summary>
public sealed record Recorded
{
    [JsonPropertyName("left")] public SideRecord Left { get; set; } = new();
    [JsonPropertyName("right")] public SideRecord Right { get; set; } = new();

    public SideRecord this[SideId side] => side == SideId.Left ? Left : Right;
}

/// <summary>前回の記録（state/&lt;組&gt;.json）</summary>
public sealed class SyncState
{
    [JsonPropertyName("files")] public Dictionary<string, Recorded> Files { get; set; } = new(StringComparer.Ordinal);
    [JsonPropertyName("synced_at")] public string? SyncedAt { get; set; }
    /// <summary>初回に「飛ばす」と答えたもの。決めるまで聞き続ける</summary>
    [JsonPropertyName("undecided")] public List<string>? Undecided { get; set; }

    /// <summary>前回の記録が無い ＝ 初めての同期</summary>
    [JsonIgnore] public bool IsFirst => Files.Count == 0 && SyncedAt == null;
}

/// <summary>「今後もこうする」で覚えたルール（rules/&lt;組&gt;.json の 1 件）</summary>
public sealed record Rule
{
    /// <summary>どのフォルダー（"" は全体）</summary>
    [JsonPropertyName("folder")] public string Folder { get; set; } = "";
    [JsonPropertyName("q")] public Question Q { get; set; }
    /// <summary>答えの記号（l・r・n・b・c・d・o・k など、Mac・CLI と同じ）</summary>
    [JsonPropertyName("a")] public string A { get; set; } = "";
}

/// <summary>JSON の読み書きの決まり（Mac・CLI と同じ形）</summary>
public static class Json
{
    public static readonly JsonSerializerOptions Options = new()
    {
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };
}
