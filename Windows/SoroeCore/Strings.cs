//
//  Strings.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  画面と記録の文（日本語と英語）。Hayami と同じく、日本語の文をそのまま鍵にして英語を引く。
//  言語は設定（自動・日本語・English）で選ぶ。自動なら Windows の表示言語が日本語なら日本語、ほかは英語。
//  試すときは環境変数 SOROE_LANG=en（または ja）で切り替えられる。
//  履歴の「何をした」（コピー・削除など）は、記録には日本語の決まった言葉で残し、出すときに訳す
//  （英語の PC と日本語の PC で同じ履歴を見ても、色分け・絞り込みが同じに効くように）
//

using System.Globalization;

namespace Soroe.Core;

public static partial class Loc
{
    /// <summary>いま日本語か</summary>
    public static bool IsJapanese { get; private set; } = Detect("auto");

    /// <summary>言語を選ぶ（"auto"・"ja"・"en"）。起動したときに一度だけ</summary>
    public static void Use(string language) => IsJapanese = Detect(language);

    static bool Detect(string language)
    {
        var forced = Environment.GetEnvironmentVariable("SOROE_LANG");
        if (!string.IsNullOrEmpty(forced)) return forced.StartsWith("ja", StringComparison.OrdinalIgnoreCase);
        return language switch
        {
            "ja" => true,
            "en" => false,
            _ => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ja",
        };
    }

    /// <summary>日本語の文を、いまの言語の文に</summary>
    public static string T(string ja) => IsJapanese ? ja : English.GetValueOrDefault(ja, ja);

    /// <summary>{0} などを埋める文</summary>
    public static string F(string ja, params object?[] args) => string.Format(CultureInfo.CurrentCulture, T(ja), args);
}
