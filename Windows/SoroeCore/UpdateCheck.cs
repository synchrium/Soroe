//
//  UpdateCheck.cs
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  新しい版のお知らせ（Mac 版の UpdateCheck.swift と同じ決まり。Soroe に頼らないので、ほかのアプリにもそのまま写せる）。
//  GitHub の公開リポジトリの Release を見て、いまの版より新しいものがあれば知らせるだけ（ダウンロードと入れ替えは人がする）。
//  ベータ（プレリリース）も数える。下書きは数えない。送るのはアプリの名前（User-Agent）だけ
//

using System.Net.Http;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Soroe.Core;

/// <summary>新しい版（Version は「0.2」、Url は Release のページ）</summary>
public sealed record UpdateInfo(string Version, string Url);

public static class UpdateCheck
{
    /// <summary>「v1.0.1」「0.3」「v0.1-beta」→ [1, 0, 1] など。読めなければ null</summary>
    public static int[]? Parse(string tag)
    {
        var t = tag.Trim();
        if (t.StartsWith('v') || t.StartsWith('V')) t = t[1..];
        var m = Regex.Match(t, @"^[0-9.]+");
        if (!m.Success || m.Value.EndsWith('.')) return null;
        var parts = m.Value.Split('.');
        return parts.All(p => p.Length > 0 && int.TryParse(p, out _)) ? parts.Select(int.Parse).ToArray() : null;
    }

    /// <summary>a が b より新しいか（足りない桁は 0）</summary>
    public static bool IsNewer(int[] a, int[] b)
    {
        for (var i = 0; i < Math.Max(a.Length, b.Length); i++)
        {
            var x = i < a.Length ? a[i] : 0;
            var y = i < b.Length ? b[i] : 0;
            if (x != y) return x > y;
        }
        return false;
    }

    /// <summary>Release の一覧（JSON）から、いちばん新しい版を選ぶ。current より新しくなければ null</summary>
    public static UpdateInfo? Pick(string releasesJson, string current)
    {
        var cur = Parse(current);
        if (cur == null) return null;
        try
        {
            using var doc = JsonDocument.Parse(releasesJson);
            if (doc.RootElement.ValueKind != JsonValueKind.Array) return null;
            (int[] Nums, string Url)? best = null;
            foreach (var r in doc.RootElement.EnumerateArray())
            {
                if (r.TryGetProperty("draft", out var d) && d.ValueKind == JsonValueKind.True) continue;
                if (!r.TryGetProperty("tag_name", out var tag) || !r.TryGetProperty("html_url", out var url)) continue;
                var n = Parse(tag.GetString() ?? "");
                if (n == null) continue;
                if (best == null || IsNewer(n, best.Value.Nums)) best = (n, url.GetString() ?? "");
            }
            if (best == null || !IsNewer(best.Value.Nums, cur)) return null;
            return new UpdateInfo(string.Join('.', best.Value.Nums), best.Value.Url);
        }
        catch (JsonException) { return null; }
    }

    /// <summary>前に確かめてから 1 日たったか（時計が戻ったときも）</summary>
    public static bool IsDue(DateTime? lastChecked, DateTime now) =>
        lastChecked == null || now - lastChecked.Value >= TimeSpan.FromHours(24) || now < lastChecked.Value;

    /// <summary>GitHub に聞く。つながらない・無いときは null</summary>
    public static async Task<UpdateInfo?> FetchAsync(string owner, string repo, string appName, string current)
    {
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd(appName);   // アプリの名前だけ（個人の情報は入れない）
            http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
            using var res = await http.GetAsync($"https://api.github.com/repos/{owner}/{repo}/releases?per_page=20");
            if (!res.IsSuccessStatusCode) return null;
            return Pick(await res.Content.ReadAsStringAsync(), current);
        }
        catch { return null; }
    }
}
