//
//  PlannerTests.swift
//  SoroeCoreTests
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  Python の試作 CLI のテスト（cli/tests/test_soroe.py）と同じ場面で、Swift の判断が同じになるかを確かめる
//  毎回、一時フォルダーに client（Mac 役）と server（NAS 役）を作る
//

import Foundation
import Testing
@testable import SoroeCore

final class Sandbox {
    let root: String
    let mac: String
    let nas: String

    init() throws {
        Loc.use("ja")   // テストは日本語の文で確かめる（この Mac の言語に左右されないように）
        root = (NSTemporaryDirectory() as NSString).appendingPathComponent("soroe-core-\(UUID().uuidString)")
        mac = (root as NSString).appendingPathComponent("client")
        nas = (root as NSString).appendingPathComponent("server")
        try FileManager.default.createDirectory(atPath: mac, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: nas, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    func put(_ base: String, _ rel: String, _ text: String, age: Double = 0) throws {
        let p = (base as NSString).appendingPathComponent(rel)
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: p, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: p)
    }

    func pair(_ kind: PairKind = .both, main: SideID = .right) -> Pair {
        Pair(name: "t", left: mac, right: nas, kind: kind, main: main, names: ["Mac", "NAS"])
    }

    /// 今の両側を「そろえた」状態として記録する（実行の処理を移すまでの代わり）
    func recordAll(_ pair: Pair) -> SyncState {
        let L = SideScan(pair: pair, side: .left).scan(), R = SideScan(pair: pair, side: .right).scan()
        var files: [String: Recorded] = [:]
        for (p, l) in L.files {
            guard let r = R.files[p] else { continue }
            files[p] = Recorded(left: SideRecord(size: l.size, m: l.mtime, sha: L.sha(p)),
                                right: SideRecord(size: r.size, m: r.mtime, sha: R.sha(p)))
        }
        return SyncState(files: files, syncedAt: "2026-11-18T00:00:00")
    }
}

func actions(_ plan: Plan) -> [String: Action] {
    Dictionary(uniqueKeysWithValues: plan.items.map { ($0.path, $0.action) })
}

@Suite struct BothTests {
    @Test func 初回で中身が同じなら記録だけ() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        let plan = try Planner(pair: s.pair()).plan(state: SyncState(), rules: [])
        #expect(plan.isFirst)
        #expect(actions(plan)["a.txt"] == .record)
    }

    @Test func 初回で片方にだけあるものは聞く() throws {
        let s = try Sandbox()
        try s.put(s.mac, "only.txt", "M")
        let plan = try Planner(pair: s.pair()).plan(state: SyncState(), rules: [])
        #expect(actions(plan)["only.txt"] == .ask(.only, on: .left))
    }

    @Test func 初回に飛ばしたものは次も聞く() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        try s.put(s.nas, "only.txt", "N")
        var state = s.recordAll(s.pair())
        state.undecided = ["only.txt"]
        let plan = try Planner(pair: s.pair()).plan(state: state, rules: [])
        #expect(actions(plan)["only.txt"] == .ask(.only, on: .right))
    }

    @Test func 片方で変わった増えたは相手へ() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        let state = s.recordAll(s.pair())
        try s.put(s.mac, "a.txt", "A2")
        try s.put(s.nas, "new.txt", "N")
        let a = actions(try Planner(pair: s.pair()).plan(state: state, rules: []))
        #expect(a["a.txt"] == .copy(from: .left))
        #expect(a["new.txt"] == .copy(from: .right))
    }

    @Test func 両方で変わったら衝突() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        let state = s.recordAll(s.pair())
        try s.put(s.mac, "a.txt", "from mac")
        try s.put(s.nas, "a.txt", "from nas")
        #expect(actions(try Planner(pair: s.pair()).plan(state: state, rules: []))["a.txt"] == .ask(.conflict, on: nil))
    }

    @Test func 片方で消えたら聞く() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        let state = s.recordAll(s.pair())
        try FileManager.default.removeItem(atPath: s.mac + "/a.txt")
        #expect(actions(try Planner(pair: s.pair()).plan(state: state, rules: []))["a.txt"] == .ask(.gone, on: .left))
    }

    @Test func 日時だけずれても変わったとは見ない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        let state = s.recordAll(s.pair())
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: s.nas + "/a.txt")
        let plan = try Planner(pair: s.pair()).plan(state: state, rules: [])
        #expect(actions(plan)["a.txt"] == .record)
        #expect(plan.copies.isEmpty)
    }

    @Test func NFDの名前は同じファイル() throws {
        let s = try Sandbox()
        let name = "自動保存.txt"
        try s.put(s.mac, name.precomposedStringWithCanonicalMapping, "X")
        try s.put(s.nas, name.decomposedStringWithCanonicalMapping, "X")
        let plan = try Planner(pair: s.pair()).plan(state: SyncState(), rules: [])
        #expect(plan.items.count == 1)
        #expect(plan.items.first?.action == .record)
    }

    @Test func NASが見つからなければ止める() throws {
        let s = try Sandbox()
        try FileManager.default.removeItem(atPath: s.nas)
        #expect(throws: PlanStop.self) { try Planner(pair: s.pair()).plan(state: SyncState(), rules: []) }
    }

    @Test func 前回10個以上あった側が空っぽなら止める() throws {
        let s = try Sandbox()
        for i in 0..<12 {
            try s.put(s.mac, "f\(i).txt", "\(i)")
            try s.put(s.nas, "f\(i).txt", "\(i)")
        }
        let state = s.recordAll(s.pair())
        try FileManager.default.removeItem(atPath: s.nas)
        try FileManager.default.createDirectory(atPath: s.nas, withIntermediateDirectories: true)
        #expect(throws: PlanStop.self) { try Planner(pair: s.pair()).plan(state: state, rules: []) }
    }

    @Test func 近いフォルダーのルールが勝つ() throws {
        let rules = [Rule(folder: "", q: .conflict, a: "s"),
                     Rule(folder: "Reports", q: .conflict, a: "n"),
                     Rule(folder: "Reports/PSP", q: .conflict, a: "b"),
                     Rule(folder: "Reports", q: .gone, a: "r")]
        #expect(matchRule(rules, path: "Reports/PSP/x/State", q: .conflict)?.a == "b")
        #expect(matchRule(rules, path: "Reports/NES/x/State", q: .conflict)?.a == "n")
        #expect(matchRule(rules, path: "BIOS/a.bin", q: .conflict)?.a == "s")
        #expect(matchRule(rules, path: "Reportsx/a", q: .gone) == nil)   // 名前の途中は別のフォルダー
    }
}

@Suite struct FavAddTests {
    @Test func お気に入りは正にだけあるものを流さず外しても正は消さない() throws {
        let s = try Sandbox()
        try s.put(s.nas, "lib/a.csv", "a")
        try s.put(s.nas, "lib/b.csv", "b")
        try s.put(s.mac, "lib/a.csv", "a")
        let pair = s.pair(.fav, main: .right)
        let state = s.recordAll(pair)
        #expect(actions(try Planner(pair: pair).plan(state: state, rules: []))["lib/b.csv"] == nil)
        try FileManager.default.removeItem(atPath: s.mac + "/lib/a.csv")
        #expect(actions(try Planner(pair: pair).plan(state: state, rules: []))["lib/a.csv"] == .forget)
    }

    @Test func 足すだけは増えたものを足し上書きは聞く() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        let pair = s.pair(.add, main: .right)
        let state = s.recordAll(pair)
        try s.put(s.mac, "new.txt", "N")
        try s.put(s.mac, "a.txt", "A2")
        let a = actions(try Planner(pair: pair).plan(state: state, rules: []))
        #expect(a["new.txt"] == .copy(from: .left))
        #expect(a["a.txt"] == .ask(.overwrite, on: nil))
    }
}
