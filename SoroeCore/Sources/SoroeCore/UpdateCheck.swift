//
//  UpdateCheck.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  新しい版のお知らせ（synchrium のアプリで共通に使う形。Soroe に頼らないので、ほかのアプリにもそのまま写せる）。
//  GitHub の公開リポジトリの Release を見て、いまの版より新しいものがあれば知らせるだけ（ダウンロードと入れ替えは人がする）。
//  ベータ（プレリリース）として出した版も数える。下書きは数えない。
//  送るのはアプリの名前（User-Agent）だけで、個人の情報は送らない。見つからない・つながらないときは何も知らせない
//

import Foundation

/// 新しい版
nonisolated public struct UpdateInfo: Sendable, Equatable {
    /// 「0.2」（先頭の v は取る）
    public var version: String
    /// Release のページ
    public var url: URL
}

nonisolated public enum UpdateCheck {
    /// 「v1.0.1」「0.3」「v0.1-beta」→ [1, 0, 1] など（数字の並びだけ）。読めなければ nil
    public static func parse(_ tag: String) -> [Int]? {
        var t = tag.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasPrefix("v") { t.removeFirst() }
        let head = t.split(whereSeparator: { !($0.isNumber || $0 == ".") }).first.map(String.init) ?? ""
        let nums = head.split(separator: ".").compactMap { Int($0) }
        return nums.isEmpty || head.hasSuffix(".") ? nil : nums
    }

    /// a が b より新しいか（足りない桁は 0。0.3 と 0.3.0 は同じ）
    public static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// GitHub の Release の一覧（JSON）から、いちばん新しい版を選ぶ。current より新しくなければ nil
    public static func pick(releasesJSON: Data, current: String) -> UpdateInfo? {
        struct Release: Decodable {
            var tag_name: String
            var html_url: String
            var draft: Bool?
        }
        guard let cur = parse(current), let list = try? JSONDecoder().decode([Release].self, from: releasesJSON) else { return nil }
        var best: (nums: [Int], r: Release)?
        for r in list where r.draft != true {
            guard let n = parse(r.tag_name) else { continue }
            if best == nil || isNewer(n, than: best!.nums) { best = (n, r) }
        }
        guard let best, isNewer(best.nums, than: cur), let url = URL(string: best.r.html_url) else { return nil }
        return UpdateInfo(version: best.nums.map(String.init).joined(separator: "."), url: url)
    }

    /// 前に確かめてから 1 日たったか
    public static func isDue(lastChecked: Date?, now: Date = Date()) -> Bool {
        guard let lastChecked else { return true }
        return now.timeIntervalSince(lastChecked) >= 24 * 3600 || now < lastChecked
    }

    /// GitHub に聞く（owner/repo の Release を最大 20 件）。つながらない・無いときは nil
    public static func fetch(owner: String, repo: String, appName: String, current: String) async -> UpdateInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=20") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue(appName, forHTTPHeaderField: "User-Agent")   // アプリの名前だけ（個人の情報は入れない）
        guard let (data, res) = try? await URLSession.shared.data(for: req),
              (res as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return pick(releasesJSON: data, current: current)
    }
}
