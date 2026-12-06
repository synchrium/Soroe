//
//  PairEditor.swift
//  Soroe
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  新しい組を作る（CLI の soroe add と同じ決まり）
//  左右のフォルダー・表示名・種類・正の側・消してよい側・古い版の置き場所。ネットワーク上の側は最初から「消さない」
//

import AppKit
import SwiftUI

struct NewPairSheet: View {
    let existing: [String]
    /// 設定を変えるときの今の組（左右の場所は変えられない）。nil なら新しい組
    var editing: Pair? = nil
    /// 設定を変えるとき、左右の場所も選び直せるか（まだ一度もそろえていない組だけ。読み込んだ組など）
    var canMove = false
    var onCreate: (Pair) -> Void
    var onCancel: () -> Void

    @State private var name = ""
    @State private var left = ""
    @State private var right = ""
    @State private var leftName = Loc.t("左")
    @State private var rightName = Loc.t("右")
    @State private var kind: PairKind = .both
    @State private var main: SideID = .right
    @State private var deleteLeft = true
    @State private var deleteRight = true
    /// 古い版の置き場所：side（それぞれの側）・local（この Mac）・none（残さない、ミラーだけ）
    @State private var backup = "side"
    /// 外すもの（1 行に 1 つ、「,」で区切ってもよい）
    @State private var excludeText = ""
    /// そろえる前に閉じておくアプリ（1 行に 1 つ）
    @State private var closeAppsText = ""
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    var problems: [String] {
        pairProblems(name: name, left: left, right: right, existing: existing.filter { $0 != editing?.name })
    }

    /// 設定を変えるとき、今の値を入れておく
    func fill() {
        guard let p = editing else { return }
        name = p.name
        left = p.left
        right = p.right
        leftName = p.label(.left)
        rightName = p.label(.right)
        kind = p.kind
        main = p.mainSide
        deleteLeft = p.canDelete(.left)
        deleteRight = p.canDelete(.right)
        backup = p.backup ?? "side"
        excludeText = (p.exclude ?? []).joined(separator: "\n")
        closeAppsText = (p.closeApps ?? []).joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(editing == nil ? Loc.t("新しい組") : Loc.t("組の設定")).sfont(.title2, bold: true)
            Text(editing == nil ? Loc.t("そろえたい 2 か所を選びます。フォルダーの中身は、作っただけでは何も変わりません。")
                 : canMove ? Loc.t("変えても、フォルダーの中身は何も変わりません。まだ一度もそろえていないので、左右の場所も選び直せます。")
                 : Loc.t("変えても、フォルダーの中身は何も変わりません。左右の場所を変えたいときは、新しい組を作ってください。"))
                .sfont(.callout).foregroundStyle(.secondary)

            Form {
                Section {
                    TextField(Loc.t("名前"), text: $name, prompt: Text(Loc.t("仕事のフォルダー など")))
                }
                Section(Loc.t("2 か所")) {
                    folderRow(.left)
                    folderRow(.right)
                }
                Section(Loc.t("種類")) {
                    Picker(Loc.t("種類"), selection: $kind) {
                        ForEach(PairKind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(kindHelp).sfont(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if kind != .both {
                        Picker(kind == .mirror ? Loc.t("正（元の側）") : Loc.t("正（全部ある側）"), selection: $main) {
                            Text(leftName).tag(SideID.left)
                            Text(rightName).tag(SideID.right)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section {
                    TextField(Loc.t("外すもの"), text: $excludeText, prompt: Text("~$*\ncache\n*.tmp"), axis: .vertical)
                        .lineLimit(3...6)
                        .labelsHidden()
                } header: {
                    Text(Loc.t("外すもの（そろえないもの）"))
                } footer: {
                    Text(Loc.t("1 行に 1 つ。名前（cache）でも、フォルダーからの場所（資料/下書き）でもよく、* も使えます（~$* で Office の一時ファイル）。外したフォルダーは中も全部外します。.DS_Store・._*・Thumbs.db・_Soroe_古い版 などは初めから外しています。"))
                        .sfont(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    TextField(Loc.t("そろえる前に閉じておくアプリ"), text: $closeAppsText, prompt: Text(Loc.t("例：Betterbird")), axis: .vertical)
                        .lineLimit(2...5)
                        .labelsHidden()
                    HStack(spacing: 8) {
                        Menu(Loc.t("起動中のアプリから足す…")) {
                            ForEach(RunningApps.userApps(), id: \.self) { app in
                                Button(app) { addApps([app]) }
                            }
                        }
                        .fixedSize()
                        if !closeApps.isEmpty {
                            Menu(Loc.t("外す…")) {
                                ForEach(closeApps, id: \.self) { app in
                                    Button(app) { removeApp(app) }
                                }
                                Divider()
                                Button(Loc.t("全部外す")) { closeAppsText = "" }
                            }
                            .fixedSize()
                        }
                        let suggestions = RunningApps.suggest([left, right]).filter { s in !closeApps.contains { $0.caseInsensitiveCompare(s) == .orderedSame } }
                        if !suggestions.isEmpty {
                            Button(Loc.f("おすすめを足す：{0}", suggestions.joined(separator: Loc.t("・")))) { addApps(suggestions) }
                        }
                        Spacer()
                    }
                } header: {
                    Text(Loc.t("そろえる前に閉じておくアプリ"))
                } footer: {
                    Text(Loc.t("見なおす・そろえるときに、ここに書いたアプリが起動していたら止めて知らせます（メニューバーだけのアプリも）。開いたまま写すと、書きかけのファイルを写してしまうことがあるので。1 行に 1 つ、アプリの名前（Betterbird など）。"))
                        .sfont(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    if kind == .mirror {
                        Label(Loc.f("{0} は絶対に変えません。{1} は {0} に合わせて、聞かずに上書き・削除します", main == .left ? leftName : rightName,
                                    main == .left ? rightName : leftName), systemImage: "lock.fill")
                            .sfont(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Toggle(Loc.f("{0} で消してよい", leftName), isOn: $deleteLeft)
                        Toggle(Loc.f("{0} で消してよい", rightName), isOn: $deleteRight)
                    }
                    Picker(Loc.t("古い版の置き場所"), selection: $backup) {
                        Text(Loc.t("それぞれの側の _Soroe_古い版")).tag("side")
                        Text(Loc.t("この Mac")).tag("local")
                        if kind == .mirror { Text(Loc.t("残さない")).tag("none") }
                    }
                } header: {
                    Text(Loc.t("安全のため"))
                } footer: {
                    Text(kind == .mirror
                         ? Loc.t("ミラーは聞かずに相手を正に合わせます。そのかわり、正が空っぽ・見つからないときは何もしません。消す・上書きが多いときは止めて確かめます。「残さない」は、OneDrive の版の履歴などで戻せる場所に向いています。")
                         : Loc.t("消すときも、いつも聞いてから。消したものと上書きした前の版は、古い版の置き場所に残します。NAS など外の場所は、初めから「消さない」にしています。会社のサーバーなどは「この Mac」に置くと、相手を汚しません。"))
                        .sfont(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 260, maxHeight: .infinity)   // ウィンドウより長いときは、ここだけスクロールする（ボタンはいつも下に見える）

            if !problems.isEmpty && !(name.isEmpty && left.isEmpty && right.isEmpty) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(problems, id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle.fill").sfont(.callout)
                    }
                }
                .foregroundStyle(Color.soroeOrange)
            }

            HStack {
                Spacer()
                Button(Loc.t("やめる"), action: onCancel)
                    .soroeControlSize()
                    .keyboardShortcut(.cancelAction)
                Button(editing == nil ? Loc.t("作る") : Loc.t("変える")) { onCreate(makePair()) }
                    .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                    .soroeControlSize()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!problems.isEmpty)
            }
        }
        .padding(28)
        .frame(width: 640 * scale)
        .frame(minHeight: 480, idealHeight: 820 * scale)
        .sfont(.body)
        .focusEffectDisabled()
        .onAppear(perform: fill)
    }

    var kindHelp: String {
        switch kind {
        case .both: Loc.t("両側がほぼ同じ中身（例：作業フォルダー ⇄ NAS）。片方の変化は相手へ、両方で変わったら聞きます。")
        case .fav: Loc.t("正に全部あって、もう片方はその一部（例：NAS の資料 ⇄ Mac に持ち出す分）。正にだけ増えたものは流しません。")
        case .add: Loc.t("片方から正へ足していく（例：Mac → NAS）。消さず、上書きは聞きます。")
        case .mirror: Loc.t("正の写しを作る（例：メールのフォルダー → OneDrive）。正は絶対に変えず、相手を正に合わせます。相手にだけあるものは消します。聞きません。")
        }
    }

    func folderRow(_ side: SideID) -> some View {
        let path = side == .left ? left : right
        return HStack(spacing: 10) {
            Image(systemName: path.isEmpty ? "folder" : sideIconFor(path: path, name: side == .left ? leftName : rightName))
                .foregroundStyle(side == .left ? Color.soroeBlue : Color.soroeGreen)
                .frame(width: 22)
            TextField(Loc.t("表示名"), text: side == .left ? $leftName : $rightName)
                .labelsHidden()
                .frame(width: 90 * scale)
            Text(path.isEmpty ? Loc.t("（まだ選んでいません）") : path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .sfont(.callout)
                .foregroundStyle(path.isEmpty ? .secondary : .primary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(path)
            if editing == nil || canMove {
                Button(Loc.t("選ぶ…")) { choose(side) }
                    .soroeControlSize()
            }
        }
    }

    /// フォルダーを選ぶ。名前・表示名・消してよい側の初めの値も、CLI と同じ決まりで入れ直す
    func choose(_ side: SideID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = Loc.t("選ぶ")
        panel.message = side == .left ? Loc.t("1 か所目（ふつうはこの Mac の側）を選んでください") : Loc.t("2 か所目（NAS など）を選んでください")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let oldNames = defaultNames(left, right)
        if side == .left { left = url.path } else { right = url.path }
        if name.isEmpty { name = url.lastPathComponent }
        // 表示名は、自分で変えていなければ初めの値に入れ直す
        let newNames = defaultNames(left, right)
        if leftName == oldNames[0] || leftName == Loc.t("左") { leftName = newNames[0] }
        if rightName == oldNames[1] || rightName == Loc.t("右") { rightName = newNames[1] }
        // ネットワーク上の側は「消さない」
        if side == .left { deleteLeft = !isNetworkPath(left) } else { deleteRight = !isNetworkPath(right) }
    }

    func makePair() -> Pair {
        if var p = editing {
            p.name = name.trimmingCharacters(in: .whitespaces)
            p.left = left
            p.right = right
            p.names = [leftName.isEmpty ? Loc.t("左") : leftName, rightName.isEmpty ? Loc.t("右") : rightName]
            p.kind = kind
            p.main = main
            p.allowDelete = [deleteLeft ? SideID.left : nil, deleteRight ? .right : nil].compactMap { $0 }
            p.allowDelete = kind == .mirror ? [main.other] : p.allowDelete
            p.backup = kind != .mirror && backup == "none" ? "side" : backup
            p.exclude = excludes.isEmpty ? nil : excludes
            p.closeApps = closeApps.isEmpty ? nil : closeApps
            return p
        }
        return Pair.make(name: name, left: left, right: right, kind: kind, main: main,
                  names: [leftName.isEmpty ? Loc.t("左") : leftName, rightName.isEmpty ? Loc.t("右") : rightName],
                  allowDelete: [deleteLeft ? SideID.left : nil, deleteRight ? .right : nil].compactMap { $0 },
                  backup: kind != .mirror && backup == "none" ? "side" : backup, exclude: excludes,
                  closeApps: closeApps)
    }

    /// 閉じておくアプリの欄を 1 つずつに分ける（空・重なりは除く、.app は取る）
    var closeApps: [String] {
        var seen = Set<String>()
        return closeAppsText.split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == "、" })
            .map { RunningApps.normalize(String($0)) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    func addApps(_ apps: [String]) {
        var list = closeApps
        for a in apps.map(RunningApps.normalize) where !list.contains(where: { $0.caseInsensitiveCompare(a) == .orderedSame }) {
            list.append(a)
        }
        closeAppsText = list.joined(separator: "\n")
    }

    func removeApp(_ app: String) {
        closeAppsText = closeApps.filter { $0.caseInsensitiveCompare(app) != .orderedSame }.joined(separator: "\n")
    }

    /// 外すものの欄を 1 つずつに分ける（空・重なりは除く、前後の空白と先頭・末尾の / は取る）
    var excludes: [String] {
        var seen = Set<String>()
        return excludeText.split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// 組がまだ無いときに使う、パスと名前だけのアイコン
func sideIconFor(path: String, name: String) -> String {
    let n = name.lowercased()
    return isNetworkPath(path) || n.contains("nas") || n.contains(Loc.t("サーバー")) ? "externaldrive.connected.to.line.below" : "laptopcomputer"
}
