//
//  Typography.swift
//  Soroe
//
//  Created by synchrium on 2026/11/19
//
//  Copyright (C) 2026  synchrium
//
//  文字の大きさ：文字の種類（見出し・本文・小さい字など）ごとの大きさ × 設定の倍率
//  macOS では Dynamic Type（dynamicTypeSize）が効かないので、自前で掛け算する
//  倍率は設定（UserDefaults の textScale）に置くので、カード・確かめなどの別の画面にもすぐ反映される
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 文字の大きさの段階（設定画面と ⌘+ ⌘− で選ぶ）
enum TextSize: Double, CaseIterable, Identifiable {
    case small = 0.9
    case medium = 1.0     // macOS の標準のまま（Windows 版と同じく、前の「小」を標準にした）
    case large = 1.15
    case xLarge = 1.3

    /// 段階を変えたので、前の設定（textScale）は読まずに標準から始める
    static let key = "textScale2"
    static let standard = TextSize.medium

    var id: Double { rawValue }

    var label: String {
        switch self {
        case .small: Loc.t("小")
        case .medium: Loc.t("中")
        case .large: Loc.t("大")
        case .xLarge: Loc.t("特大")
        }
    }

    /// 今の倍率に近い段階
    static func nearest(_ scale: Double) -> TextSize {
        allCases.min { abs($0.rawValue - scale) < abs($1.rawValue - scale) } ?? standard
    }

    /// 前の設定（textScale：1.0・1.15・1.3・1.5）から、同じ段階（小・中・大・特大）を引き継ぐ。
    /// 段階の名前はそのままで、どれも一段小さくなる（Windows 版と同じ）
    static func migrate() {
        let d = UserDefaults.standard
        guard d.object(forKey: key) == nil, d.object(forKey: "textScale") != nil else { return }
        let old = d.double(forKey: "textScale")
        let i = [1.0, 1.15, 1.3, 1.5].enumerated().min { abs($0.element - old) < abs($1.element - old) }?.offset ?? 1
        d.set(allCases[i].rawValue, forKey: key)
    }

    func step(_ d: Int) -> TextSize {
        let all = Self.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[max(0, min(all.count - 1, i + d))]
    }
}

/// 差し色の 4 つの色（ライト, ダーク）
struct AccentPalette {
    /// ボタン・枠・アイコン
    var main: (UInt32, UInt32)
    /// 文字（淡い地の上）
    var deep: (UInt32, UInt32)
    /// 淡い地
    var soft: (UInt32, UInt32)
    /// 差し色の地の上の文字
    var on: (UInt32, UInt32)
}

/// 差し色。標準は Mac に合わせる（システム設定のアクセントカラー）。
/// 緑は NAS・そろった、オレンジは聞くことに使っているので、選べる色はかぶらない色にする
enum AccentChoice: String, CaseIterable, Identifiable {
    case system, blue, pink, purple

    static let key = "accent"

    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: Loc.t("Mac に合わせる")
        case .blue: Loc.t("青")
        case .pink: Loc.t("ピンク")
        case .purple: Loc.t("紫")
        }
    }

    /// 決まった色の差し色（Mac に合わせるときは使わない。Color.accent が システムの色から作る）
    var palette: AccentPalette {
        switch self {
        case .system, .blue:
            AccentPalette(main: (0x3B55D9, 0x8EA2FF), deep: (0x2A3FB0, 0xA9B8FF), soft: (0xE7EBFB, 0x2B3466), on: (0xFFFFFF, 0x111633))
        case .pink:   // 黒地に映えるピンク
            AccentPalette(main: (0xD6336C, 0xFF6FA8), deep: (0xA61E4D, 0xFF9CC4), soft: (0xFCE4EE, 0x4D1F33), on: (0xFFFFFF, 0x2A0A17))
        case .purple:
            AccentPalette(main: (0x7048E8, 0xB197FC), deep: (0x5F3DC4, 0xC8B6FF), soft: (0xEFEAFE, 0x352A5C), on: (0xFFFFFF, 0x1C1238))
        }
    }
}

/// 外観（Mac に合わせる・ライト・ダーク）。Windows 版と同じ
enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "appearance"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: Loc.t("Mac に合わせる")
        case .light: Loc.t("ライト")
        case .dark: Loc.t("ダーク")
        }
    }

    /// アプリ全体（設定の窓・確認の窓も）に効かせる
    @MainActor static func apply(_ raw: String? = UserDefaults.standard.string(forKey: key)) {
        switch AppearanceChoice(rawValue: raw ?? "") ?? .system {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// 文字の種類（macOS の標準の大きさ）
enum TextStyle {
    case largeTitle, title2, title3, headline, body, callout, caption, caption2

    var base: CGFloat {
        switch self {
        case .largeTitle: 26
        case .title2: 17
        case .title3: 15
        case .headline, .body: 13
        case .callout: 12
        case .caption: 10
        case .caption2: 10
        }
    }

    var weight: Font.Weight { self == .headline ? .bold : .regular }
}

struct ScaledFont: ViewModifier {
    let style: TextStyle
    let bold: Bool
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    func body(content: Content) -> some View {
        content.font(.system(size: (style.base * scale).rounded(), weight: bold ? .bold : style.weight))
    }
}

extension View {
    /// 設定の倍率を掛けたフォント（.font(.callout) の代わりに .sfont(.callout)）
    func sfont(_ style: TextStyle, bold: Bool = false) -> some View {
        modifier(ScaledFont(style: style, bold: bold))
    }
}

/// macOS 標準のボタン（「決める」など）はフォントの指定が効かないので、文字の大きさに合わせてボタンの段階を変える
/// （標準の「中」は Mac のふつうの大きさのボタン）
struct ScaledControlSize: ViewModifier {
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    func body(content: Content) -> some View {
        content.controlSize(scale >= TextSize.xLarge.rawValue ? .extraLarge : scale >= TextSize.large.rawValue ? .large : .regular)
    }
}

extension View {
    func soroeControlSize() -> some View { modifier(ScaledControlSize()) }
}

/// 今の倍率（幅などを文字に合わせて広げるとき用）
struct TextScaleReader<Content: View>: View {
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue
    @ViewBuilder var content: (Double) -> Content

    var body: some View { content(scale) }
}

/// 設定画面（⌘,）
struct SettingsView: View {
    /// 組の書き出し・読み込みに使う（読み込んだら一覧を作り直す）
    var model: AppModel? = nil
    /// シートの［閉じる］（Esc・⌘W でも）
    var onClose: (() -> Void)? = nil
    @State private var transferMessage: String?
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue
    @AppStorage(AccentChoice.key) private var accent = AccentChoice.system.rawValue
    @AppStorage("checkUpdates") private var checkUpdates = true
    @AppStorage(AppearanceChoice.key) private var appearance = AppearanceChoice.system.rawValue

    var body: some View {
        Form {
            Section {
                Toggle(Loc.t("新しい版を確かめる"), isOn: $checkUpdates)
            } footer: {
                Text(Loc.t("1 日に 1 回、起動したときに GitHub の Release を見ます。送るのはアプリの名前だけです。新しい版があれば窓の上でお知らせします（入れ替えは自分で）。"))
                    .sfont(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker(Loc.t("外観"), selection: $appearance) {
                    ForEach(AppearanceChoice.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: appearance) { _, v in AppearanceChoice.apply(v) }
                LabeledContent(Loc.t("差し色")) {
                    HStack(spacing: 10) {
                        ForEach(AccentChoice.allCases) { c in
                            Button {
                                accent = c.rawValue
                            } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(Color.accent(\.main, c))
                                        .frame(width: 14, height: 14)
                                    Text(c.label)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(accent == c.rawValue ? Color.accent(\.soft, c) : .clear, in: .capsule)
                                .overlay(Capsule().strokeBorder(accent == c.rawValue ? Color.accent(\.main, c) : Color.primary.opacity(0.15)))
                                .contentShape(.capsule)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Section {
                Picker(Loc.t("文字の大きさ"), selection: Binding(get: { TextSize.nearest(scale) }, set: { scale = $0.rawValue })) {
                    ForEach(TextSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 6) {
                    Text(Loc.t("見本")).sfont(.caption, bold: true).foregroundStyle(.secondary)
                    Text(Loc.t("仕事")).sfont(.largeTitle, bold: true)
                    Text(Loc.t("見積/2026/見積書_A社.xlsx")).sfont(.body)
                    Text(Loc.t("前回そろえたあと、Mac と NAS の両方で中身が変わりました。")).sfont(.callout).foregroundStyle(.secondary)
                    Text(Loc.t("11-19 22:26  同期が終わった  コピー 3・エラー 0")).sfont(.caption)
                }
                .padding(.vertical, 6)
            } footer: {
                HStack {
                    Text(Loc.t("⌘+ で大きく、⌘− で小さく、⌘0 で標準（中）に戻せます"))
                    Spacer()
                    Button(Loc.t("標準に戻す")) { scale = TextSize.standard.rawValue }
                        .disabled(TextSize.nearest(scale) == TextSize.standard)
                }
                .sfont(.caption)
                .foregroundStyle(.secondary)
            }
            if let model {
                Section {
                    HStack {
                        Button(Loc.t("書き出す…")) { exportSettings(model) }
                        Button(Loc.t("読み込む…")) { importSettings(model) }
                        Spacer()
                    }
                    if let transferMessage {
                        Text(transferMessage).sfont(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text(Loc.t("組の書き出し・読み込み"))
                } footer: {
                    Text(Loc.t("組とルールを 1 つのファイルにします。別の Mac・Windows 版に読み込めます。前回の記録と履歴は入れません。読み込むときは今の組を上書きしません。"))
                        .sfont(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        // 文字を大きくしても窓に収まるように、高さは決めて中をスクロール
        .frame(width: 520, height: 600)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let onClose {
                HStack {
                    Text(Loc.t("Soroe の設定")).sfont(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(Loc.t("閉じる"), action: onClose)
                        .keyboardShortcut(.cancelAction)
                    Button("", action: onClose)
                        .keyboardShortcut("w")
                        .frame(width: 0, height: 0).opacity(0)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(.bar)
            }
        }
    }
}

extension SettingsView {
    func exportSettings(_ model: AppModel) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Loc.f("Soroe-設定-{0}.json", Date().formatted(.iso8601.year().month().day().dateSeparator(.omitted)))
        panel.allowedContentTypes = [.json]
        panel.message = Loc.t("組とルールを書き出します（組の場所が入るので、渡す相手に気をつけてください）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.store.exportSettings().write(to: url)
            transferMessage = Loc.f("書き出しました（組 {0} 個）：{1}", model.pairs.count, url.lastPathComponent)
        } catch {
            transferMessage = Loc.f("書き出せませんでした: {0}", error.localizedDescription)
        }
    }

    func importSettings(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = Loc.t("Soroe の設定のファイル（Mac 版・Windows 版のどちらで書き出したものでも）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let got = try model.store.importSettings(try SettingsFile.parse(Data(contentsOf: url)))
            model.reload()
            transferMessage = got.isEmpty ? Loc.t("読み込める組はありませんでした")
                : Loc.f("{0} 個の組を読み込みました。\n", got.count) + got.map { x in
                    Loc.f("・{0}", x.name) + (x.renamed ? Loc.f("（「{0}」と同じ名前があったので）", x.original) : "")
                        + (x.found ? "" : Loc.t("　⚠ この Mac では場所が見つかりません。組の「設定」で場所を選び直してください"))
                }.joined(separator: "\n")
        } catch {
            transferMessage = (error as? RunError)?.description ?? error.localizedDescription
        }
    }
}

/// メニューの「表示」に足す：文字を大きく・小さく・標準
struct TextSizeCommands: Commands {
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button(Loc.t("文字を大きく")) { scale = TextSize.nearest(scale).step(1).rawValue }
                .keyboardShortcut("+")
                .disabled(TextSize.nearest(scale) == TextSize.allCases.last)
            Button(Loc.t("文字を小さく")) { scale = TextSize.nearest(scale).step(-1).rawValue }
                .keyboardShortcut("-")
                .disabled(TextSize.nearest(scale) == TextSize.allCases.first)
            Button(Loc.t("文字を標準の大きさに")) { scale = TextSize.standard.rawValue }
                .keyboardShortcut("0")
        }
    }
}
