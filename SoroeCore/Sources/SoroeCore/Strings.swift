//
//  Strings.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  画面と記録の文（日本語と英語）。Windows 版（Strings.cs）と同じく、日本語の文をそのまま鍵にして英語を引く。
//  英語の表（Strings.en.swift）は Windows 版の Strings.en.cs と同じものから作る。
//  言語は設定（自動・日本語・English）で選ぶ。自動なら Mac の言語が日本語なら日本語、ほかは英語。SOROE_LANG=en でも試せる。
//  履歴の「何をした」（コピー・削除など）は、記録には日本語の決まった言葉で残し、出すときに訳す
//

import Foundation

nonisolated public enum Loc {
    nonisolated(unsafe) private static var japanese = detect("auto")

    /// いま日本語か
    public static var isJapanese: Bool { japanese }

    /// 言語を選ぶ（"auto"・"ja"・"en"）。起動したときに一度だけ
    public static func use(_ language: String) { japanese = detect(language) }

    static func detect(_ language: String) -> Bool {
        if let forced = ProcessInfo.processInfo.environment["SOROE_LANG"], !forced.isEmpty { return forced.hasPrefix("ja") }
        switch language {
        case "ja": return true
        case "en": return false
        default: return (Locale.preferredLanguages.first ?? "en").hasPrefix("ja")
        }
    }

    /// いまの言語の書き方（日時・数）。Mac の言語ではなく Soroe の言語に合わせる
    public static var locale: Locale { Locale(identifier: japanese ? "ja_JP" : "en_US") }

    /// 10.5 MB のような大きさ（ByteCountFormatter は Mac の言語で書くので、自分で書く。Windows 版の ByteSize と同じ）
    public static func bytes(_ n: Int64) -> String {
        let units = [t("バイト"), "KB", "MB", "GB", "TB"]
        var v = Double(n), i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        if i == 0 { return f("{0} バイト", n) }
        let num = v.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
        return "\(num) \(units[i])"
    }

    /// 日本語の文を、いまの言語の文に
    public static func t(_ ja: String) -> String { japanese ? ja : (english[ja] ?? ja) }

    /// {0} などを埋める文（{{ }} は { } のまま）
    public static func f(_ ja: String, _ args: Any...) -> String {
        var s = t(ja)
        for (i, a) in args.enumerated() { s = s.replacingOccurrences(of: "{\(i)}", with: "\(a)") }
        return s.replacingOccurrences(of: "{{", with: "{").replacingOccurrences(of: "}}", with: "}")
    }
}
