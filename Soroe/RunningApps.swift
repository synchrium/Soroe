//
//  RunningApps.swift
//  Soroe
//
//  Created by synchrium on 2026/12/05
//
//  Copyright (C) 2026  synchrium
//
//  「そろえる前に閉じておくアプリ」：起動しているかを調べる・選ぶための一覧・フォルダーからのおすすめ（Windows 版 RunningApps.cs と同じ考え）
//

import AppKit

enum RunningApps {
    /// 1 つのアプリの呼び方（アプリの名前・実行ファイルの名前・バンドル ID）。どれかが合えば起動中とみなす
    private static func keys(_ app: NSRunningApplication) -> [String] {
        var k: [String] = []
        if let n = app.localizedName { k.append(n) }
        if let e = app.executableURL?.lastPathComponent { k.append(e) }
        if let b = app.bundleURL?.deletingPathExtension().lastPathComponent { k.append(b) }
        if let id = app.bundleIdentifier { k.append(id) }
        return k.map { $0.lowercased() }
    }

    /// names のうち、いま起動しているもの（メニューバーだけのアプリも）
    static func running(_ names: [String]?) -> [String] {
        guard let names, !names.isEmpty else { return [] }
        let apps = NSWorkspace.shared.runningApplications
        let all = Set(apps.flatMap(keys))
        var seen = Set<String>()
        return names.filter { all.contains(normalize($0).lowercased()) && seen.insert(normalize($0).lowercased()).inserted }
    }

    /// 人に見せる名前（betterbird → Betterbird）。起動しているアプリの名前を使い、無ければ頭を大文字に
    static func displayName(_ name: String) -> String {
        let n = normalize(name)
        if let app = NSWorkspace.shared.runningApplications.first(where: { keys($0).contains(n.lowercased()) }),
           let shown = app.localizedName, !shown.isEmpty {
            return shown
        }
        return n.prefix(1).uppercased() + n.dropFirst()
    }

    static func displayNames(_ names: [String]) -> String {
        names.map(displayName).joined(separator: Loc.t("・"))
    }

    /// 選ぶための一覧：いま起動しているアプリ（Dock に出るもの・メニューバーのもの。Soroe と Finder は除く）。名前の順
    static func userApps() -> [String] {
        let me = Bundle.main.bundleIdentifier
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited && $0.bundleIdentifier != me && $0.bundleIdentifier != "com.apple.finder" }
            .compactMap(\.localizedName)
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 「Betterbird.app」→「Betterbird」（打ったときに .app を付けても効くように）
    static func normalize(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.lowercased().hasSuffix(".app") ? String(n.dropLast(4)) : n
    }

    /// フォルダーからのおすすめ（よく知られた場所だけ）。開いたまま写すと壊れやすいアプリのデータ。
    /// 起動しているものがあればそれを、なければ候補を全部
    static func suggest(_ folders: [String]) -> [String] {
        var found: [String] = []
        for f in folders where !f.isEmpty {
            let parts = f.split(separator: "/").map { $0.lowercased() }
            func has(_ s: String) -> Bool { parts.contains(s.lowercased()) }
            if has("Thunderbird") || has("Betterbird")
                || FileManager.default.fileExists(atPath: (f as NSString).appendingPathComponent("profiles.ini")) {
                found += ["Betterbird", "Thunderbird"]
            }
            if has("Firefox") { found.append("Firefox") }
            if has("Microsoft OneNote") || has("OneNote") { found.append("Microsoft OneNote") }
            if has("Microsoft Outlook") || has("Outlook") { found.append("Microsoft Outlook") }
        }
        var seen = Set<String>()
        let unique = found.filter { seen.insert($0.lowercased()).inserted }
        let now = running(unique)
        return now.isEmpty ? unique : now
    }
}
