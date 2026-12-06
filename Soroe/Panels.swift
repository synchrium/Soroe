//
//  Panels.swift
//  Soroe
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  「そろいました」（モックの ④）：Mac と NAS の 2 枚がピタッと合わさって、やったことの数と古い版の場所
//  ルールの木（モックの ③）：答えるたびに育ったルールをフォルダーの木で。選んだフォルダーで効くルール（近いほうが勝つ）を見せる
//

import SwiftUI

// MARK: - そろいました

/// sheet(item:) 用の入れ物
struct DoneBox: Identifiable {
    let summary: RunSummary
    var id: String { "done" }
}

struct DoneSheet: View {
    let pair: Pair
    let summary: RunSummary
    let counts: [SideID: Int]
    let at: Date
    let seconds: Double
    let rulesMade: Int
    var onClose: () -> Void
    /// 画像の確かめ用：初めから合わさった形で描く
    var joinedAtStart = false

    @State private var joined = false
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    var ok: Bool { summary.errors.isEmpty && summary.stopped == nil }

    var title: String {
        if summary.stopped != nil { return Loc.t("途中で止めました") }
        return ok ? Loc.t("そろいました") : Loc.t("終わりました（エラーあり）")
    }

    var body: some View {
        VStack(spacing: 24) {
            panels
            VStack(spacing: 6) {
                Text(title)
                    .sfont(.largeTitle, bold: true)
                    .foregroundStyle(ok ? Color.soroeGreen : Color.soroeOrange)
                Text("\(pair.name) · \(at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Loc.locale))) · \(secondsText)")
                    .sfont(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                stat(summary.copy, Loc.t("コピー"))
                stat(summary.keep, Loc.t("両方残す"))
                stat(summary.delete, Loc.t("削除"))
                stat(rulesMade, Loc.t("新しいルール"))
            }
            note
            if let why = summary.stopped {
                Label(why, systemImage: "pause.circle.fill")
                    .sfont(.callout)
                    .foregroundStyle(Color.soroeOrange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.soroeOrangeSoft, in: .rect(cornerRadius: 6))
            }
            if !summary.errors.isEmpty { errors }
            Button(Loc.t("閉じる"), action: onClose)
                .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                .tint(ok ? Color.soroeGreen : Color.soroeOrange)
                .soroeControlSize()
                .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(width: 640 * scale)
        .sfont(.body)
        .focusEffectDisabled()
        .onAppear {
            if joinedAtStart { joined = true; return }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72).delay(0.15)) { joined = true }
        }
    }

    var secondsText: String {
        seconds < 1 ? Loc.t("1 秒以内") : Loc.f("{0} 秒", Int(seconds.rounded()))
    }

    /// 左右の 2 枚。初めは離れていて、ピタッと合わさるとまん中に ✓
    var panels: some View {
        HStack(spacing: 0) {
            sidePanel(.left)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16))
                .offset(x: joined ? 0 : -60)
            ZStack {
                Rectangle().fill(Color.soroeGreenSoft)
                Image(systemName: ok ? "checkmark" : "exclamationmark")
                    .font(.system(size: 26 * scale, weight: .heavy))
                    .foregroundStyle(ok ? Color.soroeGreen : Color.soroeOrange)
                    .scaleEffect(joined ? 1 : 0.2)
                    .opacity(joined ? 1 : 0)
            }
            .frame(width: joined ? 64 * scale : 0)
            sidePanel(.right)
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 16, topTrailingRadius: 16))
                .offset(x: joined ? 0 : 60)
        }
        .fixedSize(horizontal: false, vertical: true)
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .frame(maxWidth: 560 * scale)
    }

    func sidePanel(_ side: SideID) -> some View {
        VStack(spacing: 8) {
            Image(systemName: sideIcon(pair, side))
                .font(.system(size: 28 * scale))
                .frame(height: 36 * scale)
                .foregroundStyle(side == .left ? Color.soroeBlue : Color.soroeGreen)
            Text(pair.label(side)).sfont(.title3, bold: true)
            Text(counts[side].map { Loc.f("{0} 個", $0.formatted(.number.locale(Loc.locale))) } ?? "").sfont(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)   // 左右の高さをそろえる
        .background(Color.soroeChip)
    }

    func stat(_ n: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").sfont(.largeTitle, bold: true).monospacedDigit()
            Text(label).sfont(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.soroeChip, in: .rect(cornerRadius: 8))
    }

    /// 古い版をどこに残したか（安心のため、いつも言う）
    var note: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark.shield").foregroundStyle(Color.soroeBlue)
            Group {
                if summary.backedUp == 0 && summary.delete == 0 {
                    Text(Loc.t("上書き・削除はありませんでした。前の版はそのままです。"))
                } else {
                    Text(Loc.f("上書き・削除した {0} 個の前の版は、{1} に残してあります。", summary.backedUp, summary.backupPlaces.joined(separator: Loc.t("・"))))
                }
            }
            .sfont(.callout)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.soroeBlueSoft.opacity(0.5), in: .rect(cornerRadius: 8))
    }

    var errors: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(summary.errors.prefix(5).enumerated()), id: \.offset) { _, e in
                Text("✗ \(e.path.isEmpty ? "" : e.path + ": ")\(e.message)")
                    .sfont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if summary.errors.count > 5 {
                Text(Loc.f("…ほか {0} 件（メッセージ欄に全部あります）", summary.errors.count - 5)).sfont(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - ルールの木

struct RulesSheet: View {
    let pair: Pair
    let rules: [Rule]
    var onRemove: (Rule) -> Void
    var onClose: () -> Void

    @State private var selected = ""
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    /// 木の 1 行（フォルダー）
    struct Node: Identifiable {
        var path: String
        var depth: Int
        var rules: [Rule]
        var id: String { path }
        var name: String { path.isEmpty ? Loc.t("全体") : (path as NSString).lastPathComponent }
    }

    /// ルールのあるフォルダーと、その上のフォルダー全部を、木の順に並べる
    var nodes: [Node] {
        var paths: Set<String> = [""]
        for r in rules where !r.folder.isEmpty {
            let parts = r.folder.split(separator: "/").map(String.init)
            for i in 1...parts.count { paths.insert(parts[0..<i].joined(separator: "/")) }
        }
        return paths.sorted { a, b in
            a.split(separator: "/").lexicographicallyPrecedes(b.split(separator: "/")) { $0.localizedStandardCompare($1) == .orderedAscending }
        }.map { p in
            Node(path: p, depth: p.isEmpty ? 0 : p.split(separator: "/").count, rules: rules.filter { $0.folder == p })
        }
    }

    /// 選んだフォルダーの上にあるフォルダー（自分も入れる）
    func chain(_ path: String) -> [String] {
        [""] + ruleFolders(for: path + "/x").dropLast().reversed()
    }

    /// そのフォルダーで効くルール（いちばん近いもの）
    func winner(_ q: Question, at path: String) -> Rule? {
        matchRule(rules, path: path + "/x", q: q)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Loc.f("{0} のルール", pair.name)).sfont(.title2, bold: true)
                Text(Loc.f("答えるたびに育ったルール · {0} 個", rules.count)).sfont(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            HStack(alignment: .top, spacing: 20) {
                tree
                aside.frame(width: 300 * scale)
            }
            HStack {
                Text(Loc.t("ルールは、聞かれたときに「今後もこうする」（キー !）で増えます。消すと、次からはまた聞きます。"))
                    .sfont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(Loc.t("閉じる"), action: onClose)
                    .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                    .soroeControlSize()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 900 * scale)
        .sfont(.body)
        .focusEffectDisabled()
        .onAppear {
            // 初めは、いちばん深いルールのフォルダーを選んでおく（近いほうが勝つが見えるように）
            if selected.isEmpty { selected = rules.max { $0.folder.count < $1.folder.count }?.folder ?? "" }
        }
    }

    var tree: some View {
        VStack(alignment: .leading, spacing: 2) {
            if rules.isEmpty {
                Text(Loc.t("まだルールはありません。いまは全部、聞いてから決めます。"))
                    .sfont(.callout).foregroundStyle(.secondary)
                    .padding(16)
            }
            ForEach(nodes) { n in
                let onPath = chain(selected).contains(n.path)
                Button {
                    selected = n.path
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: n.path.isEmpty ? "square.stack.3d.up" : "folder")
                            .foregroundStyle(onPath ? Color.soroeGreen : .secondary)
                        Text(n.name).sfont(.body, bold: true)
                        if n.path.isEmpty && n.rules.isEmpty {
                            chip(Loc.t("決めていない → 聞く"), fg: .secondary, bg: Color.primary.opacity(0.06), border: .clear)
                        }
                        ForEach(n.rules, id: \.self) { r in
                            ruleChip(r, active: onPath && winner(r.q, at: selected) == r)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12 + CGFloat(n.depth) * 24 * scale)
                    .padding(.trailing, 12)
                    .frame(minHeight: 40 * scale)
                    .background(n.path == selected ? Color.soroeGreenSoft : (onPath ? Color.soroeGreenSoft.opacity(0.4) : .clear),
                                in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.soroeChip, in: .rect(cornerRadius: 8))
    }

    func ruleChip(_ r: Rule, active: Bool) -> some View {
        HStack(spacing: 6) {
            Text("\(r.q.label) → \(ruleText(r.q, r.a))")
            Button {
                onRemove(r)
            } label: {
                Image(systemName: "xmark.circle.fill").opacity(0.6)
            }
            .buttonStyle(.plain)
            .help(Loc.t("このルールを消す（次からはまた聞きます）"))
        }
        .sfont(.caption, bold: true)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .foregroundStyle(active ? Color.soroeGreen : Color.soroeBlueDark)
        .background(active ? Color.soroeGreenSoft : Color.soroeBlueSoft, in: .capsule)
        .overlay(Capsule().strokeBorder(active ? Color.soroeGreen : .clear, lineWidth: 2))
    }

    /// ルールの答えの言葉（中身の pair.ruleText と同じ）
    func ruleText(_ q: Question, _ a: String) -> String { pair.ruleText(q, a) }

    func chip(_ text: String, fg: Color, bg: Color, border: Color) -> some View {
        Text(text)
            .sfont(.caption, bold: true)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(fg)
            .background(bg, in: .capsule)
    }

    /// 右：近いほうが勝つ、の説明と、選んだフォルダーでどれが効くか
    var aside: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text(Loc.t("いちばん近いフォルダーのルールが勝つ")).sfont(.headline)
                Text(Loc.t("全体で大まかに決めてから、例外を足していけます。")).sfont(.callout).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.soroeBlueSoft.opacity(0.5), in: .rect(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 10) {
                Text(Loc.f("「{0}」の中では", selected.isEmpty ? Loc.t("全体") : selected)).sfont(.caption, bold: true).foregroundStyle(.secondary)
                ForEach([Question.conflict, .gone, .only, .overwrite], id: \.self) { q in
                    let along = chain(selected).compactMap { f in rules.first { $0.folder == f && $0.q == q } }
                    if !along.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(q.label + Loc.t("とき")).sfont(.caption).foregroundStyle(.secondary)
                            ForEach(Array(along.enumerated()), id: \.offset) { i, r in
                                let last = i == along.count - 1
                                Text("\(r.folder.isEmpty ? Loc.t("全体") : r.folder) → \(ruleText(q, r.a))\(last ? Loc.t("（これが効く）") : "")")
                                    .sfont(.callout, bold: last)
                                    .fixedSize(horizontal: false, vertical: true)   // 長いときは折り返す
                                    .strikethrough(!last)
                                    .foregroundStyle(last ? Color.soroeGreen : .secondary)
                                    .padding(.horizontal, last ? 8 : 0).padding(.vertical, last ? 4 : 0)
                                    .background(last ? Color.soroeGreenSoft : .clear, in: .rect(cornerRadius: 8))
                            }
                        }
                    }
                }
                Text(Loc.t("ルールの無い場面は、いつも聞きます。")).sfont(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.soroeChip, in: .rect(cornerRadius: 8))
        }
    }
}
