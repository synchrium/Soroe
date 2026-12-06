//
//  Pairs.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  組を作る・外す（CLI の soroe add・soroe remove と同じ決まり）
//  ネットワーク上の側は最初から「消さない」、マウント（/Volumes/NAS など）を覚えて外れていたら止める
//

import Foundation

/// 外付け・ネットワークの場所か（そこでは最初から消さない）
nonisolated public func isNetworkPath(_ path: String) -> Bool {
    let p = (path as NSString).standardizingPath
    return ["/Volumes/", "/mnt/", "/media/", "//"].contains { p.hasPrefix($0) }
}

/// path が乗っている外付け・ネットワークのマウント（/Volumes/NAS など）。本体のディスクなら nil
/// /Volumes・/media・/mnt の下は、つながっていなくても名前で分かる
nonisolated public func findMount(_ path: String) -> String? {
    var p = (path as NSString).standardizingPath
    let parts = p.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    if parts.count >= 2, ["Volumes", "media", "mnt"].contains(parts[0]) {
        return "/\(parts[0])/\(parts[1])"
    }
    while !isMountPoint(p) {
        let parent = (p as NSString).deletingLastPathComponent
        if parent == p || parent.isEmpty { return nil }
        p = parent
    }
    return p == "/" || p == "/System/Volumes/Data" ? nil : p
}

/// 表示名の初め：外付け・ネットワークなら NAS、ほかは Mac（両方同じなら 左・右）
nonisolated public func defaultNames(_ left: String, _ right: String) -> [String] {
    func nm(_ p: String) -> String { isNetworkPath(p) && !p.hasPrefix("/mnt/") ? "NAS" : "Mac" }
    let a = nm(left), b = nm(right)
    return a == b ? [Loc.t("左"), Loc.t("右")] : [a, b]
}

/// 組を作る前の確かめ（だめな理由。問題なければ空）
nonisolated public func pairProblems(name: String, left: String, right: String, existing: [String]) -> [String] {
    var out: [String] = []
    let n = name.trimmingCharacters(in: .whitespaces)
    if n.isEmpty { out.append(Loc.t("名前を入れてください")) }
    if n.contains("/") || n.hasPrefix(".") { out.append(Loc.t("名前に「/」は使えません（先頭の「.」も）")) }
    if existing.contains(n) { out.append(Loc.f("「{0}」という組は既にあります", n)) }
    if left.isEmpty || right.isEmpty { out.append(Loc.t("左右のフォルダーを選んでください")) }
    let l = (left as NSString).standardizingPath, r = (right as NSString).standardizingPath
    if !left.isEmpty && !right.isEmpty {
        if l == r {
            out.append(Loc.t("左右が同じフォルダーです"))
        } else if l.hasPrefix(r + "/") || r.hasPrefix(l + "/") {
            // 片方がもう片方の中にあると、そろえるたびに自分の中へコピーが増えていく
            out.append(Loc.t("片方のフォルダーが、もう片方の中にあります。別々の場所を選んでください"))
        }
    }
    return out
}

nonisolated extension Pair {
    /// 新しい組（CLI の soroe add と同じ初めの値）
    public static func make(name: String, left: String, right: String, kind: PairKind, main: SideID = .right,
                            names: [String]? = nil, allowDelete: [SideID]? = nil, backup: String = "side",
                            exclude: [String] = [], closeApps: [String] = []) -> Pair {
        let l = (left as NSString).standardizingPath, r = (right as NSString).standardizingPath
        var mounts: [String: String] = [:]
        if let m = findMount(l) { mounts[SideID.left.rawValue] = m }
        if let m = findMount(r) { mounts[SideID.right.rawValue] = m }
        let allow = allowDelete ?? [SideID.left, .right].filter { !isNetworkPath($0 == .left ? l : r) }
        return Pair(name: name.trimmingCharacters(in: .whitespaces), left: l, right: r, kind: kind, main: main,
                    names: names ?? defaultNames(l, r), allowDelete: allow, backup: backup,
                    exclude: exclude, mounts: mounts, closeApps: closeApps.isEmpty ? nil : closeApps)
    }
}

nonisolated extension Store {
    func pairDict() throws -> [String: Pair] {
        try load("pairs.json", as: [String: Pair].self) ?? [:]
    }

    /// 組を足す（同じ名前があれば作らない）。履歴に残す
    public func addPair(_ pair: Pair) throws {
        var dict = try pairDict()
        let problems = pairProblems(name: pair.name, left: pair.left, right: pair.right, existing: Array(dict.keys))
        if let first = problems.first { throw RunError.notAllowed(first) }
        dict[pair.name] = pair
        try save(dict, "pairs.json")
        appendLog(pair.name, "組を作った", "", Loc.f("{0}：{1} {2} ⇄ {3} {4}、", pair.kind.label, pair.label(.left), pair.left, pair.label(.right), pair.right)
            + Loc.f("消してよい側 {0}", pair.deletableText))
    }

    /// 組の設定を変える（左右の場所は変えない。名前を変えたら記録・ルール・履歴も付け替える）。
    /// そろえている途中なら止める
    public func updatePair(_ oldName: String, _ pair: Pair) throws {
        var dict = try pairDict()
        guard let before = dict[oldName] else { throw RunError.missing(Loc.f("組「{0}」", oldName)) }
        var pair = pair
        let moved = before.left != pair.left || before.right != pair.right
        // そろえたことのある組は、記録が今の場所のものなので場所は変えない（読み込んだ組・作ったばかりの組は変えられる）
        if moved, !((try? state(oldName))?.isFirst ?? true) {
            throw RunError.notAllowed(Loc.t("一度そろえた組は、左右の場所を変えられません。新しい組を作ってください"))
        }
        if moved {
            pair.left = (pair.left as NSString).standardizingPath
            pair.right = (pair.right as NSString).standardizingPath
            var mounts: [String: String] = [:]
            if let m = findMount(pair.left) { mounts[SideID.left.rawValue] = m }
            if let m = findMount(pair.right) { mounts[SideID.right.rawValue] = m }
            pair.mounts = mounts
        }
        let others = dict.keys.filter { $0 != oldName }
        if let first = pairProblems(name: pair.name, left: pair.left, right: pair.right, existing: Array(others)).first {
            throw RunError.notAllowed(first)
        }
        let lock: PairLock
        do { lock = try lockPair(oldName) } catch { throw RunError.notAllowed(error.message) }
        defer { lock.unlock() }
        if pair.name != oldName {
            for dir in ["state", "rules"] {
                let from = url("\(dir)/\(oldName).json"), to = url("\(dir)/\(pair.name).json")
                if FileManager.default.fileExists(atPath: from.path) { try FileManager.default.moveItem(at: from, to: to) }
            }
            let from = url("logs/\(oldName).log"), to = url("logs/\(pair.name).log")
            if FileManager.default.fileExists(atPath: from.path) { try FileManager.default.moveItem(at: from, to: to) }
        }
        dict[oldName] = nil
        dict[pair.name] = pair
        try save(dict, "pairs.json")
        let changes = pairChanges(before, pair, oldName: oldName)
        if !changes.isEmpty { appendLog(pair.name, "組を変えた", "", changes.joined(separator: "、")) }
    }

    /// 組を外す（フォルダーの中身には触らない。前回の記録とルールは消す、履歴は残す）
    public func removePair(_ name: String) throws {
        var dict = try pairDict()
        dict[name] = nil
        try save(dict, "pairs.json")
        for rel in ["state/\(name).json", "rules/\(name).json"] {
            try? FileManager.default.removeItem(at: url(rel))
        }
        appendLog(name, "組を外した", "", Loc.t("フォルダーの中身には触っていません"))
    }
}

/// 何を変えたか（履歴に書く）
nonisolated func pairChanges(_ a: Pair, _ b: Pair, oldName: String) -> [String] {
    var out: [String] = []
    if oldName != b.name { out.append(Loc.f("名前 {0} → {1}", oldName, b.name)) }
    if a.left != b.left { out.append(Loc.f("{0} の場所 {1} → {2}", b.label(.left), a.left, b.left)) }
    if a.right != b.right { out.append(Loc.f("{0} の場所 {1} → {2}", b.label(.right), a.right, b.right)) }
    if a.names != b.names { out.append(Loc.f("表示名 {0} → {1}", a.names.joined(separator: Loc.t("・")), b.names.joined(separator: Loc.t("・")))) }
    if a.kind != b.kind { out.append(Loc.f("種類 {0} → {1}", a.kind.label, b.kind.label)) }
    if a.kind != .both || b.kind != .both, a.mainSide != b.mainSide {
        out.append(Loc.f("正 {0} → {1}", a.label(a.mainSide), b.label(b.mainSide)))
    }
    // 本当に消してよい側でくらべる（ミラーで変えていない「消してよい側」が出ていた。Windows 版 042ea33 と同じ直し）
    if Set(a.deletableSides) != Set(b.deletableSides) {
        out.append(Loc.f("消してよい側 {0} → {1}", a.deletableText, b.deletableText))
    }
    if (a.backup ?? "side") != (b.backup ?? "side") {
        func t(_ x: String?) -> String { x == "local" ? Loc.t("この PC") : x == "none" ? Loc.t("残さない") : Loc.t("それぞれの側") }
        out.append(Loc.f("古い版の置き場所 {0} → {1}", t(a.backup), t(b.backup)))
    }
    let ea = a.exclude ?? [], eb = b.exclude ?? []
    let added = eb.filter { !ea.contains($0) }, removed = ea.filter { !eb.contains($0) }
    if !added.isEmpty { out.append(Loc.f("外すものを足した {0}", added.joined(separator: Loc.t("・")))) }
    if !removed.isEmpty { out.append(Loc.f("外すものから戻した {0}", removed.joined(separator: Loc.t("・")))) }
    let ca = a.closeApps ?? [], cb = b.closeApps ?? []
    let appsAdded = cb.filter { x in !ca.contains { $0.caseInsensitiveCompare(x) == .orderedSame } }
    let appsRemoved = ca.filter { x in !cb.contains { $0.caseInsensitiveCompare(x) == .orderedSame } }
    if !appsAdded.isEmpty { out.append(Loc.f("閉じておくアプリを足した {0}", appsAdded.joined(separator: Loc.t("・")))) }
    if !appsRemoved.isEmpty { out.append(Loc.f("閉じておくアプリから外した {0}", appsRemoved.joined(separator: Loc.t("・")))) }
    return out
}
