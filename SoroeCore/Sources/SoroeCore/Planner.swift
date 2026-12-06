//
//  Planner.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  何をするかを決める（Python の試作 CLI の decide・make_plan と同じ判断）。ファイルは何も変えない
//

import Foundation

/// 前回の記録が無いのに、両方にあって中身が違うときの理由（カードの説明もこれで分ける）
nonisolated public var bothDiffer: String { Loc.t("両方にあって中身が違う") }
nonisolated public let mtimeSlack = 2.0     // 日時の差がこれ以下なら同じ（FAT・SMB の丸め）
nonisolated public let emptyMin = 10        // 前回これ以上あった側が空っぽなら止める

/// 1 つのファイルについてやること
nonisolated public enum Action: Sendable, Hashable {
    /// コピーする（from の側から相手へ）
    case copy(from: SideID)
    /// 記録だけ（中身は同じ）
    case record
    /// 記録から外す
    case forget
    /// 聞く（on はそれが起きた側）
    case ask(Question, on: SideID?)
    /// 消す（ミラーで、正に無いものを相手から。聞かない）
    case delete(on: SideID)
}

nonisolated public struct PlanItem: Sendable, Hashable, Identifiable {
    public var path: String
    public var action: Action
    public var why: String
    /// ルールで答えが決まったとき
    public var rule: Rule?

    public var id: String { path }

    /// 聞くことの種類（聞かないものは nil）
    public var question: Question? { if case let .ask(q, _) = action { q } else { nil } }

    /// 聞くことが起きた側
    public var on: SideID? { if case let .ask(_, on) = action { on } else { nil } }
}

/// 止める理由（何もしていない）
nonisolated public enum PlanStop: Error, Sendable, Equatable {
    case notMounted(label: String, mount: String)
    case notFound(label: String, path: String)
    case empty(label: String, path: String, before: Int)
    /// ミラーの正が空っぽ
    case mirrorEmpty(label: String, path: String, other: String)
    /// ほかで（もう 1 つのアプリや CLI で）同じ組をそろえている
    case busy(name: String)
    /// 見なおしを止めた
    case cancelled

    /// 画面・履歴に出すときは、ホームフォルダーを ~ に縮める（ユーザー名が、共有するスクリーンショットなどに写らないように）
    static func tilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    public var message: String {
        switch self {
        case let .notMounted(label, mount):
            Loc.f("⛔ {0} の {1} がつながっていません（マウントされていません）。何もしていません", label, mount)
        case let .notFound(label, path):
            Loc.f("⛔ {0}「{1}」が見つかりません。NAS やサーバーがつながっていないかもしれません。何もしていません", label, Self.tilde(path))
        case let .empty(label, path, before):
            Loc.f("⛔ {0}「{1}」が空っぽです。前回は {2} 個ありました。つながっていないか、場所が違うかもしれないので止めました。何もしていません", label, Self.tilde(path), before)
        case let .mirrorEmpty(label, path, other):
            Loc.f("⛔ 正の {0}「{1}」が空っぽです。このままだと {2} の中身を全部消すことになるので止めました。場所が合っているか確かめてください。何もしていません", label, Self.tilde(path), other)
        case let .busy(name):
            Loc.f("⛔ 組「{0}」は、ほかで（もう 1 つの Soroe か CLI で）そろえている途中です。終わってからもう一度。何もしていません", name)
        case .cancelled:
            Loc.t("見なおしを止めました。何もしていません")
        }
    }
}

nonisolated public struct Plan: Sendable {
    public var items: [PlanItem]
    public var isFirst: Bool
    public var counts: [SideID: Int]
    /// 調べた両側の中身（実行のときに、実際の名前と計算済みの中身を使う）
    public var sides: [SideID: SideScan]
    /// 読めなかったフォルダー（側ごと）。この中のファイルは何も判断していない
    public var unreadable: [SideID: [String]] = [:]
    /// 読めなかったフォルダーのせいで判断しなかったファイルの数
    public var skipped = 0
    /// 大文字・小文字だけが違う名前（Mac・NAS・Windows では同じ名前になるので、何もしていない）
    public var caseClash: [[String]] = []

    public var copies: [PlanItem] { items.filter { if case .copy = $0.action { true } else { false } } }
    public var byRule: [PlanItem] { items.filter { $0.rule != nil } }
    public var asks: [PlanItem] { items.filter { if case .ask = $0.action, $0.rule == nil { true } else { false } } }
    public var deletes: [PlanItem] { items.filter { if case .delete = $0.action { true } else { false } } }
    public var quiet: [PlanItem] {
        items.filter { if case .record = $0.action { true } else if case .forget = $0.action { true } else { false } }
    }
}

nonisolated public enum Status: Sendable {
    case none, new, same, touched, changed, gone

    var present: Bool { self != .none && self != .gone }
}

nonisolated public struct Planner: Sendable {
    public let pair: Pair

    public init(pair: Pair) { self.pair = pair }

    /// 相手が見つからない・マウントが外れているときは止める
    public func checkReachable() throws(PlanStop) {
        for side in SideID.allCases {
            if let m = pair.mount(side), !isMountPoint(m) {
                throw .notMounted(label: pair.label(side), mount: m)
            }
            var isDir: ObjCBool = false
            if !FileManager.default.fileExists(atPath: pair.path(side), isDirectory: &isDir) || !isDir.boolValue {
                throw .notFound(label: pair.label(side), path: pair.path(side))
            }
        }
    }

    func status(_ scan: SideScan, _ p: String, _ s: Recorded?) -> Status {
        guard let ent = scan.files[p] else { return s == nil ? .none : .gone }
        guard let s else { return .new }
        let e = s[scan.side]
        if ent.size != e.size { return .changed }
        if abs(ent.mtime - e.m) <= mtimeSlack { return .same }
        // サイズが同じで日時だけ違う → 中身で確かめる（SMB で日時がずれることがある）
        if let sha = e.sha, scan.sha(p) == sha { return .touched }
        return .changed
    }

    func sameContent(_ l: SideScan, _ r: SideScan, _ p: String) -> Bool {
        guard let a = l.files[p], let b = r.files[p], a.size == b.size else { return false }
        return l.sha(p) == r.sha(p)
    }

    func decide(_ p: String, _ sides: [SideID: SideScan], _ s: Recorded?, first: Bool) -> PlanItem? {
        let L = sides[.left]!, R = sides[.right]!
        let st: [SideID: Status] = [.left: status(L, p, s), .right: status(R, p, s)]
        let main = pair.mainSide, sub = main.other
        let label = pair.label
        func item(_ a: Action, _ why: String) -> PlanItem { PlanItem(path: p, action: a, why: why) }

        if !st[.left]!.present && !st[.right]!.present {
            return s == nil ? nil : item(.forget, Loc.t("両方で消えた"))
        }
        if pair.kind == .mirror { return decideMirror(p, sides, st, s, item) }

        // 両方にある
        if st[.left]!.present && st[.right]!.present {
            let changed = SideID.allCases.filter { st[$0] == .new || st[$0] == .changed }
            if changed.isEmpty {
                return st.values.contains(.touched) ? item(.record, Loc.t("中身は同じ（日時だけ違った）")) : nil
            }
            if changed.count == 2 || s == nil {
                if sameContent(L, R, p) { return item(.record, Loc.t("両方にあって中身は同じ")) }
                if pair.kind == .add {
                    return item(.ask(.overwrite, on: nil), Loc.f("{0} と {1} で中身が違う", label(sub), label(main)))
                }
                // 前回の記録が無い（初めての同期・両方で新しく作った）なら「変わった」ではない
                return item(.ask(.conflict, on: nil), s == nil ? bothDiffer : Loc.t("両方で変わった"))
            }
            let x = changed[0]
            if pair.kind == .add {
                if x == main { return item(.record, Loc.f("{0} だけで変わった（足すだけなので戻さない）", label(main))) }
                return item(.ask(.overwrite, on: nil), Loc.f("{0} で変わった（上書きは聞く）", label(sub)))
            }
            return item(.copy(from: x), Loc.f("{0} で変わった", label(x)))
        }

        // 片方にだけある
        let has: SideID = st[.left]!.present ? .left : .right
        let lost = has.other
        if st[lost] == Status.none {
            // 前回の記録が無い → 新しく増えた
            if pair.kind == .fav && has == main { return nil }   // 正にだけあるものは流さない
            if pair.kind == .add {
                return has == main ? nil : item(.copy(from: has), Loc.f("{0} で増えた", label(has)))
            }
            if first { return item(.ask(.only, on: has), Loc.f("初めての同期で、{0} にだけある", label(has))) }
            return item(.copy(from: has), Loc.f("{0} で増えた", label(has)))
        }
        // 前回はあったのに、lost の側で消えた
        if pair.kind == .fav && lost == sub {
            return item(.forget, Loc.f("{0} から外した（{1} は消さない）", label(sub), label(main)))
        }
        if pair.kind == .add && lost == sub {
            return item(.forget, Loc.f("{0} で消えた（足すだけなので {1} は消さない）", label(sub), label(main)))
        }
        let why = Loc.f("{0} で消えた", label(lost)) + (st[has] == .changed ? Loc.t("（もう片方では変わっている）") : "")
        return item(.ask(.gone, on: lost), why)
    }

    /// ミラー：正（main）は絶対に変えず、相手（sub）を正に合わせる。聞かない
    func decideMirror(_ p: String, _ L: [SideID: SideScan], _ st: [SideID: Status], _ s: Recorded?,
                      _ item: (Action, String) -> PlanItem) -> PlanItem? {
        let main = pair.mainSide, sub = main.other
        switch (st[main]!.present, st[sub]!.present) {
        case (true, true):
            let changed = st[main] == .new || st[main] == .changed || st[sub] == .new || st[sub] == .changed
            if !changed { return st.values.contains(.touched) ? item(.record, Loc.t("中身は同じ（日時だけ違った）")) : nil }
            if sameContent(L[.left]!, L[.right]!, p) { return item(.record, Loc.t("両方にあって中身は同じ")) }
            return item(.copy(from: main), Loc.f("{0} に合わせる（{1} と中身が違う）", pair.label(main), pair.label(sub)))
        case (true, false):
            return item(.copy(from: main), s == nil ? Loc.f("{0} にだけある", pair.label(main))
                        : Loc.f("{0} で消えていたので、{1} からコピーし直す", pair.label(sub), pair.label(main)))
        case (false, true):
            return item(.delete(on: sub), s == nil ? Loc.f("{0} に無い", pair.label(main))
                        : Loc.f("{0} で消えた", pair.label(main)))
        case (false, false):
            return nil
        }
    }

    /// 両側を調べて、何をするかの一覧を作る（何も変えない）。
    /// progress には進み具合を知らせる（裏のスレッドから呼ぶので、画面に出すときはメインへ移すこと）
    public func plan(state: SyncState, rules: [Rule],
                     progress: (@Sendable (PlanProgress) -> Void)? = nil, stop: StopFlag? = nil) throws(PlanStop) -> Plan {
        try checkReachable()
        // 両側を同時に調べる（片方が NAS でも、もう片方を待たせない）
        let left = SideScan(pair: pair, side: .left), right = SideScan(pair: pair, side: .right)
        let counter = ScanCounter(progress)
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            let side: SideID = i == 0 ? .left : .right
            (i == 0 ? left : right).scan(stop: stop) { n in counter.set(side, n) }
            counter.done(side)
        }
        if stop?.isStopped == true { throw .cancelled }
        let sides: [SideID: SideScan] = [.left: left, .right: right]
        // ミラー：正が空っぽなのに相手にはある → 選び間違いかつながっていない。相手を全部消してしまうので止める
        if pair.kind == .mirror, sides[pair.mainSide]!.files.isEmpty, !sides[pair.mainSide.other]!.files.isEmpty {
            throw .mirrorEmpty(label: pair.label(pair.mainSide), path: pair.path(pair.mainSide), other: pair.label(pair.mainSide.other))
        }
        if state.files.count >= emptyMin {
            for side in SideID.allCases where sides[side]!.files.isEmpty {
                throw .empty(label: pair.label(side), path: pair.path(side), before: state.files.count)
            }
        }
        let undecided = Set(state.undecided ?? [])
        let paths = Set(sides[.left]!.files.keys).union(sides[.right]!.files.keys).union(state.files.keys)
        var items: [PlanItem] = []
        let sorted = paths.sorted()
        var lastTold = Date.distantPast
        var skipped = 0
        // 大文字・小文字だけが違う名前は、どちらがどちらか決められないので何もしない（上書きの事故を防ぐ）
        var byLower: [String: [String]] = [:]
        for p in sorted { byLower[p.lowercased(), default: []].append(p) }
        let clashes = byLower.values.filter { $0.count > 1 }.map { $0.sorted() }.sorted { $0[0] < $1[0] }
        let clashSet = Set(clashes.joined())
        for (i, p) in sorted.enumerated() {
            if stop?.isStopped == true { throw .cancelled }
            // 読めなかったフォルダーの中は、あるのか無いのか分からない →「消えた」と見ないよう、何もしない
            if left.inUnreadable(p) || right.inUnreadable(p) {
                skipped += 1
                continue
            }
            if clashSet.contains(p) { continue }
            // 比べている途中（中身を読むと時間がかかる）。知らせるのは 0.2 秒に 1 回まで
            if let progress, Date().timeIntervalSince(lastTold) > 0.2 {
                lastTold = Date()
                progress(.comparing(done: i, total: sorted.count, path: p))
            }
            guard var it = decide(p, sides, state.files[p], first: state.isFirst || undecided.contains(p)) else { continue }
            if case let .ask(q, _) = it.action { it.rule = matchRule(rules, path: p, q: q) }
            items.append(it)
        }
        var plan = Plan(items: items, isFirst: state.isFirst,
                        counts: [.left: sides[.left]!.files.count, .right: sides[.right]!.files.count], sides: sides)
        plan.unreadable = [.left: left.unreadable, .right: right.unreadable].filter { !$0.value.isEmpty }
        plan.skipped = skipped
        plan.caseClash = clashes
        return plan
    }
}

/// 見なおしの進み具合
nonisolated public enum PlanProgress: Sendable, Equatable {
    /// 両側のファイルを数えている（見つけた数、終わったか）
    case scanning(left: Int, right: Int, leftDone: Bool, rightDone: Bool)
    /// 前回と比べている（何個目か・全部で何個か・今のファイル）
    case comparing(done: Int, total: Int, path: String)
}

/// 両側の数をまとめて知らせる（2 つのスレッドから呼ばれる）
nonisolated final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n: [SideID: Int] = [.left: 0, .right: 0]
    private var finished: Set<SideID> = []
    private let progress: (@Sendable (PlanProgress) -> Void)?

    init(_ progress: (@Sendable (PlanProgress) -> Void)?) { self.progress = progress }

    func set(_ side: SideID, _ count: Int) {
        lock.lock(); n[side] = count; let p = snapshot(); lock.unlock()
        progress?(p)
    }

    func done(_ side: SideID) {
        lock.lock(); finished.insert(side); let p = snapshot(); lock.unlock()
        progress?(p)
    }

    private func snapshot() -> PlanProgress {
        .scanning(left: n[.left]!, right: n[.right]!, leftDone: finished.contains(.left), rightDone: finished.contains(.right))
    }
}

/// いちばん近い（深い）フォルダーのルールが勝つ
nonisolated public func matchRule(_ rules: [Rule], path: String, q: Question) -> Rule? {
    rules.filter { r in
        r.q == q && (r.folder.isEmpty || path == r.folder || path.hasPrefix(r.folder + "/"))
    }.max { $0.folder.count < $1.folder.count }
}

nonisolated func isMountPoint(_ path: String) -> Bool {
    var st = stat(), parent = stat()
    guard stat(path, &st) == 0, stat((path as NSString).deletingLastPathComponent, &parent) == 0 else { return false }
    return st.st_dev != parent.st_dev
}
