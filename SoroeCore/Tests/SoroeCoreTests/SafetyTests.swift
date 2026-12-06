//
//  SafetyTests.swift
//  SoroeCoreTests
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  安全装置のテスト：見なおしたあとに変わったものには触らない・止める・同時にそろえない・一覧作りの速い方法
//

import Foundation
import Testing
@testable import SoroeCore

@Suite struct SafetyTests {
    /// 一覧を作ってから、そろえる前に何かする
    func syncAfter(_ s: Sandbox, _ pair: Pair, _ answers: [String: String] = [:],
                   _ between: () throws -> Void) throws -> RunSummary {
        let state = try s.store.state(pair.name)
        let plan = try Planner(pair: pair).plan(state: state, rules: try s.store.rules(pair.name))
        try between()
        return try Runner(pair: pair, plan: plan, state: state, answers: answers, store: s.store).run()
    }

    @Test func 見なおしたあとに相手で変わったものは上書きしない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        try s.sync(s.pair())
        try s.put(s.mac, "a.txt", "Mac の新しい版", age: 50)
        let sum = try syncAfter(s, s.pair()) {
            try s.put(s.nas, "a.txt", "NAS でも書いた")   // 一覧を作ったあとで NAS 側も変わった
        }
        #expect(s.read(s.nas, "a.txt") == "NAS でも書いた")
        #expect(sum.copy == 0)
        #expect(sum.errors.first?.message.contains("見なおしたあとに NAS で変わった") == true)
        // 次の見なおしでは、両方で変わった（聞く）になる
        #expect(try s.plan(s.pair()).asks.map(\.path) == ["a.txt"])
    }

    @Test func 見なおしたあとに相手にできたものは上書きしない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "keep.txt", "K", age: 100)
        try s.put(s.nas, "keep.txt", "K", age: 100)
        try s.sync(s.pair())
        try s.put(s.mac, "new.txt", "Mac")
        let sum = try syncAfter(s, s.pair()) {
            try s.put(s.nas, "new.txt", "NAS で先に作った")
        }
        #expect(s.read(s.nas, "new.txt") == "NAS で先に作った")
        #expect(sum.errors.count == 1)
    }

    @Test func 見なおしたあとに変わったものは消さない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        try s.sync(s.pair())
        try FileManager.default.removeItem(atPath: s.mac + "/a.txt")   // Mac で消えた → NAS でも消す？
        let sum = try syncAfter(s, s.pair(), ["a.txt": "d"]) {
            try s.put(s.nas, "a.txt", "NAS で書き直した")
        }
        #expect(s.read(s.nas, "a.txt") == "NAS で書き直した")
        #expect(sum.delete == 0)
        #expect(s.backups(s.nas).isEmpty)
    }

    @Test func 止めると残りはそのままで記録はそこまで() throws {
        let s = try Sandbox()
        for i in 0..<5 { try s.put(s.mac, "f\(i).txt", "\(i)") }
        try s.put(s.mac, "x.txt", "X", age: 100)
        try s.put(s.nas, "x.txt", "X", age: 100)
        try s.sync(s.pair(), Dictionary(uniqueKeysWithValues: (0..<5).map { ("f\($0).txt", "s") }))
        let state = try s.store.state(s.pair().name)
        let plan = try Planner(pair: s.pair()).plan(state: state, rules: [])
        let r = Runner(pair: s.pair(), plan: plan, state: state,
                       answers: Dictionary(uniqueKeysWithValues: (0..<5).map { ("f\($0).txt", "c") }), store: s.store)
        let flag = StopFlag()
        r.stopFlag = flag
        r.progress = { p in if p.done == 2 { flag.stop() } }
        let sum = try r.run()
        #expect(sum.stopped != nil)
        #expect(sum.copy == 2)
        #expect((0..<5).filter { s.exists(s.nas, "f\($0).txt") }.count == 2)
    }

    @Test func 同じ組を同時にそろえない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        let lock = try s.store.lockPair(s.pair().name)
        #expect(throws: PlanStop.busy(name: s.pair().name)) { try s.sync(s.pair(), ["a.txt": "c"]) }
        lock.unlock()
        try s.sync(s.pair(), ["a.txt": "c"])
        #expect(s.read(s.nas, "a.txt") == "A")
    }

    @Test func 見なおしを止める() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A")
        let flag = StopFlag()
        flag.stop()
        #expect(throws: PlanStop.cancelled) {
            try Planner(pair: s.pair()).plan(state: SyncState(), rules: [], stop: flag)
        }
    }

    @Test func まとめて読む方法と1個ずつの方法が同じ() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.mac, "dir/b.txt", "BB")
        try s.put(s.mac, "ディレクトリ/が.txt", "濁点")
        try s.put(s.mac, "skip/c.txt", "C")
        try FileManager.default.createSymbolicLink(atPath: s.mac + "/link", withDestinationPath: s.mac + "/dir")
        for dir in ["", "dir", "ディレクトリ", "skip"] {
            let full = dir.isEmpty ? s.mac : s.mac + "/" + dir
            let fast = listBulk(full, parent: dir)!.sorted { $0.rel < $1.rel }
            let slow = listSlow(full, parent: dir)!.sorted { $0.rel < $1.rel }
            #expect(fast.map(\.rel) == slow.map(\.rel))
            #expect(fast.map(\.size) == slow.map(\.size))
            #expect(zip(fast, slow).allSatisfy { abs($0.mtime - $1.mtime) < 0.01 })
        }
        // シンボリックリンクはたどらない・外したフォルダーの中は見ない
        var p = s.pair()
        p.exclude = ["skip"]
        let scan = SideScan(pair: p, side: .left).scan()
        #expect(Set(scan.files.keys) == ["a.txt", "dir/b.txt", nfc("ディレクトリ/が.txt")])
    }

    @Test func 組の設定を変えると名前と一緒に記録とルールと履歴も付け替える() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        try s.put(s.mac, "cache/x.tmp", "X")
        let old = s.pair()
        try s.store.addPair(old)
        try s.sync(old, ["cache/x.tmp": "s"])
        var p = old
        p.name = "新しい名前"
        p.exclude = ["cache"]
        try s.store.updatePair(old.name, p)
        #expect(try s.store.pairs().map(\.name) == ["新しい名前"])
        #expect(try s.store.state("新しい名前").files["a.txt"] != nil)
        #expect(s.store.log("新しい名前").contains { $0.what == "組を変えた" && $0.detail.contains("外すものを足した cache") })
        // 外したものは聞かれなくなる。記録していたものは静かに忘れる
        #expect(try s.plan(p).asks.isEmpty)
        // 左右の場所は変えられない
        var moved = p
        moved.right = s.root + "/elsewhere"
        #expect(throws: RunError.self) { try s.store.updatePair("新しい名前", moved) }
    }

    @Test func ミラーで閉じておくアプリを足すと履歴にはそれだけが出る() throws {
        let s = try Sandbox()
        // 作ったときの「消してよい側」は両方（ミラーでは使わない値）。画面で保存すると相手側だけに整う
        let old = s.pair(.mirror, main: .left)
        try s.store.addPair(old)
        #expect(s.store.log(old.name).contains { $0.detail.contains("消してよい側 NAS") && !$0.detail.contains("Mac・NAS") })
        var p = old
        p.allowDelete = [.right]
        p.closeApps = ["betterbird"]
        try s.store.updatePair(old.name, p)
        #expect(s.store.log(old.name).first { $0.what == "組を変えた" }?.detail == "閉じておくアプリを足した betterbird")
        #expect(try s.store.pairs().first?.closeApps == ["betterbird"])
        // Windows 版と同じ close_apps で保存する
        let json = try String(contentsOf: s.store.url("pairs.json"), encoding: .utf8)
        #expect(json.contains("close_apps"))
    }
}

@Suite struct BackupTests {
    @Test func 古い版の一覧と片付け() throws {
        let s = try Sandbox()
        try s.put(s.mac, "a.txt", "A", age: 100)
        try s.put(s.nas, "a.txt", "A", age: 100)
        try s.sync(s.pair())
        try s.put(s.mac, "a.txt", "A2")
        try s.sync(s.pair())
        let list = s.store.backups(s.pair())
        #expect(list.count == 1)
        #expect(list.first?.side == .right && list.first?.files == 1 && list.first?.sample == ["a.txt"])
        try s.store.removeBackup(s.pair(), list[0], useTrash: false)   // テストでは本物のゴミ箱を使わない
        #expect(s.store.backups(s.pair()).isEmpty)
        #expect(s.read(s.nas, "a.txt") == "A2")   // 本物は無事
        #expect(s.store.log(s.pair().name).contains { $0.what == "古い版を片付けた" })
        // 古い版の置き場所でないところは消さない
        var fake = list[0]
        fake.path = s.nas
        #expect(throws: RunError.self) { try s.store.removeBackup(s.pair(), fake, useTrash: false) }
        #expect(s.exists(s.nas, "a.txt"))
    }
}

@Suite struct UnreadableTests {
    @Test func 読めないフォルダーの中は消えたと見ない() throws {
        let s = try Sandbox()
        try s.put(s.mac, "ok/a.txt", "A", age: 100)
        try s.put(s.nas, "ok/a.txt", "A", age: 100)
        try s.put(s.mac, "locked/b.txt", "B", age: 100)
        try s.put(s.nas, "locked/b.txt", "B", age: 100)
        try s.sync(s.pair())
        let locked = s.nas + "/locked"
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        try s.put(s.mac, "ok/a.txt", "A2")
        let plan = try s.plan(s.pair())
        #expect(plan.unreadable[.right] == ["locked"])
        #expect(plan.skipped == 1)
        #expect(plan.asks.isEmpty)                         //「locked/b.txt が NAS で消えた」と聞かない
        #expect(plan.copies.map(\.path) == ["ok/a.txt"])   // ほかは今までどおり
        // そろえても locked の記録は残る
        let (state, _) = try s.sync(s.pair())
        #expect(state.files["locked/b.txt"] != nil)
    }
}

@Suite struct CaseClashTests {
    @Test func 大文字小文字だけが違う名前は何もしないで知らせる() throws {
        let s = try Sandbox()
        try s.put(s.mac, "ok.txt", "O", age: 100)
        try s.put(s.nas, "ok.txt", "O", age: 100)
        try s.sync(s.pair())
        try s.put(s.mac, "dir/Note.dat", "Mac の版")
        // NAS 側は別の名前で（このテストの場所は大文字・小文字を区別しないことがあるので、別のフォルダーの名前で試す）
        try s.put(s.nas, "DIR/note.dat", "NAS の版")
        let plan = try s.plan(s.pair())
        #expect(plan.caseClash.count == 1)
        #expect(plan.items.allSatisfy { !$0.path.lowercased().hasPrefix("dir/") })
        // そろえても、どちらも書き換わらない
        try s.sync(s.pair())
        #expect(s.read(s.nas, "DIR/note.dat") == "NAS の版")
        #expect(s.read(s.mac, "dir/Note.dat") == "Mac の版")
    }
}

@Suite struct TransferTests {
    @Test func 書き出して別の場所に読み込める() throws {
        let s = try Sandbox()
        try s.put(s.mac, "Work/a.dat", "A", age: 100)
        try s.put(s.nas, "Work/a.dat", "A", age: 100)
        var p = s.pair()
        p.exclude = ["cache"]
        try s.store.addPair(p)
        try s.sync(p)
        try s.store.saveRules("t", [Rule(folder: "Work", q: .conflict, a: "n")])
        let data = try s.store.exportSettings()
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("synced_at"))
        #expect(text.contains("\"cache\""))
        let other = try Sandbox()
        try other.store.addPair(other.pair())
        let got = try other.store.importSettings(try SettingsFile.parse(data))
        #expect(got.count == 1 && got[0].name == "t (2)" && got[0].renamed && got[0].found && got[0].rules == 1)
        #expect(try other.store.pairs().map(\.name) == ["t", "t (2)"])
        #expect(try other.store.pairs()[0].left == other.mac)
        #expect(try other.store.rules("t (2)").first?.a == "n")
        #expect(try other.store.state("t (2)").isFirst)
    }

    @Test func 読み込んだ組の場所を直せるがそろえた組は直せない() throws {
        let s = try Sandbox()
        var f = SettingsFile()
        f.pairs?["Documents"] = Pair(name: "", left: "C:\\Users\\x\\Documents", right: "\\\\NAS\\share\\Documents", kind: .fav, names: ["PC", "NAS"])
        let got = try s.store.importSettings(f)
        #expect(got.first?.found == false)
        var p = try s.store.pairs()[0]
        p.left = s.mac
        p.right = s.nas
        p.names = ["Mac", "NAS"]
        try s.store.updatePair("Documents", p)
        #expect(try s.store.pairs()[0].right == s.nas)
        try s.sync(try s.store.pairs()[0])
        var moved = try s.store.pairs()[0]
        moved.right = s.root + "/elsewhere"
        #expect(throws: RunError.self) { try s.store.updatePair("Documents", moved) }
    }

    @Test func Soroeの設定でないファイルは読まない() {
        #expect(throws: RunError.self) { try SettingsFile.parse(Data("{\"hello\": 1}".utf8)) }
        #expect(throws: RunError.self) { try SettingsFile.parse(Data("JSON ではない".utf8)) }
    }
}

@Suite struct LogExportTests {
    @Test func 名前は全部仮の名前になり流れは残る() {
        Loc.use("ja")
        let secret = ["見積", "2026年度売上.xlsx", "顧客A社", "議事録.docx", "keiri-srv", "総務部", "yamada", "KAISHA-PC01"]
        var pair = Pair(name: "総務部", left: "/Users/yamada/Documents/見積", right: "/Volumes/keiri-srv/総務部/見積", kind: .both, names: ["Mac", "NAS"])
        pair.exclude = ["顧客A社/古い", "*.tmp"]
        let lines = [   // 新しい順（store.log と同じ）
            LogLine(time: "2026-11-25 10:00:04", host: "KAISHA-PC01", what: "同期が終わった", path: "", detail: "コピー 1・削除 0・両方残す 1・記録 0・エラー 1"),
            LogLine(time: "2026-11-25 10:00:03", host: "KAISHA-PC01", what: "エラー", path: "顧客A社/議事録.docx",
                    detail: "見なおしたあとに NAS で変わったので、触りませんでした。もう一度見なおしてください: 顧客A社/議事録.docx"),
            LogLine(time: "2026-11-25 10:00:02", host: "KAISHA-PC01", what: "別名で残す", path: "議事録.docx",
                    detail: "NAS の版を 議事録 (NAS 2026-11-25).docx（両方で変わった → 両方残す、あなたが選んだ）"),
            LogLine(time: "2026-11-25 10:00:01", host: "KAISHA-PC01", what: "コピー", path: "顧客A社/2026年度売上.xlsx",
                    detail: "Mac → NAS、前の版は NAS の _Soroe_古い版/2026-11-25_100001/顧客A社/2026年度売上.xlsx（Mac で変わった）"),
        ]
        let text = LogExport.masked(pair: pair, lines: lines, crashLog: "接続できません: /Volumes/keiri-srv/総務部/見積/顧客A社")
        for x in secret { #expect(!text.contains(x), "残っている: \(x)") }
        #expect(text.contains("コピー\t"))
        #expect(text.contains(".xlsx"))
        #expect(text.contains("見なおしたあとに NAS で変わったので"))
        #expect(text.contains("_Soroe_古い版/2026-11-25_100001"))
        #expect(text.contains("Mac → NAS"))
        let rows = text.split(separator: "\n").filter { $0.hasPrefix("2026-11-25") }.map { $0.components(separatedBy: "\t") }
        func folder(_ what: String) -> String { rows.first { $0[2] == what }?[3].components(separatedBy: "/").first ?? "" }
        #expect(folder("コピー") == folder("エラー") && folder("コピー").hasPrefix("フォルダー"))
        #expect(rows.first?[2] == "コピー")   // 古い順
    }
}

@Suite struct UpdateCheckTests {
    @Test func 版の読み方と比べ方() {
        #expect(UpdateCheck.parse("v1.0.1") == [1, 0, 1])
        #expect(UpdateCheck.parse("0.3") == [0, 3])
        #expect(UpdateCheck.parse("v0.1-beta") == [0, 1])
        #expect(UpdateCheck.parse("nightly") == nil)
        #expect(UpdateCheck.isNewer([0, 10], than: [0, 9]))          // 文字ではなく数で比べる
        #expect(!UpdateCheck.isNewer([0, 3, 0], than: [0, 3]))
        #expect(UpdateCheck.isNewer([1, 0, 1], than: [1, 0]))
    }

    @Test func いちばん新しい版を選びベータも数え下書きは数えない() {
        let json = Data("""
        [{"tag_name":"v0.2","html_url":"https://github.com/synchrium/Soroe/releases/tag/v0.2","draft":false,"prerelease":true},
         {"tag_name":"v0.10","html_url":"https://example.com/draft","draft":true},
         {"tag_name":"v0.1","html_url":"https://github.com/synchrium/Soroe/releases/tag/v0.1","draft":false}]
        """.utf8)
        #expect(UpdateCheck.pick(releasesJSON: json, current: "0.1") == UpdateInfo(version: "0.2", url: URL(string: "https://github.com/synchrium/Soroe/releases/tag/v0.2")!))
        #expect(UpdateCheck.pick(releasesJSON: json, current: "0.2") == nil)
        #expect(UpdateCheck.pick(releasesJSON: Data(#"{"message":"Not Found"}"#.utf8), current: "0.1") == nil)
    }

    @Test func 確かめるのは1日に1回() {
        let now = Date()
        #expect(UpdateCheck.isDue(lastChecked: nil, now: now))
        #expect(!UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-3600), now: now))
        #expect(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(-25 * 3600), now: now))
        #expect(UpdateCheck.isDue(lastChecked: now.addingTimeInterval(3600), now: now))   // 時計が戻ったとき
    }
}
