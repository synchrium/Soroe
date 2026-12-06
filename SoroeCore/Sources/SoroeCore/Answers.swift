//
//  Answers.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  聞くことへの答え（記号と言葉）と「今後もこうする」のルール作り。記号は CLI と同じなので、ルールを共有できる
//

import Foundation

/// 答え 1 つ（記号と、画面に出す言葉）
nonisolated public struct Answer: Sendable, Hashable, Identifiable {
    public var key: String
    public var text: String

    public var id: String { key }
}

/// {L}・{R} は左右、{X} は起きた側、{Y} はその相手、{M} は正の側の名前に置きかえる
nonisolated let answerTemplates: [Question: [(String, String)]] = [
    .conflict: [("l", "{L} を使う"), ("r", "{R} を使う"), ("n", "新しい方を使う"), ("b", "両方残す"), ("s", "今回は飛ばす")],
    .only: [("c", "{Y} にもコピー"), ("d", "{X} から消す（古い版へ）"), ("s", "今回は飛ばす")],
    .gone: [("d", "{Y} からも消す（古い版へ）"), ("r", "{X} に戻す"), ("s", "今回は飛ばす")],
    .overwrite: [("o", "{M} を上書き"), ("k", "{M} の今のままにする"), ("b", "両方残す"), ("s", "今回は飛ばす")],
]

nonisolated extension Pair {
    /// 答えの記号を言葉にする（「Mac にもコピー」など）
    public func answerText(_ q: Question, on: SideID?, key: String) -> String {
        // 表は日本語のまま持ち、使うときに訳す
        guard let raw = answerTemplates[q]?.first(where: { $0.0 == key })?.1 else { return key }
        let t = Loc.t(raw)
        return t.replacingOccurrences(of: "{L}", with: label(.left))
            .replacingOccurrences(of: "{R}", with: label(.right))
            .replacingOccurrences(of: "{X}", with: on.map(label) ?? "")
            .replacingOccurrences(of: "{Y}", with: on.map { label($0.other) } ?? "")
            .replacingOccurrences(of: "{M}", with: label(mainSide))
    }

    /// ルールの答えの言葉。片方だけ・消えたは、どちらの側でも当てはまる言い方にする
    public func ruleText(_ q: Question, _ a: String) -> String {
        switch (q, a) {
        case (.only, "c"): Loc.t("相手にもコピー")
        case (.only, "d"): Loc.t("ある側から消す（古い版へ）")
        case (.gone, "d"): Loc.t("もう片方からも消す（古い版へ）")
        case (.gone, "r"): Loc.t("消えた側に戻す")
        default: answerText(q, on: nil, key: a)
        }
    }

    /// 選べる答え。消してはいけない側（ネットワーク上の場所など）を消す答えは出さない
    public func answers(_ q: Question, on: SideID?) -> [Answer] {
        (answerTemplates[q] ?? []).compactMap { key, _ in
            if key == "d", q == .only, let on, !canDelete(on) { return nil }
            if key == "d", q == .gone, let on, !canDelete(on.other) { return nil }
            return Answer(key: key, text: answerText(q, on: on, key: key))
        }
    }
}

/// ルールにできるフォルダー（近い順、最後は全体の ""）
nonisolated public func ruleFolders(for path: String) -> [String] {
    let dir = (path as NSString).deletingLastPathComponent
    let parts = dir.isEmpty ? [] : dir.split(separator: "/").map(String.init)
    return stride(from: parts.count, to: 0, by: -1).map { parts[0..<$0].joined(separator: "/") } + [""]
}

nonisolated extension Store {
    /// 「今後もこうする」：ルールを足して保存し、履歴に残す（同じフォルダー・同じ種類のルールは置きかえる）
    @discardableResult
    public func addRule(pair: Pair, item: PlanItem, answer: String, folder: String) throws -> Rule {
        guard let q = item.question else { throw RunError.badAnswer(item.path, answer) }
        let r = Rule(folder: folder, q: q, a: answer)
        var rules = try self.rules(pair.name)
        rules.removeAll { $0.folder == r.folder && $0.q == r.q }
        rules.append(r)
        try saveRules(pair.name, rules)
        appendLog(pair.name, "ルールを作った", folder.isEmpty ? Loc.t("全体") : folder,
                  Loc.f("{0}とき → {1}（{2} で）", q.label, pair.answerText(q, on: item.on, key: answer), item.path))
        return r
    }

    /// ルールを消す（次からはまた聞く）。履歴に残す
    public func removeRule(pair: Pair, _ rule: Rule) throws {
        var rules = try self.rules(pair.name)
        rules.removeAll { $0 == rule }
        try saveRules(pair.name, rules)
        appendLog(pair.name, "ルールを消した", rule.folder.isEmpty ? Loc.t("全体") : rule.folder,
                  Loc.f("{0}とき → {1}（次からはまた聞きます）", rule.q.label, pair.ruleText(rule.q, rule.a)))
    }
}
