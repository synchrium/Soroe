//
//  Transfer.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  設定の書き出し・読み込み（組とルール）。Windows 版と同じ形の 1 つの JSON なので、どちらで書き出してもどちらでも読める。
//  前回の記録（その PC での状態）と履歴は入れない：別の PC で使うと間違った判断になるため。
//  読み込むときは今の組を上書きしない（同じ名前なら「名前 (2)」）
//

import Foundation

nonisolated public struct SettingsFile: Codable, Sendable {
    /// 「settings」（Soroe の設定のファイルのしるし。読むときはこれが無ければ断る）
    public var soroe: String?
    public var version: Int?
    public var exportedAt: String?
    public var pairs: [String: Pair]?
    public var rules: [String: [Rule]]?

    enum CodingKeys: String, CodingKey {
        case soroe, version, pairs, rules
        case exportedAt = "exported_at"
    }

    public init(pairs: [String: Pair] = [:], rules: [String: [Rule]] = [:]) {
        soroe = "settings"
        version = 1
        exportedAt = timeText(Date(), "yyyy-MM-dd'T'HH:mm:ss")
        self.pairs = pairs
        self.rules = rules
    }

    /// 書き出したものを読む（Soroe の設定でなければ止める）
    public static func parse(_ data: Data) throws -> SettingsFile {
        guard let f = try? JSONDecoder().decode(SettingsFile.self, from: data), f.soroe == "settings", f.pairs != nil else {
            throw RunError.notAllowed(Loc.t("Soroe の設定のファイルではありません"))
        }
        if (f.version ?? 1) > 1 {
            throw RunError.notAllowed(Loc.t("新しい版の Soroe で書き出した設定です。Soroe を新しくしてから読み込んでください"))
        }
        return f
    }
}

/// 読み込んだ 1 つの組（どの名前で入れたか・場所が見つかるか）
nonisolated public struct ImportedPair: Sendable, Hashable {
    public var original: String
    public var name: String
    public var renamed: Bool
    public var found: Bool
    public var rules: Int
}

nonisolated extension Store {
    /// 組とルールを 1 つの JSON にする（names が nil なら全部）
    public func exportSettings(_ names: [String]? = nil) throws -> Data {
        let dict = try pairDict()
        var f = SettingsFile()
        for (n, p) in dict where names?.contains(n) ?? true {
            f.pairs?[n] = p
            let r = try rules(n)
            if !r.isEmpty { f.rules?[n] = r }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(f)
    }

    /// 読み込む。今の組は上書きしない（同じ名前なら「名前 (2)」）。履歴に残す
    @discardableResult
    public func importSettings(_ f: SettingsFile) throws -> [ImportedPair] {
        var dict = try pairDict()
        var out: [ImportedPair] = []
        for (orig, p0) in (f.pairs ?? [:]).sorted(by: { $0.key < $1.key }) {
            var p = p0
            var name = orig
            var n = 2
            while dict[name] != nil { name = "\(orig) (\(n))"; n += 1 }
            p.name = name
            // 片方がもう片方の中にあるなど、作れない組は入れない
            let problems = pairProblems(name: name, left: p.left, right: p.right, existing: Array(dict.keys))
            if !problems.isEmpty && !problems.allSatisfy({ $0.contains(Loc.t("既にあります")) }) { continue }
            dict[name] = p
            let rs = f.rules?[orig] ?? []
            if !rs.isEmpty { try saveRules(name, rs) }
            var isDir: ObjCBool = false
            let found = FileManager.default.fileExists(atPath: p.left, isDirectory: &isDir) && isDir.boolValue
                && FileManager.default.fileExists(atPath: p.right, isDirectory: &isDir) && isDir.boolValue
            out.append(ImportedPair(original: orig, name: name, renamed: name != orig, found: found, rules: rs.count))
        }
        try save(dict, "pairs.json")
        for x in out {
            appendLog(x.name, "組を読み込んだ", "", (x.renamed ? Loc.f("「{0}」と同じ名前があったので「{1}」で、", x.original, x.name) : "")
                      + Loc.f("ルール {0} 個", x.rules) + (x.found ? "" : Loc.t("、この PC では場所が見つかりません（設定で場所を変えてください）")))
        }
        return out
    }
}
