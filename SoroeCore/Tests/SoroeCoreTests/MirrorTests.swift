//
//  MirrorTests.swift
//  SoroeCoreTests
//
//  Created by synchrium on 2026/11/29
//
//  Copyright (C) 2026  synchrium
//
//  ミラー（正の写し）のテスト。正（ここでは左の Mac）は絶対に変えず、相手（NAS）を正に合わせる。聞かない
//

import Foundation
import Testing
@testable import SoroeCore

@Suite struct MirrorTests {
    /// 左（Mac）が正のミラー。allowDelete は空でも、ミラーは相手でいつも消せる
    func mirror(_ s: Sandbox, backup: String = "side") -> Pair {
        Pair(name: "t", left: s.mac, right: s.nas, kind: .mirror, main: .left, names: ["Mac", "NAS"],
             allowDelete: [], backup: backup)
    }

    @Test func 初回から聞かずに正に合わせる() throws {
        let s = try Sandbox()
        let pair = mirror(s)
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.mac, "sub/b.txt", "B")
        try s.put(s.nas, "a.txt", "old")          // 中身が違う → 正で上書き
        try s.put(s.nas, "extra.txt", "X")        // 正に無い → 消す
        let plan = try s.plan(pair)
        #expect(plan.asks.isEmpty)
        #expect(plan.deletes.map(\.path) == ["extra.txt"])
        let (state, sum) = try s.sync(pair)
        #expect(sum.errors.isEmpty)
        #expect(s.read(s.nas, "a.txt") == "A" && s.read(s.nas, "sub/b.txt") == "B")
        #expect(!s.exists(s.nas, "extra.txt"))
        #expect(Set(s.backups(s.nas)) == ["a.txt", "extra.txt"])   // 上書き・削除の前の版は相手の側に
        #expect(s.backups(s.mac).isEmpty)
        #expect(state.files.count == 2)
        #expect(try s.plan(pair).items.isEmpty)
    }

    @Test func 正は絶対に変えない() throws {
        let s = try Sandbox()
        let pair = mirror(s)
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.sync(pair)
        // 相手だけで変えた・足した・消した → 全部、正に合わせて戻す。正はそのまま
        try s.put(s.nas, "a.txt", "changed on NAS")
        try s.put(s.nas, "new.txt", "N")
        let before = try FileManager.default.contentsOfDirectory(atPath: s.mac).sorted()
        let (_, sum) = try s.sync(pair)
        #expect(sum.errors.isEmpty)
        #expect(s.read(s.mac, "a.txt") == "A")
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.mac).sorted() == before)
        #expect(s.read(s.nas, "a.txt") == "A" && !s.exists(s.nas, "new.txt"))
        try FileManager.default.removeItem(atPath: s.nas + "/a.txt")
        try s.sync(pair)
        #expect(s.read(s.nas, "a.txt") == "A")
    }

    @Test func 正で変えた消したものは相手へ() throws {
        let s = try Sandbox()
        let pair = mirror(s)
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.mac, "b.txt", "B", age: 100)
        try s.sync(pair)
        try s.put(s.mac, "a.txt", "A2")
        try FileManager.default.removeItem(atPath: s.mac + "/b.txt")
        let (state, sum) = try s.sync(pair)
        #expect(sum.copy == 1 && sum.delete == 1 && sum.errors.isEmpty)
        #expect(s.read(s.nas, "a.txt") == "A2" && !s.exists(s.nas, "b.txt"))
        #expect(state.files["b.txt"] == nil)
    }

    @Test func 古い版を残さない設定なら相手に古い版のフォルダーを作らない() throws {
        let s = try Sandbox()
        let pair = mirror(s, backup: "none")
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "old")
        try s.put(s.nas, "extra.txt", "X")
        let (_, sum) = try s.sync(pair)
        #expect(sum.errors.isEmpty && sum.backedUp == 0)
        #expect(s.read(s.nas, "a.txt") == "A" && !s.exists(s.nas, "extra.txt"))
        #expect(!s.exists(s.nas, backupDirName))
    }

    @Test func 正が空っぽなら何もしない() throws {
        let s = try Sandbox()
        let pair = mirror(s)
        try s.put(s.nas, "a.txt", "A")
        #expect(throws: PlanStop.mirrorEmpty(label: "Mac", path: s.mac, other: "NAS")) { try s.plan(pair) }
        #expect(s.exists(s.nas, "a.txt"))
    }

    @Test func 正への書き込みは答えを渡されても断る() throws {
        let s = try Sandbox()
        let pair = mirror(s)
        try s.put(s.nas, "a.txt", "A")
        try s.put(s.mac, "b.txt", "B")
        var plan = try s.plan(pair)
        // わざと「NAS から Mac へコピー」を混ぜても、Mac には書かない
        plan.items.append(PlanItem(path: "a.txt", action: .copy(from: .right), why: "test"))
        let r = Runner(pair: pair, plan: plan, state: try s.store.state(pair.name), answers: [:], store: s.store)
        let sum = try r.run()
        #expect(!s.exists(s.mac, "a.txt"))
        #expect(sum.errors.contains { $0.0 == "a.txt" })
        #expect(pair.canDelete(.right) && !pair.canDelete(.left) && !pair.canWrite(.left))
    }

    @Test func 消す数は確かめの数に入る() throws {
        let s = try Sandbox()
        let pair = mirror(s)
        try s.put(s.mac, "keep.txt", "K")
        for i in 0..<5 { try s.put(s.nas, "x\(i).txt", "x") }
        let plan = try s.plan(pair)
        let rv = Runner(pair: pair, plan: plan, state: try s.store.state(pair.name), answers: [:], store: s.store).review()
        #expect(rv.risky == 5 && !rv.quietOnly)
    }
}
