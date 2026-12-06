//
//  LogExport.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  名前を伏せて履歴を書き出す（会社などから、困ったことの「形」だけを持ち帰るため）。Windows 版の LogExport.cs と同じ決まり・同じ形。
//  ファイル・フォルダー・サーバー・共有・ユーザーの名前は「ファイル12.xlsx」「フォルダー3」のような仮の名前にする。
//  残すのは、時刻・何をした・拡張子・エラーの理由・数だけ。同じ名前はいつも同じ仮の名前になるので、流れは追える
//

import Foundation

nonisolated public final class NameMasker {
    private var map: [String: String] = [:]   // 小文字の名前 → 仮の名前
    private var originals: [String] = []      // 長い順に並べるため
    private var counters: [String: Int] = [:]
    private var pattern: NSRegularExpression?

    /// 伏せない言葉（Soroe が自分で書くもの）
    private static let keep: Set<String> = [backupDirName, "PC", "NAS", "Mac", "左", "右", "Left", "Right", "backups", "Users",
                                            "home", "Volumes", "mnt"].reduce(into: []) { $0.insert($1.lowercased()) }

    public init() {}

    /// 名前を 1 つ覚える（ファイルなら拡張子は残す）
    public func add(_ raw: String, isFile: Bool, kind: String? = nil) {
        let name = raw.trimmingCharacters(in: .whitespaces)
        let key = name.lowercased()
        guard !name.isEmpty, !Self.keep.contains(key), map[key] == nil else { return }
        if name.range(of: #"^\d{4}-\d{2}-\d{2}_\d{6}$"#, options: .regularExpression) != nil { return }   // 古い版の日時のフォルダー
        if name.range(of: #"^[A-Za-z]:$"#, options: .regularExpression) != nil { return }                 // ドライブ文字
        let k = kind ?? (isFile ? Loc.t("ファイル") : Loc.t("フォルダー"))
        counters[k, default: 0] += 1
        var ext = isFile ? (name as NSString).pathExtension : ""
        if !ext.isEmpty { ext = "." + ext }
        if ext.count > 8 || ext.contains(" ") { ext = "" }
        put(name, "\(k)\(counters[k]!)\(ext)")
        // 拡張子を取った名前も（「両方残す」の別名「議事録 (NAS 2026-11-25).docx」に出てくる）
        if !ext.isEmpty, name.count > ext.count {
            let stem = String(name.dropLast(ext.count))
            if map[stem.lowercased()] == nil, !Self.keep.contains(stem.lowercased()) { put(stem, "\(k)\(counters[k]!)") }
        }
        pattern = nil
    }

    private func put(_ name: String, _ alias: String) {
        map[name.lowercased()] = alias
        originals.append(name)
    }

    /// 「a/b/c.txt」のような相対パスの名前を全部覚える（最後はファイル）
    public func addPath(_ rel: String, lastIsFile: Bool = true) {
        let parts = rel.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        for (i, p) in parts.enumerated() { add(p, isFile: lastIsFile && i == parts.count - 1) }
    }

    /// 組の場所（/Users/名前/…・/Volumes/NAS/…・\\サーバー\共有\…）の名前を覚える
    public func addRoot(_ root: String) {
        let p = root.replacingOccurrences(of: "/", with: "\\")
        let parts = p.split(separator: "\\").map(String.init)
        if p.hasPrefix("\\\\") {
            if parts.count > 0 { add(parts[0], isFile: false, kind: Loc.t("サーバー")) }
            if parts.count > 1 { add(parts[1], isFile: false, kind: Loc.t("共有")) }
            for x in parts.dropFirst(2) { add(x, isFile: false) }
        } else if parts.count >= 2, parts[0] == "Volumes" {
            add(parts[1], isFile: false, kind: Loc.t("共有"))   // Mac の /Volumes/<共有>
            for x in parts.dropFirst(2) { add(x, isFile: false) }
        } else {
            for x in parts { add(x, isFile: false) }
        }
    }

    /// 覚えた名前を仮の名前にする（名前の区切りで、長いものから）
    public func mask(_ text: String) -> String {
        guard !map.isEmpty, !text.isEmpty else { return text }
        if pattern == nil {
            let alts = originals.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
            pattern = try? NSRegularExpression(
                pattern: #"(?<=^|[/\\\s（(「『、,:：→⇄=])("# + alts + #")(?=$|[/\\\s（(）)」』、,.:：→⇄ ])"#,
                options: [.caseInsensitive])
        }
        guard let pattern else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let word = ns.substring(with: m.range)
            out += map[word.lowercased()] ?? word
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}

nonisolated public enum LogExport {
    /// 名前を伏せた履歴を文字にする（lines は新しい順。書き出すのは古い順）
    public static func masked(pair: Pair, lines: [LogLine], crashLog: String? = nil, appVersion: String = "") -> String {
        let m = NameMasker()
        m.add(pair.name, isFile: false, kind: Loc.t("組"))
        m.addRoot(pair.left)
        m.addRoot(pair.right)
        for n in pair.names where !["PC", "NAS", "Mac", "左", "右", Loc.t("左"), Loc.t("右")].contains(n) {
            m.add(n, isFile: false, kind: Loc.t("側"))
        }
        m.add(hostName(), isFile: false, kind: Loc.t("PC名"))
        m.add(NSUserName(), isFile: false, kind: Loc.t("ユーザー"))
        for l in lines {
            m.add(l.host, isFile: false, kind: Loc.t("PC名"))
            if !l.path.isEmpty, l.path != "全体", l.path != Loc.t("全体") {
                m.addPath(l.path, lastIsFile: !["ルールを作った", "ルールを消した"].contains(l.what))
            }
        }
        for x in pair.exclude ?? [] where !x.contains("*") && !x.contains("?") { m.addPath(x, lastIsFile: false) }

        var out: [String] = []
        out.append(Loc.t("Soroe の履歴（名前を伏せたもの）"))
        out.append(Loc.f("書き出した日時: {0}　Soroe {1}　{2}", timeText(Date(), "yyyy-MM-dd HH:mm"), appVersion,
                         "macOS " + ProcessInfo.processInfo.operatingSystemVersionString))
        out.append(Loc.t("ファイル・フォルダー・サーバー・共有・ユーザー・PC の名前は、仮の名前（ファイル12.xlsx など）にしてあります。同じ名前はいつも同じ仮の名前です。"))
        out.append("")
        out.append(Loc.f("組: {0}（{1}）", m.mask(pair.name), pair.kind.label))
        out.append("  \(pair.label(.left)): \(m.mask(pair.left))")
        out.append("  \(pair.label(.right)): \(m.mask(pair.right))")
        out.append(Loc.f("  消してよい側: {0}", pair.deletableText)
                   + Loc.f("　古い版の置き場所: {0}", pair.backup == "local" ? Loc.t("この Mac") : Loc.t("それぞれの側"))
                   + Loc.f("　外すもの: {0} 個", pair.exclude?.count ?? 0))
        out.append("")
        out.append(Loc.f("履歴（古い順、{0} 行）", lines.count))
        for l in lines.reversed() {
            out.append([l.time, m.mask(l.host), Loc.t(l.what), m.mask(l.path), m.mask(l.detail)].joined(separator: "\t"))
        }
        if let crashLog, !crashLog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append("")
            out.append(Loc.t("落ちたときの記録（crash.log）"))
            out.append(m.mask(crashLog))
        }
        return out.joined(separator: "\n") + "\n"
    }
}
