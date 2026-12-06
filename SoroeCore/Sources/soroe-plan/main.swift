//
//  main.swift
//  soroe-plan
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  確かめ用：Swift の SoroeCore で組の一覧を作って出す。Python の `soroe.py check` と見比べる
//  使い方: swift run soroe-plan 組の名前                       見るだけ（何も変えない）
//          swift run soroe-plan 組の名前 --run [パス=記号 …]   そろえる（答えの無い聞くことは飛ばす、ルールは使う）
//  SOROE_HOME でお試し場の設定も読める
//

import Foundation
import SoroeCore

let args = Array(CommandLine.arguments.dropFirst())
guard let name = args.first else {
    print("使い方: soroe-plan 組の名前 [--run [パス=記号 …]]")
    exit(2)
}
let doRun = args.contains("--run")
var answers: [String: String] = [:]
for a in args.dropFirst() where a != "--run" {
    guard let eq = a.lastIndex(of: "=") else { print("答えは パス=記号 の形で: \(a)"); exit(2) }
    answers[nfc(String(a[..<eq]))] = String(a[a.index(after: eq)...])
}
let store = Store()
do {
    guard let pair = try store.pairs().first(where: { $0.name == name }) else {
        print("「\(name)」という組はありません（\(store.home)）")
        exit(1)
    }
    let state = try store.state(name)
    let plan = try Planner(pair: pair).plan(state: state, rules: try store.rules(name))
    print("組「\(pair.name)」（\(pair.kind.label)）  \(pair.label(.left)) \(plan.counts[.left] ?? 0) 個 ⇄ \(pair.label(.right)) \(plan.counts[.right] ?? 0) 個")
    if plan.isFirst { print("※ 初めての同期") }
    if plan.items.isEmpty { print("✓ そろっています") }
    for it in plan.items {
        let what: String
        switch it.action {
        case let .copy(from): what = "→ \(pair.label(from.other)) へコピー"
        case .record: what = "記録だけ"
        case .forget: what = "記録から外す"
        case let .delete(on): what = "\(pair.label(on)) から消す"
        case let .ask(q, _): what = it.rule.map { "ルール「\($0.folder.isEmpty ? "全体" : $0.folder)」(\($0.a))" } ?? "聞く（\(q.label)）"
        }
        print("  \(what)  \(it.path)  （\(it.why)）")
    }
    if doRun {
        let runner = Runner(pair: pair, plan: plan, state: state, answers: answers, store: store)
        let rv = runner.review()
        print("\n■ これからやること：\(rv.count) 件（うち消す・上書き \(rv.risky) 件）")
        if rv.isMass {
            print("⚠ 消す・上書きが \(rv.risky) 件（記録している \(rv.total) 個の \(rv.percent)%）。確かめ用なので止めます")
            exit(1)
        }
        let sum = try runner.run()
        for e in sum.errors { print("  ✗ \(e.path): \(e.message)") }
        print(sum.errors.isEmpty ? "✓ そろいました：\(sum.text)" : "△ 終わりました（エラーあり）：\(sum.text)")
    }
} catch let stop as PlanStop {
    print(stop.message)
    exit(1)
} catch {
    print("読めませんでした: \(error)")
    exit(1)
}
