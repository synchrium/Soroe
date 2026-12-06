//
//  ConflictCard.swift
//  Soroe
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  聞くことのカード（モックの ②）：左右の版を並べて、答えを選ぶ。「今後もこうする」でフォルダーの階段が出て、
//  どこのルールにするかをその場で選べる。キーは CLI と同じ記号（l・r・n・b・c・d・o・k）、! で「今後もこうする」
//

import SwiftUI

struct ConflictCard: View {
    let pair: Pair
    let item: PlanItem
    /// 何枚目か・全部で何枚か
    let position: Int
    let total: Int
    let sides: [SideID: SideScan]
    var onAnswer: (_ key: String, _ ruleFolder: String?) -> Void
    var onBack: (() -> Void)?
    var onClose: () -> Void
    /// 初めから「今後もこうする」を開いておく（画像の確かめ用）
    var startRemembering = false

    @State private var choice: String?
    @State private var remember: Bool
    @State private var level = 0
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    init(pair: Pair, item: PlanItem, position: Int, total: Int, sides: [SideID: SideScan],
         onAnswer: @escaping (_ key: String, _ ruleFolder: String?) -> Void, onBack: (() -> Void)?,
         onClose: @escaping () -> Void, startRemembering: Bool = false) {
        self.pair = pair
        self.item = item
        self.position = position
        self.total = total
        self.sides = sides
        self.onAnswer = onAnswer
        self.onBack = onBack
        self.onClose = onClose
        self.startRemembering = startRemembering
        _remember = State(initialValue: startRemembering)
    }

    var question: Question { item.question ?? .conflict }
    var choices: [Answer] { pair.answers(question, on: item.on).filter { $0.key != "s" } }
    var folders: [String] { ruleFolders(for: item.path) }
    var canDecide: Bool { choice != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            versions
            if hiddenDelete {
                Label(Loc.f("{0} では消さない設定なので、消す答えは出していません", protectedLabel), systemImage: "lock.fill")
                    .sfont(.callout).foregroundStyle(.secondary)
            }
            answerButtons
            rememberToggle
            if remember { ladder }
            footer
        }
        .padding(28)
        .frame(width: 760 * scale)   // 文字の大きさに合わせて広げる
        .sfont(.body)
        .focusEffectDisabled()   // 四角い青い枠（キーボードの印）は角の丸いボタンに合わないので出さない
        .onAppear { choice = choice ?? defaultChoice }
    }

    // ---------------------------------------------------------------- 見出し

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Loc.f("聞くこと {0} / {1} · {2}", position, total, question.label))
                .sfont(.caption, bold: true)
                .foregroundStyle(Color.soroeOrange)
            Text(item.path)
                .sfont(.title2, bold: true)
                .lineLimit(3)
                .textSelection(.enabled)
            Text(explanation)
                .sfont(.callout)
                .foregroundStyle(.secondary)
        }
    }

    var explanation: String {
        let L = pair.label(.left), R = pair.label(.right)
        let X = item.on.map(pair.label) ?? "", Y = item.on.map { pair.label($0.other) } ?? ""
        let M = pair.label(pair.mainSide), S = pair.label(pair.mainSide.other)
        return switch question {
        case .conflict where item.why == bothDiffer:
            Loc.f("{0} と {1} の両方にあって、中身が違います。どちらを残しますか？", L, R)
        case .conflict: Loc.f("前回そろえたあと、{0} と {1} の両方で中身が変わりました。どちらを残しますか？", L, R)
        case .only: Loc.f("初めての同期で、{0} にだけあります。{1} にもコピーしますか？", X, Y)
        case .gone where hiddenDelete:
            Loc.f("前回はあったのに、{0} で消えました。{1} では消さない設定なので、{2} から {3} に戻しますか？", X, Y, Y, X)
        case .gone: Loc.f("前回はあったのに、{0} で消えました。{1} からも消しますか、それとも {2} に戻しますか？", X, Y, X)
        case .overwrite: Loc.f("{0} と {1} で中身が違います。{2} を上書きしますか？（{3}）", S, M, M, item.why)
        }
    }

    // ---------------------------------------------------------------- 左右の版

    var newer: SideID? {
        guard let l = sides[.left]?.files[item.path], let r = sides[.right]?.files[item.path] else { return nil }
        if abs(l.mtime - r.mtime) <= 2 { return nil }
        return l.mtime > r.mtime ? .left : .right
    }

    var versions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                VersionPanel(pair: pair, side: .left, info: sides[.left]?.files[item.path],
                             isNewer: newer == .left, picked: picked.contains(.left),
                             onOpen: { OpenCopy.open(pair, sides, .left, item.path) })
                VersionPanel(pair: pair, side: .right, info: sides[.right]?.files[item.path],
                             isNewer: newer == .right, picked: picked.contains(.right),
                             onOpen: { OpenCopy.open(pair, sides, .right, item.path) })
            }
            // 両方に版があり、FileMerge が入っていれば、写しを並べて比べられる
            if OpenCopy.has(sides, .left, item.path) && OpenCopy.has(sides, .right, item.path) && OpenCopy.fileMerge() != nil {
                Button(Loc.t("左右を比べる（FileMerge）")) { OpenCopy.compare(pair, sides, item.path) }
                    .buttonStyle(.link)
                    .help(Loc.t("両方の版の写しを FileMerge で並べます（読み取り専用。本物には触りません）"))
            }
        }
    }

    /// 選んだ答えで残る側（枠を付ける）
    var picked: Set<SideID> {
        guard let c = choice else { return [] }
        switch (question, c) {
        case (.conflict, "l"): return [.left]
        case (.conflict, "r"): return [.right]
        case (.conflict, "n"): return newer.map { [$0] } ?? [.left]
        case (.conflict, "b"), (.overwrite, "b"): return [.left, .right]
        case (.overwrite, "o"): return [pair.mainSide.other]
        case (.overwrite, "k"): return [pair.mainSide]
        case (.only, "c"), (.gone, "r"): return [.left, .right]
        default: return []
        }
    }

    // ---------------------------------------------------------------- 答え

    /// 消してはいけない側なので「消す」を出していない
    var hiddenDelete: Bool {
        (question == .only || question == .gone) && !choices.contains { $0.key == "d" }
    }

    var protectedLabel: String {
        guard let on = item.on else { return "" }
        return pair.label(question == .gone ? on.other : on)
    }

    /// 初めに選んでおく答え（いちばん安全なもの）
    var defaultChoice: String? {
        switch question {
        case .conflict: newer == nil ? "b" : "n"
        case .only: "c"
        case .gone: "r"
        case .overwrite: "b"
        }
    }

    var answerButtons: some View {
        HStack(spacing: 10) {
            ForEach(choices) { a in
                let on = choice == a.key
                Button {
                    choice = a.key
                } label: {
                    VStack(spacing: 3) {
                        Text(a.text).sfont(.callout, bold: true)
                        Text(sub(for: a.key)).sfont(.caption2).opacity(0.85)
                    }
                    .frame(maxWidth: choices.count <= 2 ? 260 : .infinity, minHeight: 52)
                    .padding(.horizontal, 6)
                    .foregroundStyle(on ? Color.soroeOnBlue : Color.primary)
                    .background(on ? Color.soroeBlue : Color.soroeChip, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.soroeBlue : Color.primary.opacity(0.15),
                                                                             lineWidth: on ? 2 : 1))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character(a.key)), modifiers: [])
                .help(Loc.f("キー: {0}", a.key))
            }
            if choices.count <= 2 { Spacer(minLength: 0) }
        }
    }

    /// ボタンの下の小さな説明
    func sub(for key: String) -> String {
        let L = sides[.left]?.files[item.path], R = sides[.right]?.files[item.path]
        switch (question, key) {
        case (.conflict, "l"): return L.map { shortTime($0.mtime) + Loc.t(" の版") } ?? ""
        case (.conflict, "r"): return R.map { shortTime($0.mtime) + Loc.t(" の版") } ?? ""
        case (.conflict, "n"): return newer.map { Loc.f("いまは {0}", pair.label($0)) } ?? Loc.t("日時はほぼ同じ")
        case (.conflict, "b"), (.overwrite, "b"): return Loc.t("片方は別名で")
        case (_, "d"): return Loc.t("古い版へ退避")
        case (.only, "c"): return item.on.map { Loc.f("{0} に同じものを置く", pair.label($0.other)) } ?? ""
        case (.gone, "r"): return item.on.map { Loc.f("{0} からコピーし直す", pair.label($0.other)) } ?? ""
        case (.overwrite, "o"): return Loc.t("前の版は退避")
        case (.overwrite, "k"): return Loc.t("次から聞かない")
        default: return ""
        }
    }

    var rememberToggle: some View {
        Toggle(isOn: $remember.animation(.snappy)) {
            HStack(spacing: 8) {
                Text(Loc.t("今後もこうする")).sfont(.callout, bold: true)
                Text(Loc.t("（キー: !、CLI では答えの後ろに !）")).sfont(.caption).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.soroeBlueSoft.opacity(0.5), in: .rect(cornerRadius: 8))
        .background {
            Button(Loc.t("今後もこうする")) { withAnimation(.snappy) { remember.toggle() } }
                .keyboardShortcut("!", modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    /// どこのルールにするか（フォルダーの階段）
    var ladder: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Loc.t("どこのルールにしますか？")).sfont(.headline)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(folders.enumerated()), id: \.offset) { i, f in
                    let on = level == i
                    Button {
                        level = i
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: f.isEmpty ? "square.stack.3d.up" : "folder")
                            Text(f.isEmpty ? Loc.t("全体") : f).lineLimit(1).truncationMode(.head)
                            Spacer()
                            Text(hint(i, folder: f)).sfont(.caption).opacity(0.85)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .foregroundStyle(on ? Color.soroeBlueDark : Color.primary)
                        .background(on ? Color.soroeBlueSoft : Color.soroeChip, in: .rect(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.soroeBlue : Color.primary.opacity(0.12),
                                                                                 lineWidth: on ? 2 : 1))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, CGFloat(i) * 20)
                }
            }
            if let c = choice {
                let f = folders[min(level, folders.count - 1)]
                (Text(Loc.t("ルールの予告：")).bold()
                    + Text(Loc.f("「{0}」で{1}とき → {2}。次からはここで聞きません", f.isEmpty ? Loc.t("全体") : f, question.label, pair.answerText(question, on: item.on, key: c))))
                    .sfont(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.soroeChip, in: .rect(cornerRadius: 6))
            }
        }
        .padding(18)
        .background(Color.soroeBlueSoft.opacity(0.35), in: .rect(cornerRadius: 8))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    func hint(_ i: Int, folder: String) -> String {
        if folder.isEmpty { return Loc.f("{0} のどこでも", pair.name) }
        if i == 0 { return Loc.t("このフォルダーだけ") }
        return Loc.f("{0} の中全部", (folder as NSString).lastPathComponent)
    }

    // ---------------------------------------------------------------- 下のボタン

    var footer: some View {
        HStack(spacing: 12) {
            Button { onAnswer("s", nil) } label: {
                Text(Loc.t("今回は飛ばす（次も聞きます）")).sfont(.callout).foregroundStyle(Color.soroeBlue)
            }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: [])
            Spacer()
            if let onBack {
                Button(Loc.t("ひとつ戻る"), action: onBack)
                    .soroeControlSize()
            }
            Button(Loc.t("やめる"), action: onClose)
                .soroeControlSize()
                .keyboardShortcut(.cancelAction)
            Button(Loc.t("決める")) {
                guard let c = choice else { return }
                onAnswer(c, remember ? folders[min(level, folders.count - 1)] : nil)
            }
            .soroeControlSize()
            .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
            .keyboardShortcut(.defaultAction)
            .disabled(!canDecide)
        }
    }
}

/// 片側の版（名前・日時・大きさ）
struct VersionPanel: View {
    let pair: Pair
    let side: SideID
    let info: FileInfo?
    let isNewer: Bool
    let picked: Bool
    var onOpen: (() -> Void)? = nil

    var tint: Color { side == .left ? .soroeBlue : .soroeGreen }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: sideIcon(pair, side))
                    .sfont(.title2).foregroundStyle(tint)
                Text(Loc.f("{0} の版", pair.label(side))).sfont(.headline)
                Spacer()
                if isNewer {
                    Text(Loc.t("新しい")).sfont(.caption, bold: true)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.soroeGreenSoft, in: .capsule)
                        .foregroundStyle(Color.soroeGreen)
                }
            }
            if let info {
                Text("\(longTime(info.mtime)) · \(Loc.bytes(info.size))")
                    .sfont(.callout).monospacedDigit()
                if let onOpen {
                    // 写しを開いて中身を確かめる（本物には触らない）
                    Button(Loc.t("開く"), action: onOpen)
                        .buttonStyle(.link)
                        .help(Loc.t("この版の写しを、いつものアプリで開きます（読み取り専用。本物には触りません）"))
                }
            } else {
                Text(Loc.t("（無い）")).sfont(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(picked ? Color.soroeBlue : .clear, lineWidth: 2))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
        .opacity(info == nil ? 0.7 : 1)
    }
}

// 秒まで出す（同じ分に両方で変えると、どちらが新しいか見分けられないので）
func longTime(_ t: Double) -> String {
    Date(timeIntervalSince1970: t).formatted(.dateTime.month().day().hour().minute().second().locale(Loc.locale))
}

func shortTime(_ t: Double) -> String {
    Date(timeIntervalSince1970: t).formatted(.dateTime.hour().minute().second().locale(Loc.locale))
}

/// 側のアイコン：外付け・ネットワーク（/Volumes・/mnt・名前が NAS やサーバー）ならドライブ、ほかはノートパソコン
func sideIcon(_ pair: Pair, _ side: SideID) -> String {
    let p = pair.path(side), name = pair.label(side).lowercased()
    let remote = p.hasPrefix("/Volumes/") || p.hasPrefix("/mnt/") || name.contains("nas") || name.contains(Loc.t("サーバー"))
    return remote ? "externaldrive.connected.to.line.below" : "laptopcomputer"
}
