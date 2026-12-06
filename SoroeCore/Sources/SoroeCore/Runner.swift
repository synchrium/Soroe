//
//  Runner.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  そろえる（Python の試作 CLI の Runner・cmd_run と同じ動き）
//  コピーは一時ファイルに書いて中身を確かめてから入れ替える。上書き・削除の前の版は必ず退避する
//  何をしたかは全部履歴に残す。前回の記録は途中でエラーがあっても保存する
//

import Darwin
import Foundation

/// 古い版のフォルダーの名前（ディスクに残る名前なので訳さない。Windows 版と同じ）
nonisolated public let backupDirName = "_Soroe_古い版"
nonisolated public let massCount = 50       // 消す・上書きがこれ以上なら止める
nonisolated public let massRatio = 0.10     // または、記録している数の 1 割以上（10 個以上のとき）

/// そろえる途中のエラー（そのファイルだけ飛ばして続ける）
nonisolated public enum RunError: Error, Sendable, CustomStringConvertible {
    case io(String, Int32)
    case mismatch(String)
    case exists(String)
    case notAllowed(String)
    case badAnswer(String, String)
    case missing(String)
    /// 見なおしたあとに変わった（古い一覧のまま上書き・削除しない）
    case changedSince(String, String)
    /// コピーしている間に元が書き換わった（使っている途中かもしれない）
    case changedDuring(String)

    public var description: String {
        switch self {
        case let .io(msg, code): code == 0 ? msg : Loc.f("{0}（{1}）", msg, String(cString: strerror(code)))
        case let .mismatch(p): Loc.f("コピーしたものが元と一致しません: {0}", p)
        case let .exists(p): Loc.f("同じ名前が既にあります: {0}", p)
        case let .notAllowed(msg): msg
        case let .badAnswer(p, a): Loc.f("分からない答え {0}: {1}", a, p)
        case let .missing(p): Loc.f("ファイルが見つかりません: {0}", p)
        case let .changedSince(p, label): Loc.f("見なおしたあとに {0} で変わったので、触りませんでした。もう一度見なおしてください: {1}", label, p)
        case let .changedDuring(p): Loc.f("コピーしている間に元が書き換わったので、やめました（アプリで開いたままかもしれません）: {0}", p)
        }
    }
}

/// 実行する前の確かめ：消す・上書きがどれだけあるか
nonisolated public struct RunReview: Sendable {
    /// 実際にやること（飛ばすものは入れない）
    public var count: Int
    /// 消す・上書き（前の版を退避するもの）
    public var risky: Int
    /// 比べる元の数（記録している数・左右の数の大きい方）
    public var total: Int
    /// 記録だけ・今のままだけ（確かめずに進めてよい）
    public var quietOnly: Bool

    /// 思っていたより多くないか、強く確かめるべき
    public var isMass: Bool { risky >= massCount || (risky >= 10 && Double(risky) > Double(total) * massRatio) }

    public var percent: Int { risky * 100 / max(total, 1) }
}

/// やったことの数
nonisolated public struct RunSummary: Sendable {
    public var copy = 0
    public var delete = 0
    public var keep = 0
    public var record = 0
    public var errors: [(path: String, message: String)] = []
    /// 前の版を退避した数と、その場所（「NAS の _Soroe_古い版/2026-11-19_222129」など）
    public var backedUp = 0
    public var backupPlaces: [String] = []
    /// 途中で止めたとき、その理由（あなたが止めた・つながりが切れた）
    public var stopped: String?
    /// そろえたあとの、それぞれの側の数（「そろいました」に出す）
    public var counts: [SideID: Int] = [:]

    public var text: String {
        Loc.f("コピー {0}・削除 {1}・両方残す {2}・記録 {3}・エラー {4}", copy, delete, keep, record, errors.count)
    }
}

/// 「止める」の合図（画面から押す。1 つのファイルを終えたところで止まる）
nonisolated public final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    public init() {}
    public func stop() { lock.lock(); on = true; lock.unlock() }
    public var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return on }
}

/// そろえる進み具合
nonisolated public struct RunProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int
    public var path: String
    /// 今のファイルの、コピーした大きさ・全体の大きさ（大きいファイルのときに出す）
    public var fileDone: Int64 = 0
    public var fileSize: Int64 = 0
    /// 今していること（コピー・確かめ）
    public var step: String = ""
}

/// 一覧と答えから、実際にそろえる
nonisolated public final class Runner {
    public let pair: Pair
    public let store: Store
    public private(set) var state: SyncState
    let sides: [SideID: SideScan]
    let plan: Plan
    let answers: [String: String]
    let stamp = timeText(Date(), "yyyy-MM-dd_HHmmss")
    var done = RunSummary()
    var reason = ""
    /// 画面の「止める」
    public var stopFlag: StopFlag?
    /// 進み具合（裏のスレッドから呼ぶ）
    public var progress: (@Sendable (RunProgress) -> Void)?
    /// 今どこか（大きいファイルの途中経過に使う）
    var current = RunProgress(done: 0, total: 0, path: "")

    /// 大きいファイルの途中経過を知らせる
    func tell(_ step: String, _ done: Int64, _ size: Int64) {
        guard let progress else { return }
        var p = current
        p.step = step
        p.fileDone = done
        p.fileSize = size
        progress(p)
    }

    /// answers は「パス → 答えの記号」。答えが無くてルールで決まっているものはルールの答えを使う
    public init(pair: Pair, plan: Plan, state: SyncState, answers: [String: String] = [:], store: Store) {
        self.pair = pair
        self.plan = plan
        self.state = state
        self.answers = answers
        self.store = store
        self.sides = plan.sides
    }

    /// このファイルの答え（あなたが選んだもの → ルール → 無し）
    func answer(_ it: PlanItem) -> String? { answers[it.path] ?? it.rule?.a }

    /// 実際にやるもの。聞くことで「飛ばす」（または答え無し）は入れない。ただし初回の片方だけは、飛ばしたことを覚えるので入れる
    var work: [PlanItem] {
        plan.items.filter { it in
            guard let q = it.question else { return true }
            let a = answer(it) ?? "s"
            return a != "s" || q == .only
        }
    }

    /// 消す・上書きする（前の版を退避する）かどうか
    func destructive(_ it: PlanItem) -> Bool {
        switch it.action {
        case let .copy(from): return sides[from.other]?.files[it.path] != nil
        case .delete: return true
        case .record, .forget: return false
        case let .ask(q, _):
            switch (q, answer(it) ?? "s") {
            case (.conflict, "l"), (.conflict, "r"), (.conflict, "n"),
                 (.only, "d"), (.gone, "d"), (.overwrite, "o"): return true
            default: return false
            }
        }
    }

    /// 実行する前の確かめ
    public func review() -> RunReview {
        let w = work
        let shown = w.filter { !($0.question != nil && (answer($0) ?? "s") == "s") }
        let quiet = w.allSatisfy { it in
            switch it.action {
            case .record, .forget: true
            case .copy, .delete: false
            case .ask: ["k", "s"].contains(answer(it) ?? "s")
            }
        }
        let total = max(state.files.count, plan.counts[.left] ?? 0, plan.counts[.right] ?? 0, 1)
        return RunReview(count: shown.count, risky: w.filter(destructive).count, total: total, quietOnly: quiet)
    }

    /// そろえる。相手が見つからないときは何もしないで止める。1 つのファイルのエラーは記録して続ける
    @discardableResult
    public func run() throws(PlanStop) -> RunSummary {
        let planner = Planner(pair: pair)
        try planner.checkReachable()
        // 同じ組を 2 か所（アプリを 2 つ・アプリと CLI）で同時にそろえない
        let lock = try store.lockPair(pair.name)
        defer { lock.unlock() }
        let rv = review()
        let items = work
        if !items.isEmpty {
            store.appendLog(pair.name, "同期を始めた", "", Loc.f("{0} 件（消す・上書き {1} 件）", rv.count, rv.risky))
        }
        var lastSave = Date()
        for (i, it) in items.enumerated() {
            current = RunProgress(done: i, total: items.count, path: it.path)
            progress?(current)   // 間引くのは受け取る側で
            if stopFlag?.isStopped == true {
                done.stopped = Loc.f("あなたが止めました（残り {0} 件はそのまま）", items.count - i)
                store.appendLog(pair.name, "止めた", "", Loc.f("残り {0} 件はそのまま", items.count - i))
                break
            }
            do {
                try apply(it)
            } catch {
                let msg = (error as? RunError)?.description ?? error.localizedDescription
                done.errors.append((it.path, msg))
                store.appendLog(pair.name, "エラー", it.path, msg)
                // つながりが切れたなら、残りを 1 つずつ試さずに止める
                do throws(PlanStop) {
                    try planner.checkReachable()
                } catch {
                    done.stopped = Loc.f("{0}（残り {1} 件はそのまま）", error.message, items.count - i - 1)
                    store.appendLog(pair.name, "止めた", "", Loc.f("つながりが切れた。残り {0} 件はそのまま", items.count - i - 1))
                    break
                }
            }
            // 途中で落ちても、そこまでの記録が残るように、ときどき保存する
            if Date().timeIntervalSince(lastSave) > 15 {
                try? store.saveState(pair.name, state)
                lastSave = Date()
            }
        }
        progress?(RunProgress(done: items.count, total: items.count, path: ""))
        for side in SideID.allCases { done.counts[side] = sides[side]!.files.count }
        state.syncedAt = timeText(Date(), "yyyy-MM-dd'T'HH:mm:ss")
        do {
            try store.saveState(pair.name, state)
        } catch {
            done.errors.append(("", Loc.f("前回の記録を保存できませんでした: {0}", error.localizedDescription)))
            store.appendLog(pair.name, "エラー", "", Loc.t("前回の記録を保存できませんでした"))
        }
        if !items.isEmpty {
            store.appendLog(pair.name, done.stopped != nil ? "同期を途中で止めた"
                            : done.errors.isEmpty ? "同期が終わった" : "同期が終わった（エラーあり）", "", done.text)
        }
        return done
    }

    // ---------------------------------------------------------------- 1 つずつ

    func apply(_ it: PlanItem) throws {
        let p = it.path
        let a = answer(it)
        if let q = it.question {
            let key = a ?? "s"
            let who = a == nil ? Loc.t("答え無し") : (answers[p] == nil && it.rule != nil
                ? Loc.f("ルール「{0}」で自動", it.rule!.folder.isEmpty ? Loc.t("全体") : it.rule!.folder) : Loc.t("あなたが選んだ"))
            reason = Loc.f("（{0} → {1}、{2}）", it.why, pair.answerText(q, on: it.on, key: key), who)
            if key == "s" || key == "k" {
                store.appendLog(pair.name, key == "s" ? "飛ばした" : "今のままにした", p,
                                String(reason.dropFirst().dropLast()))
            }
        } else {
            reason = Loc.f("（{0}）", it.why)
        }

        var und = state.undecided ?? []
        defer { state.undecided = und.isEmpty && state.undecided == nil ? nil : und }
        if it.question == .only {
            if (a ?? "s") == "s" {
                if !und.contains(p) { und.append(p) }
                return
            }
            und.removeAll { $0 == p }
        }

        switch it.action {
        case let .copy(from): return try doCopy(from, p)
        case let .delete(on): return try doDelete(on, p)
        case .record: return try accept(p)
        case .forget:
            state.files[p] = nil
            return
        case let .ask(q, on):
            guard let a, a != "s" else { return }
            guard pair.answers(q, on: on).contains(where: { $0.key == a }) else {
                if a == "d" { throw RunError.notAllowed(Loc.f("消さない設定の側です: {0}", p)) }
                throw RunError.badAnswer(p, a)
            }
            let L = sides[.left]!, R = sides[.right]!
            func newer() -> SideID { (L.files[p]?.mtime ?? 0) >= (R.files[p]?.mtime ?? 0) ? .left : .right }
            switch (q, a) {
            case (.conflict, "l"): try doCopy(.left, p)
            case (.conflict, "r"): try doCopy(.right, p)
            case (.conflict, "n"): try doCopy(newer(), p)
            case (.conflict, "b"): try keepBoth(p, winner: newer())
            case (.only, "c"): try doCopy(on!, p)
            case (.only, "d"): try doDelete(on!, p)
            case (.gone, "d"): try doDelete(on!.other, p)
            case (.gone, "r"): try doCopy(on!.other, p)
            case (.overwrite, "o"): try doCopy(pair.mainSide.other, p)
            case (.overwrite, "k"): try accept(p)
            case (.overwrite, "b"): try keepBoth(p, winner: pair.mainSide.other, altToOther: false)
            default: throw RunError.badAnswer(p, a)
            }
        }
    }

    // ---------------------------------------------------------------- ファイルを動かす

    /// 記録に書く短い場所：「Mac の _Soroe_古い版/…」
    func whereText(_ side: SideID, _ path: String) -> String {
        let root = pair.path(side)
        if path.hasPrefix(root + "/") { return Loc.f("{0} の {1}", pair.label(side), path.dropFirst(root.count + 1)) }
        return path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// 見なおしたときから変わっていないか確かめる（変わっていたら触らない）。
    /// 見なおしで無かったものは、今も無いこと
    func ensureUnchanged(_ side: SideID, _ p: String) throws {
        let S = sides[side]!
        guard let f = S.files[p] else {
            if FileManager.default.fileExists(atPath: S.target(p)) { throw RunError.changedSince(p, pair.label(side)) }
            return
        }
        guard let st = try? fileStat(S.fullPath(p)!) else { throw RunError.changedSince(p, pair.label(side)) }
        if st.size != f.size || abs(st.mtime - f.mtime) > 0.01 { throw RunError.changedSince(p, pair.label(side)) }
    }

    /// 上書き・削除の前の版を退避する（その側の _Soroe_古い版、または自分の PC）
    func backup(_ side: SideID, _ p: String) throws -> String {
        let S = sides[side]!
        guard let src = S.fullPath(p), let real = S.files[p]?.real else { throw RunError.missing(p) }
        let fm = FileManager.default
        if pair.backup == "local" {
            let dst = [store.home, "backups", pair.name, stamp, pair.label(side), p]
                .reduce("") { $0.isEmpty ? $1 : ($0 as NSString).appendingPathComponent($1) }
            try fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.copyItem(atPath: src, toPath: dst)
            guard let want = S.sha(p), try sha256(path: dst) == want else { throw RunError.mismatch(dst) }
            try fm.removeItem(atPath: src)
            noteBackup(([store.home, "backups", pair.name, stamp] as [String])
                .reduce("") { $0.isEmpty ? $1 : ($0 as NSString).appendingPathComponent($1) }
                .replacingOccurrences(of: NSHomeDirectory(), with: "~"))
            return dst
        }
        let dst = ((pair.path(side) as NSString).appendingPathComponent(backupDirName) as NSString)
            .appendingPathComponent(stamp + "/" + real)
        try fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard Darwin.rename(src, dst) == 0 else { throw RunError.io(Loc.f("退避できませんでした: {0}", p), errno) }
        noteBackup(Loc.f("{0} の {1}/{2}", pair.label(side), backupDirName, stamp))
        return dst
    }

    func noteBackup(_ place: String) {
        done.backedUp += 1
        if !done.backupPlaces.contains(place) { done.backupPlaces.append(place) }
    }

    /// 一時ファイルに書く → 中身を確かめる → 日時を付ける → 前の版を退避 → 入れ替える
    func copy(_ from: SideID, _ p: String, destName: String? = nil) throws -> (target: String, digest: String) {
        let to = from.other
        // ミラーの正には何も書かない（どんな答え・ルールでも）
        guard pair.canWrite(to) else { throw RunError.notAllowed(Loc.f("{0} は正なので書きません: {1}", pair.label(to), p)) }
        let S = sides[from]!, D = sides[to]!
        guard let src = S.fullPath(p) else { throw RunError.missing(p) }
        // 元も行き先も、見なおしたときのままか（別名で残すときの行き先は、空いている名前を選んである）
        try ensureUnchanged(from, p)
        if destName == nil { try ensureUnchanged(to, p) }
        let before = try fileStat(src)
        let target = destName.map {
            (D.realDir((p as NSString).deletingLastPathComponent) as NSString).appendingPathComponent($0)
        } ?? D.target(p)
        let dir = (target as NSString).deletingLastPathComponent
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tmp = (dir as NSString).appendingPathComponent(".soroe-tmp-\(getpid())-\((target as NSString).lastPathComponent)")
        var placed = false
        defer { if !placed { try? fm.removeItem(atPath: tmp) } }

        let digest = try copyHashing(src, to: tmp) { done in self.tell(Loc.t("コピー"), done, before.size) }
        let after = try fileStat(src)
        if after.size != before.size || after.mtime != before.mtime { throw RunError.changedDuring(p) }
        let srcTime = after.mtime
        try setMtime(tmp, srcTime)                      // ファイルを閉じたあとで日時を付ける
        guard try sha256(path: tmp, onRead: { done in self.tell(Loc.t("確かめ"), done, before.size) }) == digest else {
            throw RunError.mismatch(target)
        }
        var bk: String?
        if destName == nil, D.files[p] != nil, !pair.keepsNoBackup { bk = try backup(to, p) }
        guard Darwin.rename(tmp, target) == 0 else { throw RunError.io(Loc.f("入れ替えられませんでした: {0}", p), errno) }
        placed = true
        if abs(try fileStat(target).mtime - srcTime) > mtimeSlack { try setMtime(target, srcTime) }
        store.appendLog(pair.name, "コピー", p, "\(pair.label(from)) → \(pair.label(to))"
            + (bk.map { Loc.f("、前の版は {0}", whereText(to, $0)) } ?? "") + reason)
        done.copy += 1
        return (target, digest)
    }

    /// 前回の状態として、左右それぞれのサイズ・日時・中身（分かっていれば）を覚える
    func remember(_ p: String) throws {
        // 見なおしで調べた大きさ・日時を使う（コピーしたものは refresh で書き直してある）。
        // NAS へ 1 個ずつ聞き直すと 7,700 個で 3 分かかったため。調べたあとに変わったものは、次の見なおしで「変わった」と分かる
        func rec(_ side: SideID) throws -> SideRecord {
            let S = sides[side]!
            if let f = S.files[p] { return SideRecord(size: f.size, m: f.mtime, sha: S.knownSha(p)) }
            let st = try fileStat(S.target(p))
            return SideRecord(size: st.size, m: st.mtime, sha: S.knownSha(p))
        }
        state.files[p] = Recorded(left: try rec(.left), right: try rec(.right))
    }

    func doCopy(_ from: SideID, _ p: String) throws {
        let (target, digest) = try copy(from, p)
        try sides[from.other]!.refresh(p, at: target)
        sides[.left]!.setSha(p, digest)
        sides[.right]!.setSha(p, digest)
        try remember(p)
    }

    func doDelete(_ side: SideID, _ p: String) throws {
        guard pair.canDelete(side) else { throw RunError.notAllowed(Loc.f("{0} では消さない設定です: {1}", pair.label(side), p)) }
        try ensureUnchanged(side, p)
        if pair.keepsNoBackup {
            guard let full = sides[side]!.fullPath(p) else { throw RunError.missing(p) }
            try FileManager.default.removeItem(atPath: full)
            sides[side]!.drop(p)
            state.files[p] = nil
            store.appendLog(pair.name, "削除", p, Loc.f("{0} から（古い版は残さない設定）", pair.label(side)) + reason)
            done.delete += 1
            return
        }
        let bk = try backup(side, p)
        sides[side]!.drop(p)
        state.files[p] = nil
        store.appendLog(pair.name, "削除", p, Loc.f("{0} から、古い版は {1}", pair.label(side), whereText(side, bk)) + reason)
        done.delete += 1
    }

    /// 勝った方を元の名前に、負けた方は「名前 (Mac 2026-11-18).拡張子」で両側に残す
    func keepBoth(_ p: String, winner: SideID, altToOther: Bool = true) throws {
        let loser = winner.other
        let LS = sides[loser]!
        guard let ent = LS.files[p], let src = LS.fullPath(p) else { throw RunError.missing(p) }
        try ensureUnchanged(loser, p)
        try ensureUnchanged(winner, p)
        let (stem, ext) = splitExt((p as NSString).lastPathComponent)
        let day = timeText(Date(timeIntervalSince1970: ent.mtime), "yyyy-MM-dd")
        let dir = (p as NSString).deletingLastPathComponent
        // 同じ日に同じファイルで 2 回「両方残す」と名前がぶつかるので、両側で空いている名前になるまで番号を足す
        //「名前 (Mac 2026-11-19).拡張子」→「名前 (Mac 2026-11-19 2).拡張子」→ …
        var alt = "", altP = "", altFull = ""
        for n in 1...999 {
            alt = "\(stem) (\(pair.label(loser)) \(day)\(n == 1 ? "" : " \(n)"))\(ext)"
            altP = dir.isEmpty ? alt : dir + "/" + alt
            altFull = ((src as NSString).deletingLastPathComponent as NSString).appendingPathComponent(alt)
            let fm = FileManager.default
            if !fm.fileExists(atPath: altFull), !fm.fileExists(atPath: sides[winner]!.target(altP)),
               LS.files[altP] == nil, sides[winner]!.files[altP] == nil { break }
            if n == 999 { throw RunError.exists(altFull) }
        }
        guard Darwin.rename(src, altFull) == 0 else { throw RunError.io(Loc.f("名前を変えられませんでした: {0}", p), errno) }
        LS.drop(p)
        try LS.refresh(altP, at: altFull)
        store.appendLog(pair.name, "別名で残す", p, Loc.f("{0} の版を {1}", pair.label(loser), alt) + reason)
        try doCopy(winner, p)                     // 勝った方を相手へ
        if altToOther { try doCopy(loser, altP) } // 別名の版も相手へ（足すだけのときは正の側だけに残す）
        done.keep += 1
    }

    func accept(_ p: String) throws {
        try remember(p)
        done.record += 1
    }
}

/// 「a.tar.gz」→（"a.tar", ".gz"）、「.bashrc」→（".bashrc", ""）。Python の os.path.splitext と同じ
nonisolated func splitExt(_ name: String) -> (String, String) {
    let body = name.drop { $0 == "." }
    guard let dot = body.lastIndex(of: "."), dot != body.startIndex else { return (name, "") }
    return (String(name[..<dot]), String(name[dot...]))
}

/// 読みながら SHA-256 を計算して書く。最後にディスクへ書き切る
nonisolated func copyHashing(_ src: String, to dst: String, onWrite: ((Int64) -> Void)? = nil) throws -> String {
    let fm = FileManager.default
    guard fm.createFile(atPath: dst, contents: nil) else { throw RunError.io(Loc.f("書けませんでした: {0}", dst), errno) }
    let input = try FileHandle(forReadingFrom: URL(fileURLWithPath: src))
    defer { try? input.close() }
    let output = try FileHandle(forWritingTo: URL(fileURLWithPath: dst))
    var hasher = SHA256Stream()
    do {
        // 1 MB ごとに手放す（Scanner の sha256 と同じ理由）
        var written: Int64 = 0
        while try autoreleasepool(invoking: {
            guard let data = try input.read(upToCount: 1 << 20), !data.isEmpty else { return false }
            hasher.update(data)
            try output.write(contentsOf: data)
            written += Int64(data.count)
            onWrite?(written)
            return true
        }) {}
        try output.synchronize()
        try output.close()
    } catch {
        try? output.close()
        throw error
    }
    return hasher.hex
}

nonisolated func setMtime(_ path: String, _ t: Double) throws {
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: t)], ofItemAtPath: path)
}
