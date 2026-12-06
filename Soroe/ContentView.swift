//
//  ContentView.swift
//  Soroe
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  メイン画面（モックの ①）：左に組、真ん中に Mac ⇄ NAS とやることの一覧、下にメッセージ欄
//  「そろえる」で聞くことのカード（②）→ やることの確かめ → そろいました
//

import SwiftUI

extension Color {
    /// ライトとダークで色を切り替える（16 進の 0xRRGGBB）
    static func soroe(light: UInt32, dark: UInt32) -> Color {
        func ns(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                    blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }

    // 差し色（設定で 青・ピンク・紫）。名前は soroeBlue のままだが、中身は選んだ差し色になる
    // 色はそのつど設定を読むので、差し色を変えたら画面を作り直すだけで変わる（SoroeApp の .id）
    static var soroeBlue: Color { accent(\.main) }
    static var soroeBlueDark: Color { accent(\.deep) }
    static var soroeBlueSoft: Color { accent(\.soft) }
    /// 差し色の地の上の文字（ダークの差し色は明るいので、文字は濃くする）
    static var soroeOnBlue: Color { accent(\.on) }

    static func accent(_ key: KeyPath<AccentPalette, (UInt32, UInt32)>, _ choice: AccentChoice = .current) -> Color {
        if choice == .system { return systemAccent(key) }
        let (light, dark) = choice.palette[keyPath: key]
        return soroe(light: light, dark: dark)
    }

    /// Mac に合わせる：システム設定のアクセントカラーから 4 つの色を作る（ライト・ダークでそのつど）
    static func systemAccent(_ key: KeyPath<AccentPalette, (UInt32, UInt32)>) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            var base = NSColor.systemBlue
            appearance.performAsCurrentDrawingAppearance {
                base = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
            }
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            switch key {
            case \AccentPalette.deep:
                return (dark ? base.blended(withFraction: 0.3, of: .white) : base.blended(withFraction: 0.25, of: .black)) ?? base
            case \AccentPalette.soft:
                // 淡い地：窓の地に少しだけ混ぜる（透けないように、混ぜた色そのものにする）
                return (dark ? base.blended(withFraction: 0.75, of: NSColor(white: 0.16, alpha: 1))
                             : base.blended(withFraction: 0.86, of: .white)) ?? base
            case \AccentPalette.on:
                return .white
            default:
                return base
            }
        })
    }
    static let soroeGreen = soroe(light: 0x0D6B56, dark: 0x62D6B4)
    static let soroeGreenSoft = soroe(light: 0xE3F3EE, dark: 0x1D4A3F)
    static let soroeOrange = soroe(light: 0x8A4B00, dark: 0xFFB45C)
    static let soroeOrangeSoft = soroe(light: 0xFFF3E2, dark: 0x4A3418)
    /// 色を付けないチップの地（ライトでもダークでも文字が読める）
    static let soroeChip = soroe(light: 0xFFFFFF, dark: 0x3A3A40)
}

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            // 選ぶのは List の選択（Mac の標準のハイライト。差し色の線は重ねない）。
            // 行をボタンにするとボタンがドラッグを先に受け取って並べ替えられないので、ボタンにはしない
            // ドラッグで並べ替えられる（並びはこの Mac の設定に）
            List(selection: $model.selected) {
              ForEach(model.pairs) { p in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).sfont(.headline)
                            Text(p.kind.label).sfont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        StatusBadge(status: model.statuses[p.name], selected: false)
                    }
                    .padding(.vertical, 6).padding(.leading, 8).padding(.trailing, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                .tag(p.name)
                .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                .listRowSeparator(.hidden)
                .contextMenu {
                    Button(Loc.t("設定を変える…")) { model.pairToEdit = p }
                        .disabled(model.running)
                    Button(Loc.t("組を外す…")) { model.pairToRemove = p.name }
                }
              }
              .onMove { model.movePairs(from: $0, to: $1) }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button {
                        model.showNewPair = true
                    } label: {
                        Label(Loc.t("新しい組"), systemImage: "plus")
                    }
                    .buttonStyle(.borderless).tint(Color.soroeBlue)
                    .help(Loc.t("そろえたい 2 か所を選んで、新しい組を作る（⌘N）"))
                    Spacer()
                }
                .sfont(.callout)
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            .navigationTitle(Loc.t("組"))
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            .onChange(of: model.selected) { model.check() }
        } detail: {
            if let pair = model.pair {
                PairView(model: model, pair: pair)
            } else if !model.pairs.isEmpty {
                HomeView(model: model)
            } else {
                ContentUnavailableView {
                    Label(Loc.t("組はまだありません"), systemImage: "arrow.left.arrow.right")
                } description: {
                    Text(model.loadError ?? Loc.t("そろえたい 2 か所（この Mac と NAS など）を選んで、組を作ります"))
                } actions: {
                    Button(Loc.t("新しい組を作る…")) { model.showNewPair = true }
                        .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                        .soroeControlSize()
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let u = model.update { UpdateBanner(info: u, onSkip: model.skipUpdate, onClose: { model.update = nil }) }
        }
        .modifier(PairSheets(model: model))
        .sheet(isPresented: $model.showSettings) {
            SettingsView(model: model, onClose: { model.showSettings = false })
        }
    }
}

/// ホーム：どの組も選んでいないとき。組ごとの前回そろえた日時・結果と今の状態（起動しただけでは調べない）
struct HomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Loc.t("すべての組")).sfont(.largeTitle, bold: true)
                    // fixedSize（縦に縮めない）は付けない：横に並べた中で幅 0 の高さを測られて、窓を押し広げていた
                    Text(Loc.t("起動しただけでは調べません。組を選ぶか、「すべて見なおす」を押すと見なおします（ファイルには触りません）"))
                        .sfont(.callout).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .layoutPriority(1)
                Spacer(minLength: 12)
                Button {
                    model.checkOthers()
                } label: {
                    Label(model.checkingAll ? Loc.t("見なおしています…") : Loc.t("すべて見なおす"), systemImage: "arrow.clockwise")
                }
                .soroeControlSize()
                .disabled(model.checkingAll)
                .help(Loc.t("どの組も裏で見なおします（読むだけ・⌘R）。閉じておくアプリが起動している組は飛ばします"))
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.pairs) { p in
                        Button { model.selected = p.name } label: { row(p) }
                            .buttonStyle(.plain)
                        if p.name != model.pairs.last?.name { Divider() }
                    }
                }
                // 枠は行の分だけ（下まで伸ばさない）
                .background(.background, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
            }
        }
        .padding(24)
        .navigationTitle(Loc.t("すべての組"))
    }

    func row(_ p: Pair) -> some View {
        let last = model.lastSynced[p.name]
        let status = model.statuses[p.name]
        let synced: String = {
            guard let at = last?.at else { return Loc.t("まだ一度もそろえていません") }
            return Loc.f("前回そろえた：{0}", at.replacingOccurrences(of: "T", with: " ")) + (last?.result.map { "　" + $0 } ?? "")
        }()
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(p.name).sfont(.headline)
                    Text(p.kind.label).sfont(.caption).foregroundStyle(.secondary)
                }
                Text(synced).sfont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if status == nil {
                Text(Loc.t("まだ見なおしていません")).sfont(.caption).foregroundStyle(.secondary)
            } else {
                StatusBadge(status: status, selected: false)
                Text(StatusBadge(status: status, selected: false).help).sfont(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .contentShape(.rect)
    }
}

/// 新しい版のお知らせ（窓の上。見る・この版は知らせない・閉じる）
struct UpdateBanner: View {
    let info: UpdateInfo
    var onSkip: () -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(Color.soroeBlue)
            Text(Loc.f("新しい版 Soroe {0} が出ています", info.version)).sfont(.callout, bold: true)
            Spacer()
            Button(Loc.t("見る")) { NSWorkspace.shared.open(info.url) }
                .soroeControlSize()
            Button(Loc.t("この版は知らせない"), action: onSkip).soroeControlSize()
            Button { onClose() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).tint(Color.soroeBlue)
                .help(Loc.t("閉じる（次に起動したときにまた知らせます）"))
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Color.soroeBlueSoft)
    }
}

/// 組を作る・外す（メイン画面の上にかぶせる）
struct PairSheets: ViewModifier {
    @Bindable var model: AppModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.showNewPair) {
                NewPairSheet(existing: model.pairs.map(\.name),
                             onCreate: { model.createPair($0) },
                             onCancel: { model.showNewPair = false })
            }
            .sheet(item: $model.pairToEdit) { p in
                NewPairSheet(existing: model.pairs.map(\.name), editing: p,
                             canMove: (try? model.store.state(p.name))?.isFirst ?? false,
                             onCreate: { model.updatePair(p.name, $0) },
                             onCancel: { model.pairToEdit = nil })
            }
            .alert(Loc.f("組「{0}」を外しますか？", model.pairToRemove ?? ""),
                   isPresented: Binding(get: { model.pairToRemove != nil }, set: { if !$0 { model.pairToRemove = nil } })) {
                Button(Loc.t("外す"), role: .destructive) { if let n = model.pairToRemove { model.removePair(n) } }
                Button(Loc.t("やめる"), role: .cancel) { model.pairToRemove = nil }
            } message: {
                Text(Loc.t("フォルダーの中身には触りません。前回の記録とルールは消えるので、次に作り直したときは初めての同期になります。履歴は残します。"))
            }
            // 閉じておくアプリが起動している：［やめる］が既定（Return・Esc とも）、［このまま続ける］は押したときだけ
            .alert(Loc.f("{0} が起動しています", RunningApps.displayNames(model.appsWarning?.apps ?? [])),
                   isPresented: Binding(get: { model.appsWarning != nil }, set: { if !$0 { model.appsWarning = nil } })) {
                Button(Loc.t("このまま続ける")) { model.continueAnyway() }
                Button(Loc.t("やめる"), role: .cancel) { model.appsWarning = nil }
                    .keyboardShortcut(.defaultAction)
            } message: {
                Text(Loc.t("開いたままだと、書きかけのファイルを写してしまったり、見なおすたびに数が変わったりします。終了してから、もう一度押してください（メニューバーに残っていないかも見てください）。"))
            }
            .alert(model.loadError ?? "", isPresented: Binding(get: { model.loadError != nil && !model.pairs.isEmpty },
                                                               set: { if !$0 { model.loadError = nil } })) {
                Button("OK") { model.loadError = nil }
            }
    }
}

struct PairView: View {
    @Bindable var model: AppModel
    let pair: Pair
    /// 画像の確かめ用はスクロールなし（ImageRenderer は ScrollView を描けない）
    var scrolls = true

    var body: some View {
        VStack(spacing: 0) {
            if scrolls {
                // 見出し・カード・数のチップは止めて、やることの一覧だけをスクロールする（見えている行だけ描く）
                VStack(alignment: .leading, spacing: 20) {
                    top
                    if !model.checking, model.stop == nil, let plan = model.plan {
                        ScrollView {
                            LazyVStack(spacing: 0) { rows(plan) }
                        }
                        .background(.background, in: .rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .padding(24)
            } else {
                content
                Spacer(minLength: 0)
            }
            // ボタンはスクロールの外に置いて、一覧が長くてもいつも見えるように
            Divider()
            buttons
                .padding(.horizontal, 24).padding(.vertical, 12)
            Divider()
            MessageArea(lines: model.log, onShowAll: { model.showHistory = true })
        }
        .focusEffectDisabled()   // ボタンの周りの四角い青い枠を出さない（カード・確かめと同じ）
        .navigationTitle(pair.name)
        .sheet(isPresented: Binding(get: { model.currentCard != nil }, set: { if !$0 { model.cancelCards() } })) {
            if let it = model.currentCard, let plan = model.plan {
                ConflictCard(pair: pair, item: it, position: (model.cardIndex ?? 0) + 1, total: model.asks.count,
                             sides: plan.sides,
                             onAnswer: { key, folder in model.answer(it, key: key, ruleFolder: folder) },
                             onBack: (model.cardIndex ?? 0) > 0 ? { model.back() } : nil,
                             onClose: { model.cancelCards() })
                    .id(it.path)
            }
        }
        .sheet(item: Binding(get: { model.result.map(DoneBox.init) }, set: { if $0 == nil { model.result = nil } })) { box in
            DoneSheet(pair: pair, summary: box.summary, counts: box.summary.counts.isEmpty ? (model.plan?.counts ?? [:]) : box.summary.counts,
                      at: model.resultAt, seconds: model.resultSeconds, rulesMade: model.rulesMade) { model.result = nil }
        }
        .sheet(isPresented: $model.showHistory) {
            HistorySheet(pair: pair, store: model.store, onClose: { model.showHistory = false })
        }
        .sheet(isPresented: $model.showBackups) {
            BackupsSheet(pair: pair, store: model.store, onClose: { model.showBackups = false },
                         onChanged: { model.log = model.store.log(pair.name) })
        }
        .sheet(isPresented: $model.showRules) {
            RulesSheet(pair: pair, rules: model.rules, onRemove: { model.removeRule($0) }, onClose: { model.showRules = false })
        }
        .sheet(item: Binding(get: { model.review.map(ReviewBox.init) }, set: { if $0 == nil { model.review = nil } })) { box in
            ReviewSheet(pair: pair, review: box.review,
                        onRun: { model.run() },
                        onCancel: { model.cancelRun(reason: Loc.t("実行の確認で止めた")) })
        }
    }

    /// 画像の確かめ用（スクロールなし）：上と一覧をそのまま並べる
    var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            top
            if !model.checking, model.stop == nil, let plan = model.plan { items(plan) }
        }
        .padding(24)
    }

    /// 止めておく上の部分：見出し・左右のカード・状態・数のチップ・知らせ
    var top: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            sides
            if model.checking {
                // 見なおしている間は前の結果を出さない（終わったように見えてしまうので）
                CheckingCard(pair: pair, progress: model.progress, estimate: model.lastCounts[pair.name],
                             started: model.checkStarted)
            } else if let stop = model.stop {
                // エラーは赤、閉じておくアプリを待っているときはオレンジ（Windows 版と同じ）
                Label(stop, systemImage: model.stopIsWait ? "pause.circle.fill" : "exclamationmark.octagon.fill")
                    .foregroundStyle(model.stopIsWait ? Color.soroeOrange : .red)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(model.stopIsWait ? Color.soroeOrangeSoft : Color.red.opacity(0.08), in: .rect(cornerRadius: 8))
            } else if let plan = model.plan {
                if let err = model.runError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.soroeOrange)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.soroeOrangeSoft, in: .rect(cornerRadius: 8))
                }
                summary(plan)
                if !plan.unreadable.isEmpty { unreadableNote(plan) }
                if !plan.caseClash.isEmpty { caseClashNote(plan) }
            }
        }
    }

    var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            // 前回そろえた日時は名前の下の行に（英語だと長くて、横に並べると折り返した）
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(pair.name).sfont(.largeTitle, bold: true)
                    Text(pair.kind.label)
                        .sfont(.caption, bold: true)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Color.soroeBlueSoft, in: .capsule)
                        .foregroundStyle(Color.soroeBlueDark)
                }
                if let at = model.syncedAt {
                    Text(Loc.f("前回そろえた：{0}", at.replacingOccurrences(of: "T", with: " ")))
                        .sfont(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button {
                model.showBackups = true
            } label: {
                Label(Loc.t("古い版"), systemImage: "clock.arrow.circlepath")
            }
            .soroeControlSize()
            .help(Loc.t("上書き・削除した前の版を見る・片付ける"))
            Button {
                model.pairToEdit = pair
            } label: {
                Label(Loc.t("設定"), systemImage: "gearshape")
            }
            .soroeControlSize()
            .disabled(model.running)
            .help(Loc.t("名前・表示名・種類・外すもの・消してよい側を変える"))
            Button {
                model.showRules = true
            } label: {
                Label(Loc.f("ルール {0}", model.rules.count), systemImage: "point.3.connected.trianglepath.dotted")
            }
            .soroeControlSize()
            .help(Loc.t("答えるたびに育ったルールを、フォルダーの木で見る"))
        }
    }

    var sides: some View {
        HStack(spacing: 16) {
            SideCard(pair: pair, side: .left, count: model.plan?.counts[.left], tint: .soroeBlue)
            VStack(spacing: 8) {
                Text("\(copies(to: .right)) →").flowChip(fg: .soroeBlueDark, bg: .soroeBlueSoft)
                Text("← \(copies(to: .left))").flowChip(fg: .soroeGreen, bg: .soroeGreenSoft)
            }
            SideCard(pair: pair, side: .right, count: model.plan?.counts[.right], tint: .soroeGreen)
        }
    }

    var canSync: Bool {
        guard let plan = model.plan, !model.running, !model.checking, model.stop == nil else { return false }
        return !plan.items.isEmpty
    }

    func copies(to side: SideID) -> Int {
        (model.plan?.copies.filter { if case let .copy(from) = $0.action { from == side.other } else { false } }.count ?? 0)
            + (model.plan?.deletes.filter { if case let .delete(on) = $0.action { on == side } else { false } }.count ?? 0)
    }

    /// 読めなかったフォルダーがあったとき（その中は何もしていない）
    func unreadableNote(_ plan: Plan) -> some View {
        let places = plan.unreadable.sorted { $0.key.rawValue < $1.key.rawValue }.flatMap { side, dirs in
            dirs.map { Loc.f("{0} の {1}", pair.label(side), $0.isEmpty ? Loc.t("いちばん上") : $0) }
        }
        return Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(Loc.t("読めなかったフォルダーがあります：") + places.prefix(3).joined(separator: "、") + (places.count > 3 ? Loc.f(" ほか {0} か所", places.count - 3) : ""))
                    .sfont(.callout, bold: true)
                Text(Loc.f("その中のファイル（{0} 個）は、あるのか無いのか分からないので、今回は何もしていません。権限や NAS のつながりを確かめて、見なおしてください。", plan.skipped))
                    .sfont(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "lock.trianglebadge.exclamationmark")
        }
        .foregroundStyle(Color.soroeOrange)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.soroeOrangeSoft, in: .rect(cornerRadius: 8))
    }

    /// 大文字・小文字だけが違う名前があったとき
    func caseClashNote(_ plan: Plan) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(Loc.f("大文字・小文字だけが違う名前があります（{0} 組）", plan.caseClash.count)).sfont(.callout, bold: true)
                ForEach(plan.caseClash.prefix(3), id: \.self) { names in
                    Text(names.joined(separator: Loc.t(" と "))).sfont(.caption).lineLimit(1).truncationMode(.middle)
                }
                Text(Loc.t("Mac・NAS・Windows では同じ名前として扱われるので、どちらがどちらか決められません。今回は何もしていません。どちらかの名前をそろえてから、見なおしてください。"))
                    .sfont(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "textformat.size")
        }
        .foregroundStyle(Color.soroeOrange)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.soroeOrangeSoft, in: .rect(cornerRadius: 8))
    }

    func summary(_ plan: Plan) -> some View {
        HStack(spacing: 10) {
            if plan.isFirst { Text(Loc.t("初めての同期")).flowChip(fg: .soroeOrange, bg: .soroeOrangeSoft) }
            Text(Loc.f("自動でやること {0}", plan.copies.count + plan.deletes.count)).flowChip(fg: .primary, bg: .soroeChip)
            Text(Loc.f("ルールで自動 {0}", plan.byRule.count)).flowChip(fg: .primary, bg: .soroeChip)
            Text(Loc.f("聞くこと {0}", plan.asks.count)).flowChip(fg: .soroeOrange, bg: .soroeOrangeSoft)
            Text(Loc.f("記録だけ {0}", plan.quiet.count)).flowChip(fg: .secondary, bg: .soroeChip)
        }
    }

    func items(_ plan: Plan) -> some View {
        VStack(spacing: 0) { rows(plan) }
            .background(.background, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }

    /// やることの行（無ければ「そろっています」）
    @ViewBuilder
    func rows(_ plan: Plan) -> some View {
        let shown = plan.copies + plan.deletes + plan.byRule + plan.asks
        if shown.isEmpty {
            Label(Loc.t("そろっています。することはありません"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.soroeGreen)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach(shown) { it in
            ItemRow(pair: pair, item: it)
                .contentShape(Rectangle())
                .contextMenu { itemMenu(it.path, plan.sides) }
            Divider()
        }
    }

    /// やることの行の右クリック：左右の版の写しを開く・FileMerge で比べる・Finder で見せる（本物には触らない）
    @ViewBuilder
    func itemMenu(_ rel: String, _ sides: [SideID: SideScan]) -> some View {
        ForEach([SideID.left, .right], id: \.self) { side in
            Button(Loc.f("{0} の版を開く", pair.label(side))) { OpenCopy.open(pair, sides, side, rel) }
                .disabled(!OpenCopy.has(sides, side, rel))
        }
        if OpenCopy.fileMerge() != nil {
            Divider()
            Button(Loc.t("左右を比べる（FileMerge）")) { OpenCopy.compare(pair, sides, rel) }
                .disabled(!(OpenCopy.has(sides, .left, rel) && OpenCopy.has(sides, .right, rel)))
        }
        Divider()
        ForEach([SideID.left, .right], id: \.self) { side in
            Button(Loc.f("{0} の場所を Finder で表示", pair.label(side))) { OpenCopy.reveal(pair, sides, side, rel) }
        }
    }

    var buttons: some View {
        HStack {
            if model.running {
                RunProgressBar(progress: model.runProgress, stopping: model.stopping)
            } else if model.checking && model.stopping {
                Text(Loc.t("止めています…")).sfont(.callout).foregroundStyle(.secondary)
            } else if let plan = model.plan, !plan.asks.isEmpty {
                Text(Loc.f("聞くことが {0} 件あります。「そろえる」で 1 件ずつ聞きます", plan.asks.count))
                    .sfont(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.running || model.checking {
                Button(Loc.t("止める")) { model.stopWork() }
                    .soroeControlSize()
                    .disabled(model.stopping)
                    .help(model.running ? Loc.t("今のファイルを終えたところで止めます。そこまでのことは記録します") : Loc.t("見なおしを止めます（何も変えません）"))
            }
            Button(Loc.t("見なおす")) { model.check() }
                .soroeControlSize()
                .disabled(model.running || model.checking)
            Button(Loc.t("そろえる")) { model.startSync() }
                .soroeControlSize()
                .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                .disabled(!canSync)
                .help(canSync ? Loc.t("聞くことに答えてから、そろえます") : Loc.t("することはありません"))
        }
    }
}

/// そろえている間の進み具合（ボタンの左）
struct RunProgressBar: View {
    let progress: RunProgress?
    let stopping: Bool

    func bytes(_ n: Int64) -> String { Loc.bytes(n) }

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(stopping ? Loc.t("止めています（今のファイルを終えたところで）…") : Loc.t("そろえています"))
                        .sfont(.callout, bold: true)
                    if let p = progress, p.total > 0 {
                        Text(Loc.f("{0} / {1} 件", p.done.formatted(.number.locale(Loc.locale)), p.total.formatted(.number.locale(Loc.locale)))).sfont(.callout).monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if let p = progress, p.total > 0 {
                    ProgressView(value: Double(p.done), total: Double(p.total)).tint(Color.soroeBlue)
                        .frame(maxWidth: 360)
                    Text((p.path as NSString).lastPathComponent).sfont(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 360, alignment: .leading)
                    // 大きいファイル（50 MB 以上）は、そのファイルの中の進み具合も
                    if p.fileSize >= 50 << 20 {
                        HStack(spacing: 8) {
                            ProgressView(value: Double(p.fileDone), total: Double(max(p.fileSize, 1)))
                                .tint(Color.soroeGreen).frame(maxWidth: 200)
                            Text("\(p.step) \(bytes(p.fileDone)) / \(bytes(p.fileSize))")
                                .sfont(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

/// 左の一覧の、組ごとの状態のアイコン
struct StatusBadge: View {
    let status: PairStatus?
    /// 選んだ行（差し色の地）の上では、文字の色で描く
    let selected: Bool

    var body: some View {
        Group {
            switch status {
            case .checking?:
                ProgressView().controlSize(.mini)
            case .synced?:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(tint(.soroeGreen))
            case let .todo(n)?:
                badge("\(n)", "arrow.left.arrow.right", tint(.soroeBlue))
            case let .ask(n)?:
                badge("\(n)", "questionmark", tint(.soroeOrange))
            case .first?:
                badge(Loc.t("初"), nil, tint(.soroeOrange))
            case .stopped?:
                Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(tint(.red))
            case .skipped?:
                Image(systemName: "pause.circle.fill").foregroundStyle(tint(.soroeOrange))
            case nil:
                EmptyView()
            }
        }
        .sfont(.callout, bold: true)
        .help(help)
    }

    func tint(_ c: Color) -> Color { selected ? Color.soroeOnBlue : c }

    func badge(_ text: String, _ icon: String?, _ c: Color) -> some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).imageScale(.small) }
            Text(text).monospacedDigit()
        }
        .padding(.horizontal, 7).padding(.vertical, 2)
        .foregroundStyle(c)
        .overlay(Capsule().strokeBorder(c.opacity(0.6)))
    }

    var help: String {
        switch status {
        case .checking?: Loc.t("見なおしています")
        case .synced?: Loc.t("そろっています")
        case let .todo(n)?: Loc.f("自動でやることが {0} 件あります", n)
        case let .ask(n)?: Loc.f("聞くことが {0} 件あります", n)
        case .first?: Loc.t("まだ一度もそろえていません")
        case let .stopped(m)?: m
        case let .skipped(m)?: m
        case nil: ""
        }
    }
}

/// 見なおしている間の進み具合：両側を数える → 前回と比べる
struct CheckingCard: View {
    let pair: Pair
    let progress: PlanProgress?
    /// 前回数えた数（バーの目安）。無ければ数だけ出す
    let estimate: [SideID: Int]?
    let started: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ProgressView().controlSize(.regular)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).sfont(.title2, bold: true)
                    TimelineView(.periodic(from: started, by: 1)) { ctx in
                        Text(Loc.f("{0}・ファイルには触りません", elapsed(ctx.date))).sfont(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            switch progress {
            case let .comparing(done, total, path):
                step(Loc.t("前回と比べています"), detail: Loc.f("{0} / {1} 個", done.formatted(.number.locale(Loc.locale)), total.formatted(.number.locale(Loc.locale))),
                     value: total > 0 ? Double(done) / Double(total) : nil, done: false, tint: .soroeBlue)
                Text((path as NSString).lastPathComponent)
                    .sfont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            case let .scanning(l, r, ld, rd):
                sideRow(.left, l, ld)
                sideRow(.right, r, rd)
            case nil:
                sideRow(.left, 0, false)
                sideRow(.right, 0, false)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.soroeBlueSoft.opacity(0.5), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.soroeBlue.opacity(0.35)))
    }

    var title: String {
        if case .comparing = progress { return Loc.t("見なおしています（2 / 2）") }
        return Loc.t("見なおしています（1 / 2）")
    }

    func sideRow(_ side: SideID, _ n: Int, _ done: Bool) -> some View {
        let est = estimate?[side] ?? 0
        let value: Double? = done ? 1 : est > 0 ? min(Double(n) / Double(est), 0.99) : nil
        return step(Loc.f("{0} のファイルを数えています", pair.label(side)), detail: done ? Loc.f("{0} 個 ✓", n.formatted(.number.locale(Loc.locale))) : Loc.f("{0} 個", n.formatted(.number.locale(Loc.locale))),
                    value: value, done: done, tint: side == .left ? .soroeBlue : .soroeGreen)
    }

    /// 1 段：見出し・数・バー（目安が無いときは流れるバー）
    func step(_ label: String, detail: String, value: Double?, done: Bool, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).sfont(.callout)
                Spacer()
                Text(detail).sfont(.callout, bold: true).monospacedDigit()
                    .foregroundStyle(done ? Color.soroeGreen : .primary)
            }
            if let value {
                ProgressView(value: value).tint(tint)
            } else {
                ProgressView().progressViewStyle(.linear).tint(tint)
            }
        }
    }

    func elapsed(_ now: Date) -> String {
        let s = Int(now.timeIntervalSince(started))
        return s < 60 ? Loc.f("{0} 秒", s) : Loc.f("{0} 分 {1} 秒", s / 60, s % 60)
    }
}

struct SideCard: View {
    let pair: Pair
    let side: SideID
    let count: Int?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: sideIcon(pair, side))
                    .sfont(.title2).foregroundStyle(tint)
                Text(pair.label(side)).sfont(.title3, bold: true)
                Spacer()
                if !pair.canDelete(side) {
                    Text(Loc.t("ここでは消さない")).sfont(.caption).foregroundStyle(.secondary)
                }
            }
            Text(pair.path(side).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .sfont(.caption).foregroundStyle(.secondary)
                .lineLimit(2).truncationMode(.middle)
                .textSelection(.enabled)
                .help(pair.path(side))
            // 「どこだっけ？」をなくす（見るだけ。Soroe は何も変えない）
            Button(Loc.t("Finder で開く")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: pair.path(side), isDirectory: true))
            }
            .buttonStyle(.link).sfont(.caption)
            Text(count.map { Loc.f("{0} 個", $0.formatted(.number.locale(Loc.locale))) } ?? "—").sfont(.callout)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct ItemRow: View {
    let pair: Pair
    let item: PlanItem
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    var body: some View {
        HStack(spacing: 14) {
            Text(direction.text).sfont(.caption, bold: true).foregroundStyle(direction.color)
                .frame(width: 92 * scale, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.path).lineLimit(1).truncationMode(.middle)
                Text(item.why).sfont(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(badge.text).sfont(.caption, bold: true)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(badge.bg, in: .capsule)
                .foregroundStyle(badge.fg)
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
    }

    var direction: (text: String, color: Color) {
        switch item.action {
        case let .copy(from): ("→ \(pair.label(from.other))", from == .left ? .soroeBlueDark : .soroeGreen)
        case .ask: item.rule == nil ? (Loc.t("？ 聞きます"), .soroeOrange) : (Loc.t("ルールで自動"), .soroeGreen)
        case .record: (Loc.t("記録だけ"), .secondary)
        case .forget: (Loc.t("記録から外す"), .secondary)
        case let .delete(on): (Loc.f("✕ {0} から消す", pair.label(on)), .soroeOrange)
        }
    }

    var badge: (text: String, fg: Color, bg: Color) {
        if let r = item.rule { return (Loc.f("ルール「{0}」", r.folder.isEmpty ? Loc.t("全体") : r.folder), .soroeGreen, .soroeGreenSoft) }
        if case .ask = item.action { return (Loc.t("あなたが選ぶ"), .soroeOrange, .soroeOrangeSoft) }
        return (Loc.t("自動"), .secondary, Color.primary.opacity(0.08))
    }
}

struct MessageArea: View {
    let lines: [LogLine]
    /// 「全部見る」（履歴の画面）
    var onShowAll: (() -> Void)? = nil
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Loc.t("メッセージ")).sfont(.caption, bold: true).foregroundStyle(.secondary)
                Spacer()
                if let onShowAll {
                    Button(action: onShowAll) {
                        Label(Loc.t("全部見る"), systemImage: "list.bullet.rectangle").sfont(.caption)
                    }
                    .buttonStyle(.borderless).tint(Color.soroeBlue)
                    .help(Loc.t("履歴を全部見る・探す（⌘Y）"))
                }
                Button {
                    let text = lines.reversed().map { [$0.time, Loc.t($0.what), $0.path, $0.detail].filter { !$0.isEmpty }.joined(separator: "  ") }
                        .joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Label(Loc.t("コピー"), systemImage: "doc.on.doc").sfont(.caption)
                }
                .buttonStyle(.borderless).tint(Color.soroeBlue)
                .disabled(lines.isEmpty)
                .help(Loc.t("メッセージを全部コピーします（古い順）"))
            }
            if lines.isEmpty {
                Text(Loc.t("まだ記録はありません")).sfont(.caption).foregroundStyle(.secondary)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(lines.prefix(30)) { l in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(String(l.time.dropFirst(5).prefix(11))).monospacedDigit().foregroundStyle(.secondary)
                                Text(Loc.t(l.what)).bold().foregroundStyle(color(l.what))   // 何をしたは決まった言葉で記録してあるので、出すときに訳す
                                Text([l.path, l.detail].filter { !$0.isEmpty }.joined(separator: "  "))
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .sfont(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                // いつも新しい行（いちばん上）から：開いたときと、履歴が増えたときに上へ戻す
                .onAppear { if let id = lines.first?.id { proxy.scrollTo(id, anchor: .top) } }
                .onChange(of: lines.first?.id) { _, id in if let id { proxy.scrollTo(id, anchor: .top) } }
            }
            .frame(height: 96 * scale)          // 文字の大きさに合わせて、5 行ほど見える高さ
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
    }

    func color(_ what: String) -> Color { logColor(what) }
}

extension View {
    func flowChip(fg: Color, bg: Color) -> some View {
        self.sfont(.callout, bold: true)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(bg, in: .rect(cornerRadius: 6))
            .foregroundStyle(fg)
    }
}

/// sheet(item:) 用の入れ物
struct ReviewBox: Identifiable {
    let review: RunReview
    var id: String { "review" }
}

/// やることの確かめ。消す・上書きが多いときは「はい」と入力しないと進めない（CLI と同じ）
struct ReviewSheet: View {
    let pair: Pair
    let review: RunReview
    var onRun: () -> Void
    var onCancel: () -> Void
    @State private var typed = ""
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Loc.t("これからやること")).sfont(.title2, bold: true)
            HStack(spacing: 10) {
                Text(Loc.f("{0} 件", review.count)).flowChip(fg: .primary, bg: .soroeChip)
                Text(Loc.f("うち消す・上書き {0} 件", review.risky)).flowChip(fg: review.risky > 0 ? .soroeOrange : .secondary,
                                                              bg: review.risky > 0 ? .soroeOrangeSoft : .soroeChip)
            }
            Text(review.risky > 0 && pair.keepsNoBackup ? Loc.t("古い版は残さない設定です（上書き・削除したものは戻せません）。")
                 : review.risky > 0 ? Loc.f("上書き・削除の前の版は退避します（{0}）。", pair.backup == "local" ? Loc.t("この Mac の Soroe の backups") : Loc.t("それぞれの側の _Soroe_古い版"))
                                  : Loc.t("消す・上書きはありません。"))
                .sfont(.callout).foregroundStyle(.secondary)
            if review.isMass {
                VStack(alignment: .leading, spacing: 8) {
                    Label(Loc.f("消す・上書きが {0} 件あります（記録している {1} 個の {2}%）。思っていたより多くないか確かめてください", review.risky, review.total, review.percent),
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.soroeOrange)
                    TextField(Loc.t("本当に進めるなら「はい」と入力"), text: $typed)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(14)
                .background(Color.soroeOrangeSoft, in: .rect(cornerRadius: 8))
            }
            HStack {
                Spacer()
                Button(Loc.t("やめる")) { onCancel(); dismiss() }
                    .soroeControlSize()
                    .keyboardShortcut(.cancelAction)
                Button(Loc.t("そろえる")) { onRun(); dismiss() }
                    .soroeControlSize()
                    .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                    .keyboardShortcut(.defaultAction)
                    .disabled(review.isMass && typed.trimmingCharacters(in: .whitespaces) != Loc.t("はい"))
            }
        }
        .padding(28)
        .frame(width: 520 * scale)
        .sfont(.body)
        .focusEffectDisabled()   // 四角い青い枠（キーボードの印）は角の丸いボタンに合わないので出さない
    }
}

