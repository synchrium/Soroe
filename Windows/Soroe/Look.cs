//
//  Look.cs
//  Soroe (Windows)
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  見た目：色（Mac 版と同じ値、ライト / ダーク）・差し色（青・ピンク・紫）・文字の大きさ・設定の保存。
//  色と文字の大きさは Application のリソースに入れて、画面は DynamicResource で使う（変えるとその場で変わる）
//

using System.IO;
using System.Text.Json;
using System.Windows;
using Soroe.Core;
using System.Windows.Media;
using Microsoft.Win32;

namespace Soroe;

/// <summary>差し色（Mac 版と同じ。緑は NAS・そろった、オレンジは聞くことに使うので候補にしない）。
/// System は Windows のアクセントカラー（12-02 から標準。データを預ける道具なので落ち着いた見た目に）</summary>
public enum Accent { System, Blue, Pink, Purple }

/// <summary>次の起動でも覚えておく設定。%APPDATA%\Soroe\settings.json</summary>
public sealed class AppSettings
{
    public Accent Accent { get; set; } = Accent.System;
    /// <summary>文字の大きさ（0.9・1.0・1.15・1.3。標準は 1.0）。12-02 に一段小さくした（前の「小」1.0 が今の「中」）</summary>
    public double TextScale { get; set; } = Look.DefaultTextScale;
    /// <summary>外観：System（Windows に合わせる）・Light・Dark</summary>
    public string Theme { get; set; } = "System";
    /// <summary>言語：auto（Windows の表示言語に合わせる）・ja・en。変えたら次の起動から</summary>
    public string Language { get; set; } = "auto";
    /// <summary>新しい版を確かめる（1 日に 1 回、起動したとき）</summary>
    public bool CheckUpdates { get; set; } = true;
    public DateTime? UpdateCheckedAt { get; set; }
    /// <summary>左の一覧の組の並び（ドラッグで並べ替えた順）。ここに無い組は後ろに名前の順で</summary>
    public List<string>? PairOrder { get; set; }
    /// <summary>「この版は知らせない」にした版</summary>
    public string? SkippedVersion { get; set; }

    static readonly string FilePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Soroe", "settings.json");

    static readonly JsonSerializerOptions options = new()
    {
        WriteIndented = true,
        Converters = { new System.Text.Json.Serialization.JsonStringEnumConverter() },
    };

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath)) return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath), options) ?? new();
        }
        catch { }
        return new();
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this, options));
        }
        catch { }
    }
}

public static class Look
{
    public static AppSettings Settings { get; } = AppSettings.Load();

    public static (string Label, double Scale)[] TextSizes => [(Loc.T("小"), 0.9), (Loc.T("中"), 1.0), (Loc.T("大"), 1.15), (Loc.T("特大"), 1.3)];

    /// <summary>文字の大きさの標準（「中」）。Ctrl+0 でここに戻る</summary>
    public const double DefaultTextScale = 1.0;

    /// <summary>いまダークか</summary>
    public static bool IsDark
    {
        get
        {
            if (Settings.Theme == "Dark") return true;
            if (Settings.Theme == "Light") return false;
            try
            {
                using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
                return k?.GetValue("AppsUseLightTheme") is int v && v == 0;
            }
            catch { return false; }
        }
    }

    static SolidColorBrush B(uint light, uint dark)
    {
        var v = IsDark ? dark : light;
        var b = new SolidColorBrush(Color.FromRgb((byte)(v >> 16), (byte)(v >> 8), (byte)v));
        b.Freeze();
        return b;
    }

    /// <summary>
    /// Windows のアクセントカラー（設定 → 個人用設定 → 色）。ライトは濃いめ、ダークは明るめの段を使う（Windows 11 のアプリと同じ）。
    /// 薄い地の色は、アクセントカラーをページの色に少し混ぜて作る
    /// </summary>
    static ((uint, uint) Main, (uint, uint) Deep, (uint, uint) Soft, (uint, uint) On) SystemAccent()
    {
        static uint U(Color c) => (uint)(c.R << 16 | c.G << 8 | c.B);
        static uint Mix(Color c, uint bg, double a) =>
            (uint)((byte)(c.R * a + (bg >> 16 & 0xFF) * (1 - a)) << 16 | (byte)(c.G * a + (bg >> 8 & 0xFF) * (1 - a)) << 8 | (byte)(c.B * a + (bg & 0xFF) * (1 - a)));
        var a = SystemColors.AccentColor;
        return ((U(SystemColors.AccentColorDark1), U(SystemColors.AccentColorLight2)),
                (U(SystemColors.AccentColorDark2), U(SystemColors.AccentColorLight3)),
                (Mix(a, 0xFFFFFF, 0.12), Mix(a, 0x1E1E22, 0.28)),
                (0xFFFFFFu, 0x000000u));
    }

    /// <summary>色と文字の大きさをリソースに入れ直す（起動時・設定を変えたとき・Windows の外観が変わったとき）</summary>
    public static void Apply()
    {
        var app = Application.Current;
        app.ThemeMode = Settings.Theme switch
        {
            "Light" => ThemeMode.Light,
            "Dark" => ThemeMode.Dark,
            _ => ThemeMode.System,
        };
        var r = app.Resources;
        var (main, deep, soft, on) = Settings.Accent switch
        {
            Accent.System => SystemAccent(),
            Accent.Blue => ((0x3B55D9u, 0x8EA2FFu), (0x2A3FB0u, 0xA9B8FFu), (0xE7EBFBu, 0x2B3466u), (0xFFFFFFu, 0x111633u)),
            Accent.Purple => ((0x7048E8u, 0xB197FCu), (0x5F3DC4u, 0xC8B6FFu), (0xEFEAFEu, 0x352A5Cu), (0xFFFFFFu, 0x1C1238u)),
            _ => ((0xD6336Cu, 0xFF6FA8u), (0xA61E4Du, 0xFF9CC4u), (0xFCE4EEu, 0x4D1F33u), (0xFFFFFFu, 0x2A0A17u)),
        };
        r["AccentMain"] = B(main.Item1, main.Item2);
        r["AccentDeep"] = B(deep.Item1, deep.Item2);
        r["AccentSoft"] = B(soft.Item1, soft.Item2);
        r["OnAccent"] = B(on.Item1, on.Item2);
        r["GreenMain"] = B(0x0D6B56, 0x62D6B4);
        r["GreenSoft"] = B(0xE3F3EE, 0x1D4A3F);
        r["OrangeMain"] = B(0x8A4B00, 0xFFB45C);
        r["OrangeSoft"] = B(0xFFF3E2, 0x4A3418);
        r["RedMain"] = B(0xC92A2A, 0xFF8787);
        r["RedSoft"] = B(0xFFF0F0, 0x4A1F1F);
        r["ChipBg"] = B(0xFFFFFF, 0x3A3A40);
        r["CardBg"] = B(0xFFFFFF, 0x2A2A2F);
        r["Page"] = B(0xF5F5F7, 0x1E1E22);
        r["Side"] = B(0xECECEF, 0x252529);
        r["Ink"] = B(0x1D1D1F, 0xF2F2F5);
        r["Ink2"] = B(0x6E6E73, 0xA1A1A8);
        r["Line"] = B(0xD9D9DE, 0x3A3A40);
        // ふつうのボタンの地（Windows 11 の標準のボタンに近い色）
        r["ButtonBg"] = B(0xFBFBFB, 0x2D2D32);
        // 文字の大きさ（Mac 版の種類ごとの大きさ × 倍率。Windows は 1 pt が少し小さく見えるので 1.1 倍を基準に。
        // 「中」の本文が 14.3px で、Windows 11 の本文（14px）とそろう。12-02 に 1.25 から下げた：会社の PC で「小」でも大きかった）
        var s = Settings.TextScale * 1.1;
        r["FontLarge"] = 26 * s;
        r["FontTitle"] = 17 * s;
        r["FontTitle3"] = 15 * s;
        r["FontBody"] = 13 * s;
        r["FontCallout"] = 12 * s;
        r["FontCaption"] = 10 * s;
        r["Scale"] = Settings.TextScale;
    }
}
