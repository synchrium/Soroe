//
//  RunnerTests.swift
//  SoroeCoreTests
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  そろえる処理のテスト。Python の試作 CLI のテスト（cli/tests/test_soroe.py）と同じ場面で、本当にファイルを動かして確かめる
//

import Foundation
import Testing
@testable import SoroeCore

extension Sandbox {
    var home: String { (root as NSString).appendingPathComponent("home") }
    var store: Store { Store(home: home) }

    func read(_ base: String, _ rel: String) -> String? {
        try? String(contentsOfFile: (base as NSString).appendingPathComponent(rel), encoding: .utf8)
    }

    func exists(_ base: String, _ rel: String) -> Bool {
        FileManager.default.fileExists(atPath: (base as NSString).appendingPathComponent(rel))
    }

    /// 古い版の置き場所の中のファイル（日時のフォルダーは問わない）
    func backups(_ base: String) -> [String] {
        let dir = (base as NSString).appendingPathComponent(backupDirName)
        let all = (FileManager.default.enumerator(atPath: dir)?.allObjects as? [String]) ?? []
        return all.filter { !$0.hasSuffix(".DS_Store") }.compactMap { rel in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(rel), isDirectory: &isDir)
            return isDir.boolValue ? nil : rel.split(separator: "/").dropFirst().joined(separator: "/")
        }
    }

    /// 一覧を作って、答えを付けてそろえる。終わったあとの記録を返す
    @discardableResult
    func sync(_ pair: Pair, _ answers: [String: String] = [:]) throws -> (SyncState, RunSummary) {
        let state = try store.state(pair.name)
        let plan = try Planner(pair: pair).plan(state: state, rules: try store.rules(pair.name))
        let r = Runner(pair: pair, plan: plan, state: state, answers: answers, store: store)
        let sum = try r.run()
        return (try store.state(pair.name), sum)
    }

    func plan(_ pair: Pair) throws -> Plan {
        try Planner(pair: pair).plan(state: try store.state(pair.name), rules: try store.rules(pair.name))
    }
}

@Suite struct RunnerBothTests {
    @Test func 初回に片方だけのものをコピーすると次はそろっている() throws {
        let s = try Sandbox()
        try s.put(s.mac, "only.txt", "M")
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        let (state, sum) = try s.sync(s.pair(), ["only.txt": "c"])
        #expect(s.read(s.nas, "only.txt") == "M")
        #expect(sum.copy == 1 && sum.record == 1 && sum.errors.isEmpty)
        #expect(sum.counts[.left] == 2 && sum.counts[.right] == 2)   // そろえたあとの数
        #expect(state.files.count == 2 && state.syncedAt != nil)
        #expect(try s.plan(s.pair()).items.isEmpty)
    }

    @Test func 初回に飛ばしたものは覚えて次も聞く() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        try s.put(s.nas, "only.txt", "N")
        let (state, _) = try s.sync(s.pair(), ["only.txt": "s"])
        #expect(state.undecided == ["only.txt"])
        #expect(!s.exists(s.mac, "only.txt"))
        #expect(actions(try s.plan(s.pair()))["only.txt"] == .ask(.only, on: .right))
        // 答えが無いときも飛ばしたのと同じ（勝手にコピーしない）
        try s.sync(s.pair())
        #expect(!s.exists(s.mac, "only.txt"))
        let (after, _) = try s.sync(s.pair(), ["only.txt": "c"])
        #expect(s.read(s.mac, "only.txt") == "N")
        #expect(after.undecided == [])
    }

    @Test func 片方で変わったら相手へ流れて前の版は退避() throws {
        let s = try Sandbox()
        try s.put(s.mac, "dir/a.txt", "A", age: 100)
        try s.put(s.nas, "dir/a.txt", "A", age: 100)
        try s.sync(s.pair())
        try s.put(s.mac, "dir/a.txt", "A2")
        let (_, sum) = try s.sync(s.pair())
        #expect(s.read(s.nas, "dir/a.txt") == "A2")
        #expect(s.backups(s.nas) == ["dir/a.txt"])
        #expect(sum.copy == 1)
        // 日時も元と同じにしてある → 次はそろっている
        #expect(try s.plan(s.pair()).items.isEmpty)
        // 一時ファイルは残らない
        let left = try FileManager.default.contentsOfDirectory(atPath: s.nas + "/dir")
        #expect(!left.contains { $0.hasPrefix(".soroe-tmp-") })
    }

    @Test func 衝突で両方残すと両側に新しい方と別名の版() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 1000)
        try s.put(s.nas, "a.txt", "A", age: 1000)
        try s.sync(s.pair())
        try s.put(s.mac, "a.txt", "from mac", age: 10)
        try s.put(s.nas, "a.txt", "from nas", age: 500)
        let (_, sum) = try s.sync(s.pair(), ["a.txt": "b"])
        #expect(sum.keep == 1 && sum.errors.isEmpty)
        for side in [s.mac, s.nas] {
            #expect(s.read(side, "a.txt") == "from mac")
            let alts = try FileManager.default.contentsOfDirectory(atPath: side).filter { $0.hasPrefix("a (NAS ") }
            #expect(alts.count == 1)
            #expect(alts.first.map { s.read(side, $0) } == "from nas")
        }
        #expect(try s.plan(s.pair()).items.isEmpty)
    }

    @Test func 消えたものは飛ばせば残り消すなら古い版へ() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        try s.sync(s.pair())
        try FileManager.default.removeItem(atPath: s.mac + "/a.txt")
        try s.sync(s.pair(), ["a.txt": "s"])
        #expect(s.exists(s.nas, "a.txt"))
        let (state, sum) = try s.sync(s.pair(), ["a.txt": "d"])
        #expect(!s.exists(s.nas, "a.txt"))
        #expect(s.backups(s.nas) == ["a.txt"])
        #expect(sum.delete == 1 && state.files["a.txt"] == nil)
    }

    @Test func 消えたものを戻す() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        try s.sync(s.pair())
        try FileManager.default.removeItem(atPath: s.nas + "/a.txt")
        try s.sync(s.pair(), ["a.txt": "r"])
        #expect(s.read(s.nas, "a.txt") == "A")
    }

    @Test func 消さない側は消す答えを出さず渡されても消さない() throws {
        let s = try Sandbox()
        var pair = s.pair()
        pair.allowDelete = [.left]
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        try s.sync(pair)
        try FileManager.default.removeItem(atPath: s.mac + "/a.txt")
        #expect(!pair.answers(.gone, on: .left).contains { $0.key == "d" })
        let (_, sum) = try s.sync(pair, ["a.txt": "d"])
        #expect(s.exists(s.nas, "a.txt"))
        #expect(sum.errors.count == 1)
    }

    @Test func 古い版を自分のPCに置くとNASに隠しフォルダーを作らない() throws {
        let s = try Sandbox()
        var pair = s.pair()
        pair.backup = "local"
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        try s.sync(pair)
        try s.put(s.mac, "a.txt", "A2")
        try s.sync(pair)
        #expect(s.read(s.nas, "a.txt") == "A2")
        #expect(!s.exists(s.nas, backupDirName))
        let saved = (FileManager.default.enumerator(atPath: s.home + "/backups/t")?.allObjects as? [String]) ?? []
        #expect(saved.contains { $0.hasSuffix("NAS/a.txt") })
    }

    @Test func ルールで決まったものは聞かずにそろえて履歴に残す() throws {
        let s = try Sandbox()
        try s.put(s.mac, "Work/x.dat", "1", age: 1000)
        try s.put(s.nas, "Work/x.dat", "1", age: 1000)
        try s.sync(s.pair())
        try s.put(s.mac, "Work/x.dat", "mac", age: 10)
        try s.put(s.nas, "Work/x.dat", "nas", age: 500)
        let it = try s.plan(s.pair()).items.first!
        #expect(ruleFolders(for: it.path) == ["Work", ""])
        try s.store.addRule(pair: s.pair(), item: it, answer: "n", folder: "Work")
        let plan = try s.plan(s.pair())
        #expect(plan.byRule.count == 1 && plan.asks.isEmpty)
        try s.sync(s.pair())
        #expect(s.read(s.nas, "Work/x.dat") == "mac")
        let log = s.store.log("t").map(\.what)
        #expect(log.contains("ルールを作った") && log.contains("コピー") && log.contains("同期が終わった"))
        #expect(s.store.log("t").first { $0.what == "コピー" }?.detail.contains("ルール「Work」で自動") == true)
    }

    @Test func 消す上書きが多いときは強く確かめる() throws {
        let s = try Sandbox()
        for i in 0..<20 {
            try s.put(s.mac, "f\(i).txt", "\(i)")
            try s.put(s.nas, "f\(i).txt", "\(i)")
        }
        try s.sync(s.pair())
        for i in 0..<12 { try FileManager.default.removeItem(atPath: s.mac + "/f\(i).txt") }
        let state = try s.store.state("t")
        let plan = try s.plan(s.pair())
        let answers = Dictionary(uniqueKeysWithValues: (0..<12).map { ("f\($0).txt", "d") })
        let rv = Runner(pair: s.pair(), plan: plan, state: state, answers: answers, store: s.store).review()
        #expect(rv.risky == 12 && rv.isMass)
        // 飛ばすなら何も消さないので強く確かめなくてよい
        let skip = Runner(pair: s.pair(), plan: plan, state: state, store: s.store).review()
        #expect(skip.risky == 0 && !skip.isMass && skip.count == 0)
    }

    @Test func 衝突でNASの方を使うのも上書きに数える() throws {
        // Python の試作では「r」を上書きに数えていなかった（11-19 に見つけて直した）
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 1000)
        try s.put(s.nas, "a.txt", "A", age: 1000)
        try s.sync(s.pair())
        try s.put(s.mac, "a.txt", "mac")
        try s.put(s.nas, "a.txt", "nas")
        let plan = try s.plan(s.pair())
        let state = try s.store.state("t")
        for a in ["l", "r", "n"] {
            #expect(Runner(pair: s.pair(), plan: plan, state: state, answers: ["a.txt": a], store: s.store).review().risky == 1)
        }
        #expect(Runner(pair: s.pair(), plan: plan, state: state, answers: ["a.txt": "b"], store: s.store).review().risky == 0)
    }

    @Test func NFDのフォルダーには同じフォルダーへ入れる() throws {
        let s = try Sandbox()
        let dir = "自動保存"
        try s.put(s.mac, dir.precomposedStringWithCanonicalMapping + "/a.txt", "A")
        try s.put(s.nas, dir.decomposedStringWithCanonicalMapping + "/a.txt", "A")
        try s.sync(s.pair())
        try s.put(s.mac, dir.precomposedStringWithCanonicalMapping + "/b.txt", "B")
        try s.sync(s.pair())
        let names = try FileManager.default.contentsOfDirectory(atPath: s.nas)
        #expect(names.count == 1)
        #expect(try s.plan(s.pair()).items.isEmpty)
    }

    @Test func NASが外れていたら何もしない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        try s.put(s.nas, "a.txt", "A")
        let state = try s.store.state("t")
        let plan = try s.plan(s.pair())
        try FileManager.default.removeItem(atPath: s.nas)
        #expect(throws: PlanStop.self) { try Runner(pair: s.pair(), plan: plan, state: state, store: s.store).run() }
        #expect(!FileManager.default.fileExists(atPath: s.home + "/state/t.json"))
    }
}

@Suite struct RunnerFavAddTests {
    @Test func 足すだけで両方残すと別名は正の側だけ() throws {
        let s = try Sandbox()
        let pair = s.pair(.add, main: .right)
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        try s.sync(pair)
        try s.put(s.mac, "a.txt", "A2")
        try s.put(s.mac, "new.txt", "N")
        let (_, sum) = try s.sync(pair, ["a.txt": "b"])
        #expect(sum.errors.isEmpty)
        #expect(s.read(s.nas, "a.txt") == "A2" && s.read(s.nas, "new.txt") == "N")
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.nas).contains { $0.hasPrefix("a (NAS ") })
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: s.mac).contains { $0.hasPrefix("a (") }))
    }

    @Test func お気に入りから外しても正は消さない() throws {
        let s = try Sandbox()
        let pair = s.pair(.fav, main: .right)
        try s.put(s.mac, "a.csv", "a")
        try s.put(s.nas, "a.csv", "a")
        try s.put(s.nas, "b.csv", "b")
        try s.sync(pair)
        #expect(!s.exists(s.mac, "b.csv"))
        try FileManager.default.removeItem(atPath: s.mac + "/a.csv")
        let (state, _) = try s.sync(pair)
        #expect(s.exists(s.nas, "a.csv") && state.files["a.csv"] == nil)
    }

    @Test func 拡張子の分け方はPythonと同じ() {
        #expect(splitExt("a.tar.gz") == ("a.tar", ".gz"))
        #expect(splitExt(".bashrc") == (".bashrc", ""))
        #expect(splitExt("State") == ("State", ""))
    }
}

@Suite struct KeepBothTwiceTests {
    @Test func 同じ日に2回両方残しても名前がぶつからない() throws {
        // 11-19 に画面で見つけた：2 回目は「同じ名前が既にあります」で止まっていた
        let s = try Sandbox()
        let day = Date(timeIntervalSince1970: 1_763_500_000)
        func both(_ m: String, _ n: String, _ dm: Double, _ dn: Double) throws {
            try s.put(s.mac, "a.dat", m)
            try s.put(s.nas, "a.dat", n)
            try FileManager.default.setAttributes([.modificationDate: day.addingTimeInterval(dm)], ofItemAtPath: s.mac + "/a.dat")
            try FileManager.default.setAttributes([.modificationDate: day.addingTimeInterval(dn)], ofItemAtPath: s.nas + "/a.dat")
        }
        try both("A", "A", -100, -100)
        try s.sync(s.pair())
        try both("mac1", "nas1", 10, 20)
        let (_, first) = try s.sync(s.pair(), ["a.dat": "b"])
        try both("mac2", "nas2", 30, 40)
        let (_, second) = try s.sync(s.pair(), ["a.dat": "b"])
        #expect(first.errors.isEmpty && second.errors.isEmpty)
        for side in [s.mac, s.nas] {
            let alts = try FileManager.default.contentsOfDirectory(atPath: side).filter { $0.hasPrefix("a (Mac ") }.sorted()
            #expect(alts.count == 2)
            #expect(alts.contains { $0.hasSuffix(" 2).dat") })   // 並べると「 2)」が先に来る
            #expect(s.read(side, "a.dat") == "nas2")
        }
        #expect(try s.plan(s.pair()).items.isEmpty)
    }
}

@Suite struct PairTests {
    @Test func 組を作ってCLIと同じ形で保存し外せる() throws {
        let s = try Sandbox()
        let p = Pair.make(name: "t", left: s.mac, right: s.nas, kind: .both)
        #expect(p.names == ["左", "右"])          // どちらも本体のディスク
        #expect(p.allowDelete == [.left, .right])
        try s.store.addPair(p)
        #expect(try s.store.pairs().map(\.name) == ["t"])
        #expect(throws: RunError.self) { try s.store.addPair(p) }   // 同じ名前は作らない
        try s.put(s.mac, "a.txt", "A")
        try s.sync(try s.store.pairs()[0], ["a.txt": "c"])
        #expect(s.read(s.nas, "a.txt") == "A")
        try s.store.removePair("t")
        #expect(try s.store.pairs().isEmpty)
        #expect(s.read(s.nas, "a.txt") == "A")   // 中身には触らない
        #expect(!FileManager.default.fileExists(atPath: s.home + "/state/t.json"))
    }

    @Test func ネットワーク上の側は最初から消さない() {
        let p = Pair.make(name: "Documents", left: "/Users/x/Documents", right: "/Volumes/NAS/Library/Documents", kind: .both)
        #expect(p.names == ["Mac", "NAS"])
        #expect(p.allowDelete == [.left])
        #expect(p.mount(.right) == "/Volumes/NAS")
        #expect(p.mount(.left) == nil)
    }

    @Test func 片方がもう片方の中にある組は作れない() {
        #expect(!pairProblems(name: "a", left: "/x/A", right: "/x/A/B", existing: []).isEmpty)
        #expect(!pairProblems(name: "a", left: "/x/A/B", right: "/x/A", existing: []).isEmpty)
        #expect(!pairProblems(name: "a", left: "/x/A", right: "/x/A", existing: []).isEmpty)
        #expect(pairProblems(name: "a", left: "/x/A", right: "/x/AB", existing: []).isEmpty)   // 名前の途中は別のフォルダー
        #expect(!pairProblems(name: "", left: "/x/A", right: "/y", existing: []).isEmpty)
        #expect(!pairProblems(name: "a", left: "/x/A", right: "/y", existing: ["a"]).isEmpty)
    }
}
