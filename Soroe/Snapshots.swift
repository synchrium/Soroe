//
//  Snapshots.swift
//  Soroe
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  確かめ用（デバッグ版だけ）：SOROE_SNAPSHOT=フォルダー で起動すると、お試しの中身で画面を PNG に書き出して終わる
//  SSH 越しなど、画面を見られないときに見た目を確かめるため
//

#if DEBUG
import AppKit
import SwiftUI

enum Snapshots {
    static var folder: String? { ProcessInfo.processInfo.environment["SOROE_SNAPSHOT"] }

    @MainActor
    static func runIfAsked() {
        if ProcessInfo.processInfo.environment["SOROE_SELFTEST"] != nil {
            Task { @MainActor in exit(await selfTest() ? 0 : 1) }
            return
        }
        guard let out = folder else { return }
        do {
            try render(to: out)
            print("✓ 書き出しました: \(out)")
            exit(0)
        } catch {
            print("書き出せませんでした: \(error)")
            exit(1)
        }
    }

    /// お試しの中身：仕事のファイル風に、衝突・初回の片方だけ・消えた・コピー
    static func fixture() throws -> (Pair, Plan, Store) {
        let fm = FileManager.default
        let root = (NSTemporaryDirectory() as NSString).appendingPathComponent("soroe-snapshot")
        try? fm.removeItem(atPath: root)
        let mac = root + "/client", nas = root + "/server", home = root + "/home"
        func put(_ base: String, _ rel: String, _ text: String, _ date: Date) throws {
            let p = base + "/" + rel
            try fm.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: p, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: p)
        }
        let old = Date(timeIntervalSince1970: 1_763_000_000)
        let save = "見積/2026/見積書_A社.xlsx"
        let gone = "資料/会議メモ.docx"
        for b in [mac, nas] {
            try put(b, save, "見積 1", old)
            try put(b, gone, "memo", old)
            try put(b, "テンプレート/社内書式.dotx", "template", old)
        }
        let pair = Pair(name: "仕事", left: mac, right: nas, kind: .both, main: .right,
                        names: ["Mac", "NAS"], allowDelete: [.left])
        let store = Store(home: home)
        // 1 回そろえた記録
        let first = try Planner(pair: pair).plan(state: SyncState(), rules: [])
        try Runner(pair: pair, plan: first, state: SyncState(), store: store).run()
        // そのあと：両方で見積書が変わった・Mac で会議メモを消した・Mac で提案書を足した
        try put(mac, save, "見積 2（Mac で直した）", Date(timeIntervalSince1970: 1_763_442_120))
        try put(nas, save, "見積 2（別の PC で直した）!!", Date(timeIntervalSince1970: 1_763_448_000))
        try fm.removeItem(atPath: mac + "/" + gone)
        try put(mac, "資料/提案書.pptx", "proposal", Date())
        let plan = try Planner(pair: pair).plan(state: try store.state(pair.name), rules: [])
        return (pair, plan, store)
    }

    @MainActor
    static func render(to out: String) throws {
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let (pair, plan, store) = try fixture()
        let conflict = plan.items.first { $0.question == .conflict }!
        let gone = plan.items.first { $0.question == .gone }!

        for dark in [false, true] {
            NSApp?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let suffix = dark ? "dark" : "light"
            let scheme: ColorScheme = dark ? .dark : .light

            func card(_ it: PlanItem, remember: Bool) -> some View {
                ConflictCard(pair: pair, item: it, position: 1, total: 2, sides: plan.sides,
                             onAnswer: { _, _ in }, onBack: nil, onClose: {}, startRemembering: remember)
            }
            try save(card(conflict, remember: false), scheme, "\(out)/card-conflict-\(suffix).png")
            try save(card(conflict, remember: true), scheme, "\(out)/card-conflict-rule-\(suffix).png")
            try save(card(gone, remember: false), scheme, "\(out)/card-gone-\(suffix).png")

            let model = AppModel()
            model.pairs = [pair]
            model.selected = pair.name
            model.plan = plan
            model.log = store.log(pair.name)
            model.syncedAt = try store.state(pair.name).syncedAt
            try save(PairView(model: model, pair: pair, scrolls: false).frame(width: 980), scheme, "\(out)/main-\(suffix).png")

            var sum = RunSummary()
            sum.copy = 3
            sum.keep = 1
            sum.backedUp = 1
            sum.backupPlaces = ["NAS の _Soroe_古い版/2026-11-19_222129"]
            try save(DoneSheet(pair: pair, summary: sum, counts: [.left: 7956, .right: 7956], at: Date(), seconds: 4,
                               rulesMade: 1, onClose: {}, joinedAtStart: true), scheme, "\(out)/done-\(suffix).png")
            let rules = [Rule(folder: "見積", q: .conflict, a: "n"), Rule(folder: "見積/2026", q: .conflict, a: "b"),
                         Rule(folder: "テンプレート", q: .conflict, a: "r"), Rule(folder: "資料", q: .only, a: "c"),
                         Rule(folder: "", q: .gone, a: "r")]
            try save(RulesSheet(pair: pair, rules: rules, onRemove: { _ in }, onClose: {}), scheme, "\(out)/rules-\(suffix).png")
            try save(UpdateBanner(info: UpdateInfo(version: "0.2", url: URL(string: "https://github.com/synchrium/Soroe/releases")!), onSkip: {}, onClose: {}).frame(width: 980), scheme, "\(out)/update-\(suffix).png")
            let rv = RunReview(count: 64, risky: 60, total: 120, quietOnly: false)
            try save(ReviewSheet(pair: pair, review: rv, onRun: {}, onCancel: {}), scheme, "\(out)/review-mass-\(suffix).png")
        }
    }

    /// ボタンの流れを、画面を使わずに同じ順番でたどる：見なおす → そろえる → カード 2 枚（2 枚目はルールにする）→ 確かめ → そろえる
    @MainActor
    static func selfTest() async -> Bool {
        var ok = true
        func expect(_ c: Bool, _ what: String) {
            print((c ? "  ✓ " : "  ✗ ") + what)
            if !c { ok = false }
        }
        func wait(_ what: String, _ cond: () -> Bool) async {
            for _ in 0..<100 where !cond() { try? await Task.sleep(for: .milliseconds(50)) }
            if !cond() { expect(false, "待ちきれなかった: \(what)") }
        }
        do {
            let (pair, _, store) = try fixture()
            setenv("SOROE_HOME", store.home, 1)
            try JSONEncoder().encode([pair.name: pair]).write(to: URL(fileURLWithPath: store.home + "/pairs.json"))
            let model = AppModel()
            model.reload()
            await wait("一覧") { !model.checking && model.plan != nil }
            expect(model.asks.count == 2, "聞くことは 2 件（消えた・衝突）")

            model.startSync()
            guard let first = model.currentCard else { expect(false, "1 枚目のカード"); return false }
            expect(first.question == .gone, "1 枚目は「消えた」: \(first.path)")
            model.answer(first, key: "r", ruleFolder: nil)
            guard let second = model.currentCard else { expect(false, "2 枚目のカード"); return false }
            expect(second.question == .conflict, "2 枚目は「衝突」: \(second.path)")
            model.answer(second, key: "n", ruleFolder: "見積")
            expect(model.currentCard == nil, "カードは終わり")
            await wait("確かめ") { model.review != nil }
            expect(model.review?.risky == 1, "消す・上書きは 1 件（衝突で Mac を上書き）: \(model.review.map { "\($0.risky)" } ?? "-")")
            model.run()
            await wait("そろえる") { !model.running && model.result != nil }
            await wait("見なおす") { !model.checking }
            let sum = model.result
            expect(sum?.errors.isEmpty == true, "エラーなし: \(sum?.text ?? "-")")
            let read = { (b: String, r: String) in try? String(contentsOfFile: b + "/" + r, encoding: .utf8) }
            expect(read(pair.left, "資料/会議メモ.docx") == "memo", "Mac に会議メモが戻った")
            expect(read(pair.left, "見積/2026/見積書_A社.xlsx")?.contains("別の PC") == true, "見積書は新しい NAS の版")
            expect(read(pair.right, "資料/提案書.pptx") == "proposal", "NAS に提案書が増えた")
            expect((try? store.rules(pair.name))?.contains { $0.folder == "見積" && $0.q == .conflict && $0.a == "n" } == true,
                   "ルール「見積」で衝突 → 新しい方")
            expect(model.plan?.items.isEmpty == true, "見なおすと、そろっている")
            let whats = store.log(pair.name).map(\.what)
            expect(whats.contains("ルールを作った") && whats.contains("同期が終わった"), "履歴にルールと終わりが残った")
        } catch {
            expect(false, "途中で失敗: \(error)")
        }
        print(ok ? "✓ 流れの確かめ：全部 OK" : "✗ 流れの確かめ：NG あり")
        return ok
    }

    @MainActor
    static func save(_ view: some View, _ scheme: ColorScheme, _ path: String) throws {
        let v = view
            .environment(\.colorScheme, scheme)
            .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.96))
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: URL(fileURLWithPath: path))
    }
}
#endif
