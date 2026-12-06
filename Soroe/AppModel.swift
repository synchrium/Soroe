//
//  AppModel.swift
//  Soroe
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  画面の状態。組・前回の記録・ルールは CLI と同じ場所から読み書きする
//  そろえる流れ：「そろえる」→ 聞くことをカードで 1 枚ずつ → やることの確かめ → そろえる → そろいました
//

import Foundation
import Observation
import AppKit
import UserNotifications

/// 知らせを間引く（裏のスレッドから呼ぶ）
nonisolated final class Throttle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    private let seconds: Double
    init(seconds: Double) { self.seconds = seconds }
    func pass(final: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard final || Date().timeIntervalSince(last) >= seconds else { return false }
        last = Date()
        return true
    }
}

/// 左の一覧に出す、組ごとの状態
nonisolated enum PairStatus: Equatable, Sendable {
    case checking
    /// そろっている（記録だけのものは数えない）
    case synced
    /// 自動でやることがある
    case todo(Int)
    /// 聞くことがある
    case ask(Int)
    /// まだ一度もそろえていない
    case first
    /// 止まった（NAS がつながっていないなど）
    case stopped(String)
    /// 閉じておくアプリが起動していたので、見なおさなかった
    case skipped(String)

    init(_ plan: Plan) {
        if !plan.asks.isEmpty { self = .ask(plan.asks.count) }
        else if plan.isFirst { self = .first }
        else if !(plan.copies.isEmpty && plan.deletes.isEmpty && plan.byRule.isEmpty) { self = .todo(plan.copies.count + plan.deletes.count + plan.byRule.count) }
        else { self = .synced }
    }
}

/// 閉じておくアプリが起動しているときの知らせ
struct AppsWarning {
    enum Then { case check, sync }
    let pairName: String
    let apps: [String]
    let then: Then
}

@Observable
final class AppModel {
    let store = Store()
    var pairs: [Pair] = []
    var selected: String?
    var plan: Plan?
    var stop: String?
    /// 止まった理由が「待っている」（閉じておくアプリが起動中）か。エラーは赤、待っているのはオレンジで出す
    var stopIsWait = false
    /// 閉じておくアプリが起動しているときの知らせ（出しているとき）
    var appsWarning: AppsWarning?
    var loadError: String?
    var checking = false
    /// 組ごとの状態（左の一覧のアイコン）
    var statuses: [String: PairStatus] = [:]
    /// ほかの組をまとめて見なおした時刻（アプリに戻ってきたときに、古ければもう一度）
    var othersCheckedAt = Date.distantPast
    private var checkingOthers = false
    /// 見なおしの進み具合（見なおしている間だけ）
    var progress: PlanProgress?
    /// 見なおしを始めたとき（経った時間を出す）
    var checkStarted = Date()
    /// 前回の見なおしで数えたファイルの数（組の名前 → 左右）。進み具合のバーの目安にする
    var lastCounts: [String: [SideID: Int]] = [:]
    var syncedAt: String?
    var log: [LogLine] = []

    // ---------------------------------------------------------------- そろえる流れ

    /// 聞くことへの答え（パス → 記号）
    var answers: [String: String] = [:]
    /// カードを出しているとき、何枚目か（plan.asks の番号）
    var cardIndex: Int?
    /// やることの確かめ（出しているとき）
    var review: RunReview?
    var running = false
    /// そろえる進み具合
    var runProgress: RunProgress?
    /// 見なおし・そろえるを止める合図
    private var stopFlag: StopFlag?
    var stopping = false

    /// 「止める」：見なおしならすぐ、そろえるなら今のファイルを終えたところで止まる
    func stopWork() {
        stopFlag?.stop()
        stopping = true
    }
    /// 終わったときの結果（「そろいました」を出す）
    var result: RunSummary?
    var runError: String?
    /// そろえ終わったときのこと（「そろいました」の画面に出す）
    var resultAt = Date()
    var resultSeconds = 0.0
    /// 今回の「そろえる」で作ったルールの数
    var rulesMade = 0
    /// この組のルール（ルールの木に出す）
    var rules: [Rule] = []
    var showRules = false
    var showBackups = false
    var showHistory = false
    /// 設定（⌘,）。別の窓にすると本体の後ろに回って迷子になるので、メインの窓のシートにする
    var showSettings = false

    var pair: Pair? { pairs.first { $0.name == selected } }

    /// まだ答えていない聞くこと（ルールで決まったものは入れない）
    var asks: [PlanItem] { plan?.asks ?? [] }

    var currentCard: PlanItem? { cardIndex.flatMap { asks.indices.contains($0) ? asks[$0] : nil } }

    // ---------------------------------------------------------------- 新しい版のお知らせ

    /// 出ている新しい版（知らせるとき）
    var update: UpdateInfo?

    /// 起動したとき・アプリに戻ってきたとき：設定がオンで、前に確かめてから 1 日たっていれば GitHub に聞く
    func checkForUpdate() {
        let d = UserDefaults.standard
        guard d.object(forKey: "checkUpdates") as? Bool ?? true,
              UpdateCheck.isDue(lastChecked: d.object(forKey: "updateCheckedAt") as? Date) else { return }
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        Task {
            let found = await UpdateCheck.fetch(owner: "synchrium", repo: "Soroe", appName: "Soroe", current: current)
            d.set(Date(), forKey: "updateCheckedAt")
            if let found, found.version != d.string(forKey: "skippedVersion") { update = found }
        }
    }

    /// 「この版は知らせない」
    func skipUpdate() {
        if let v = update?.version { UserDefaults.standard.set(v, forKey: "skippedVersion") }
        update = nil
    }

    /// 並べ替えた順（この Mac の設定。無い組は後ろに）
    static let orderKey = "pairOrder"

    func reload() {
        do {
            let order = UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []
            // 並べ替えた順に。無いものは後ろに、元の順のまま
            pairs = try store.pairs().enumerated().sorted { a, b in
                let i = order.firstIndex(of: a.element.name) ?? Int.max, j = order.firstIndex(of: b.element.name) ?? Int.max
                return i != j ? i < j : a.offset < b.offset
            }.map(\.element)
            loadError = nil
        } catch {
            loadError = Loc.f("組の一覧を読めませんでした: {0}", error.localizedDescription)
        }
        // 起動したときは何も選ばない（ホーム）。選んでいた組が無くなったときも選ばない
        // （前は最初の組を選んで、すぐ見なおしていた。Windows 版と同じ）
        if selected != nil, pair == nil { selected = nil }
        for name in statuses.keys where !pairs.contains(where: { $0.name == name }) { statuses[name] = nil }
        refreshHome()
        check()
        // ほかの組は勝手に見なおさない（ドライブ・NAS につながっていないこともあるので、ホームの「すべて見なおす」を押したときだけ）
    }

    // ---------------------------------------------------------------- ホーム（どの組も選んでいないとき）

    /// 組ごとの前回そろえた日時と結果（履歴から読むだけ）
    var lastSynced: [String: (at: String?, result: String?)] = [:]
    /// ホームの「すべて見なおす」の途中
    var checkingAll: Bool { checkingOthers }

    func refreshHome() {
        for p in pairs {
            lastSynced[p.name] = ((try? store.state(p.name))?.syncedAt,
                                  store.log(p.name, limit: 400).first { $0.what.hasPrefix("同期が終わった") }?.detail)
        }
    }

    /// 選ぶのをやめてホームへ（Esc）。見なおしの途中なら止める。そろえている途中は何もしない
    func deselect() {
        guard selected != nil, !running else { return }
        if checking, let s = selected {
            stopFlag?.stop()
            statuses[s] = nil
        }
        checking = false
        stopping = false
        progress = nil
        selected = nil
    }

    /// Esc を見張る（メニューの Esc は Mac では届かないので、キーを直接見る）。
    /// メインの窓が前にあって、シート（設定・カードなど）を出していないときだけ。文字を入力しているときは何もしない
    private var escMonitor: Any?

    func installEscKey() {
        guard escMonitor == nil else { return }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let w = event.window, w.attachedSheet == nil, w.sheetParent == nil, !(w.firstResponder is NSText),
                  self.selected != nil, !self.running else { return event }
            self.deselect()
            return nil
        }
    }

    /// 左の一覧の並べ替え（ドラッグ）。並びはこの Mac の設定に覚える
    func movePairs(from: IndexSet, to: Int) {
        var list = pairs
        let moving = from.map { list[$0] }
        for i in from.sorted(by: >) { list.remove(at: i) }
        let at = to - from.filter { $0 < to }.count
        list.insert(contentsOf: moving, at: max(0, min(at, list.count)))
        pairs = list
        UserDefaults.standard.set(list.map(\.name), forKey: Self.orderKey)
    }

    /// 組を 1 つずつ裏で見なおして、左の一覧とホームの状態を出す（何も変えない）。ホームの「すべて見なおす」で。
    /// 一度もそろえていない組は、中身を全部読むことになるので見なおさずに「初めて」と出すだけ
    func checkOthers() {
        guard !checkingOthers else { return }
        checkingOthers = true
        othersCheckedAt = Date()
        let store = store
        Task {
            for pair in pairs where pair.name != selected {
                guard let state = try? store.state(pair.name), !state.isFirst else {
                    statuses[pair.name] = .first
                    continue
                }
                // 閉じておくアプリが起動している組は飛ばす（開いたままだと数が変わり続けるので）
                let apps = RunningApps.running(pair.closeApps)
                if !apps.isEmpty {
                    statuses[pair.name] = .skipped(Loc.f("{0} が起動しているので、見なおしていません", RunningApps.displayNames(apps)))
                    continue
                }
                statuses[pair.name] = .checking
                let rules = (try? store.rules(pair.name)) ?? []
                let result = await Task.detached(priority: .utility) { () -> PairStatus in
                    do throws(PlanStop) {
                        return PairStatus(try Planner(pair: pair).plan(state: state, rules: rules))
                    } catch {
                        return .stopped(error.message)
                    }
                }.value
                // その間に選ばれて、そちらで見なおしたなら上書きしない
                if pair.name != selected || statuses[pair.name] == .checking { statuses[pair.name] = result }
            }
            checkingOthers = false
        }
    }

    /// アプリに戻ってきたとき。勝手に見なおさない（Windows 版と同じ）
    func becameActive() {}

    /// 閉じておくアプリが起動しているか。していれば知らせて true（then は「このまま続ける」を押したときにすること）
    private func warnIfAppsRunning(_ pair: Pair, then: AppsWarning.Then) -> Bool {
        let apps = RunningApps.running(pair.closeApps)
        guard !apps.isEmpty else { return false }
        appsWarning = AppsWarning(pairName: pair.name, apps: apps, then: then)
        return true
    }

    /// 知らせで「このまま続ける」を押した
    func continueAnyway() {
        guard let w = appsWarning else { return }
        appsWarning = nil
        guard w.pairName == selected else { return }
        switch w.then {
        case .check: check(force: true)
        case .sync: startSync(force: true)
        }
    }

    /// 両側を調べて一覧を作る（何も変えない）。大きいフォルダーでも画面が止まらないよう裏で。
    /// 閉じておくアプリが起動していたら、見なおさずに知らせる（開いたままだと数が変わり続ける）。force なら知らせずに見なおす
    func check(force: Bool = false) {
        guard let pair else { plan = nil; return }
        let store = store
        stopIsWait = false
        if !force, warnIfAppsRunning(pair, then: .check) {
            // 組は開くが見なおさない。「やめる」のあとも、なぜ見なおしていないかが分かるように
            stopFlag = nil
            checking = false
            progress = nil
            answers = [:]
            cardIndex = nil
            review = nil
            plan = nil
            log = store.log(pair.name)
            syncedAt = (try? store.state(pair.name))?.syncedAt
            rules = (try? store.rules(pair.name)) ?? []
            let names = RunningApps.displayNames(RunningApps.running(pair.closeApps))
            stop = Loc.f("{0} が起動しているので、まだ見なおしていません。終了してから「見なおす」を押してください。", names)
            stopIsWait = true
            statuses[pair.name] = .skipped(Loc.f("{0} が起動しているので、見なおしていません", names))
            return
        }
        checking = true
        statuses[pair.name] = .checking
        progress = nil
        stopping = false
        let flag = StopFlag()
        stopFlag = flag
        checkStarted = Date()
        if lastCounts[pair.name] == nil, let n = (try? store.state(pair.name))?.files.count, n > 0 {
            lastCounts[pair.name] = [.left: n, .right: n]   // 初めて見なおすときは、前回の記録の数を目安に
        }
        stop = nil
        answers = [:]
        cardIndex = nil
        review = nil
        log = store.log(pair.name)
        syncedAt = (try? store.state(pair.name))?.syncedAt
        rules = (try? store.rules(pair.name)) ?? []
        Task {
            let result = await Task.detached { () -> Result<Plan, PlanStop> in
                let state = (try? store.state(pair.name)) ?? SyncState()
                let rules = (try? store.rules(pair.name)) ?? []
                do throws(PlanStop) {
                    return .success(try Planner(pair: pair).plan(state: state, rules: rules, progress: { p in
                        Task { @MainActor in
                            // 遅れて届いたものが、終わったあとの画面を上書きしないように
                            if self.checking, self.selected == pair.name { self.progress = p }
                        }
                    }, stop: flag))
                } catch {
                    return .failure(error)
                }
            }.value
            // 別の組を選んで見なおしが始まっていたら、こちらの結果は捨てる
            guard pair.name == self.selected, self.stopFlag === flag else { return }
            stopping = false
            switch result {
            case let .success(p):
                plan = p
                lastCounts[pair.name] = p.counts
                statuses[pair.name] = PairStatus(p)
            case let .failure(s):
                plan = nil
                stop = s.message
                statuses[pair.name] = .stopped(s.message)
            }
            checking = false
            progress = nil
        }
    }

    /// 「そろえる」：聞くことがあればカードから、無ければすぐ確かめへ。
    /// 閉じておくアプリが起動していたら、そろえる前に知らせる（書きかけのファイルを写さないように）
    func startSync(force: Bool = false) {
        if !force, let pair, warnIfAppsRunning(pair, then: .sync) { return }
        result = nil
        runError = nil
        rulesMade = 0
        if let i = asks.firstIndex(where: { answers[$0.path] == nil }) {
            cardIndex = i
        } else {
            confirm()
        }
    }

    /// カードで答えた。remember があれば「今後もこうする」でルールにして、残りの同じ場面にも当てる
    func answer(_ item: PlanItem, key: String, ruleFolder: String?) {
        answers[item.path] = key
        if let pair, let folder = ruleFolder, key != "s", let q = item.question {
            do {
                let r = try store.addRule(pair: pair, item: item, answer: key, folder: folder)
                applyRule(r, after: item, q: q)
                rulesMade += 1
                log = store.log(pair.name)
            } catch {
                runError = Loc.f("ルールを保存できませんでした: {0}", error.localizedDescription)
            }
        }
        next()
    }

    /// 作ったルールを、まだ答えていない同じ場面のものに当てる（選べない答えになるものには当てない）
    func applyRule(_ r: Rule, after item: PlanItem, q: Question) {
        guard var plan, let pair else { return }
        for i in plan.items.indices {
            let it = plan.items[i]
            guard it.path != item.path, it.rule == nil, answers[it.path] == nil,
                  matchRule([r], path: it.path, q: q) != nil,
                  pair.answers(q, on: it.on).contains(where: { $0.key == r.a }) else { continue }
            plan.items[i].rule = r
        }
        self.plan = plan
    }

    /// 次のまだ答えていないカードへ。全部答えたら確かめへ
    func next() {
        if let i = asks.firstIndex(where: { answers[$0.path] == nil }) {
            cardIndex = i
        } else {
            cardIndex = nil
            // カードの画面が閉じきってから確かめを出す（重なると出ないことがある）
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                confirm()
            }
        }
    }

    func back() {
        guard let i = cardIndex, i > 0 else { return }
        answers[asks[i - 1].path] = nil
        cardIndex = i - 1
    }

    func cancelCards() {
        cardIndex = nil
    }

    func runner() -> Runner? {
        guard let pair, let plan else { return nil }
        let state = (try? store.state(pair.name)) ?? SyncState()
        return Runner(pair: pair, plan: plan, state: state, answers: answers, store: store)
    }

    /// やることの確かめ。記録だけ・今のままだけなら聞かずに進める（CLI と同じ）
    func confirm() {
        guard let rv = runner()?.review() else { return }
        if rv.quietOnly && !rv.isMass {
            run()
        } else {
            review = rv
        }
    }

    /// そろえる（裏で）。終わったら一覧を作り直す
    func run() {
        guard let pair, let plan else { return }
        let store = store, answers = answers
        review = nil
        running = true
        runProgress = nil
        stopping = false
        let flag = StopFlag()
        stopFlag = flag
        let started = Date()
        Task {
            let outcome = await Task.detached { () -> Result<RunSummary, PlanStop> in
                let state = (try? store.state(pair.name)) ?? SyncState()
                let r = Runner(pair: pair, plan: plan, state: state, answers: answers, store: store)
                r.stopFlag = flag
                let gate = Throttle(seconds: 0.1)
                r.progress = { p in
                    guard gate.pass(final: p.done == p.total || p.step.isEmpty && p.fileSize == 0 && p.done == 0) else { return }
                    Task { @MainActor in if self.running { self.runProgress = p } }
                }
                do throws(PlanStop) { return .success(try r.run()) } catch { return .failure(error) }
            }.value
            running = false
            runProgress = nil
            stopping = false
            resultAt = Date()
            resultSeconds = resultAt.timeIntervalSince(started)
            switch outcome {
            case let .success(sum):
                result = sum
                notifyDone(pair, sum, seconds: resultSeconds)
            case let .failure(s): runError = s.message
            }
            refreshHome()
            // 「このまま続ける」でそろえたあとなので、もう一度は聞かない
            if pair.name == selected { check(force: true) }
        }
    }

    /// そろえ終わったとき、ほかのアプリを使っていたら通知で知らせる（長くかかったときに気づけるように）
    func notifyDone(_ pair: Pair, _ sum: RunSummary, seconds: Double) {
        guard !NSApp.isActive else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let c = UNMutableNotificationContent()
            c.title = sum.stopped != nil ? Loc.f("{0}：途中で止めました", pair.name)
                : sum.errors.isEmpty ? Loc.f("{0}：そろいました", pair.name) : Loc.f("{0}：終わりました（エラーあり）", pair.name)
            c.body = sum.text
            c.sound = .default
            center.add(UNNotificationRequest(identifier: "done-\(pair.name)-\(Date().timeIntervalSince1970)", content: c, trigger: nil))
        }
    }

    /// 確かめで止めた（何も変えない）
    func cancelRun(reason: String) {
        if let pair, let rv = review {
            store.appendLog(pair.name, "中止", "", rv.isMass ? Loc.f("消す・上書きが {0} 件で多いので止めた", rv.risky) : reason)
            log = store.log(pair.name)
        }
        review = nil
    }

    /// ルールを消す（ルールの木から）。一覧も作り直す
    func removeRule(_ r: Rule) {
        guard let pair else { return }
        do {
            try store.removeRule(pair: pair, r)
        } catch {
            runError = Loc.f("ルールを消せませんでした: {0}", error.localizedDescription)
        }
        check()
    }

    // ---------------------------------------------------------------- 組を作る・外す

    var showNewPair = false
    /// 設定を変えている組
    var pairToEdit: Pair?

    func updatePair(_ oldName: String, _ p: Pair) {
        do {
            try store.updatePair(oldName, p)
            pairToEdit = nil
            // 名前を変えたら、並び順の名前も付け替える
            var order = UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []
            if oldName != p.name, let i = order.firstIndex(of: oldName) {
                order[i] = p.name
                UserDefaults.standard.set(order, forKey: Self.orderKey)
            }
            if selected == oldName { selected = p.name }
            statuses[oldName] = nil
            lastCounts[oldName] = nil
            reload()
        } catch {
            loadError = Loc.f("組の設定を変えられませんでした: {0}", (error as? RunError)?.description ?? error.localizedDescription)
        }
    }
    /// 外すかどうか確かめている組
    var pairToRemove: String?

    func createPair(_ p: Pair) {
        do {
            try store.addPair(p)
            showNewPair = false
            selected = p.name
            reload()
        } catch {
            loadError = Loc.f("組を作れませんでした: {0}", (error as? RunError)?.description ?? error.localizedDescription)
        }
    }

    func removePair(_ name: String) {
        do {
            try store.removePair(name)
        } catch {
            loadError = Loc.f("組を外せませんでした: {0}", error.localizedDescription)
        }
        pairToRemove = nil
        if selected == name { selected = nil }
        reload()
    }
}
