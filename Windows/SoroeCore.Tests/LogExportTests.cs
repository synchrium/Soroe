//
//  LogExportTests.cs
//  SoroeCore.Tests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  名前を伏せた書き出し：会社のファイル名・フォルダー名・サーバー名が 1 つも残らないこと
//

using Soroe.Core;
using Xunit;

namespace Soroe.Tests;

public class LogExportTests
{
    [Fact]
    public void 名前は全部仮の名前になり流れは残る()
    {
        using var s = new Sandbox();
        var secret = new[] { "見積", "2026年度売上.xlsx", "顧客A社", "議事録.docx", "keiri-srv", "総務部" };
        var pair = new Pair
        {
            Name = "総務部", Left = @"C:\Users\yamada\Documents\見積", Right = @"\\keiri-srv\総務部\見積",
            Kind = PairKind.Both, Names = ["PC", "NAS"], Exclude = ["顧客A社/古い", "*.tmp"],
        };
        var lines = new List<LogLine>
        {
            new("2026-11-25 10:00:01", "KAISHA-PC01", "コピー", "顧客A社/2026年度売上.xlsx",
                @"PC → NAS、前の版は NAS の _Soroe_古い版/2026-11-25_100001/顧客A社/2026年度売上.xlsx（PC で変わった）"),
            new("2026-11-25 10:00:02", "KAISHA-PC01", "別名で残す", "議事録.docx", "NAS の版を 議事録 (NAS 2026-11-25).docx（両方で変わった → 両方残す、あなたが選んだ）"),
            new("2026-11-25 10:00:03", "KAISHA-PC01", "エラー", "顧客A社/議事録.docx",
                "見なおしたあとに NAS で変わったので、触りませんでした。もう一度見なおしてください: 顧客A社/議事録.docx"),
            new("2026-11-25 10:00:04", "KAISHA-PC01", "同期が終わった", "", "コピー 1・削除 0・両方残す 1・記録 0・エラー 1"),
        };
        var text = LogExport.Masked(pair, lines, crashLog: @"System.IO.IOException: \\keiri-srv\総務部\見積\顧客A社 にアクセスできません");
        foreach (var x in secret.Append("yamada").Append("KAISHA-PC01")) Assert.DoesNotContain(x, text);
        // 流れ・拡張子・理由・数は残る
        Assert.Contains("コピー\t", text);
        Assert.Contains(".xlsx", text);
        Assert.Contains("見なおしたあとに NAS で変わったので", text);
        Assert.Contains("コピー 1・削除 0・両方残す 1・記録 0・エラー 1", text);
        Assert.Contains(Runner.BackupDirName + "/2026-11-25_100001", text);
        Assert.Contains("サーバー1", text);
        // 同じ名前はいつも同じ仮の名前（1 行目と 3 行目のフォルダー）
        var rows = text.Split('\n').Where(l => l.StartsWith("2026-11-25")).ToList();
        string Folder(string what) => rows.First(r => r.Split('\t')[2] == what).Split('\t')[3].Split('/')[0];
        Assert.Equal(Folder("コピー"), Folder("エラー"));
        Assert.StartsWith("フォルダー", Folder("コピー"));
        // 「NAS」「PC」の言葉は壊さない
        Assert.Contains("PC → NAS", text);
    }
}
