//
//  HistorySheet.swift
//  Soroe
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  履歴を全部見る（メッセージ欄は新しい 30 行だけ）。種類でしぼる・言葉で探す・日ごとにまとめる・コピー
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct HistorySheet: View {
    let pair: Pair
    let store: Store
    var onClose: () -> Void

    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部", did = "やったこと", errors = "エラー・中止", settings = "組・ルール"
        var id: String { rawValue }

        func matches(_ what: String) -> Bool {
            switch self {
            case .all: true
            case .did: ["コピー", "削除", "別名で残す", "今のままにした", "飛ばした", "古い版を片付けた"].contains(what)
                || what.hasPrefix("同期")
            case .errors: what.hasPrefix("エラー") || what.hasPrefix("中止") || what.hasPrefix("止めた")
                || what.contains("途中で止めた") || what.contains("エラーあり")
            case .settings: what.hasPrefix("組") || what.hasPrefix("ルール")
            }
        }
    }

    @State private var lines: [LogLine]?
    @State private var filter = Filter.all
    @State private var query = ""
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue
    @State private var exportMessage: String?

    var shown: [(offset: Int, element: LogLine)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return Array((lines ?? []).enumerated()).filter { _, l in
            filter.matches(l.what) && (q.isEmpty || [l.what, l.path, l.detail].contains { $0.localizedCaseInsensitiveContains(q) })
        }
    }

    /// 日ごと（新しい日が上）
    var days: [(day: String, rows: [(offset: Int, element: LogLine)])] {
        var out: [(String, [(offset: Int, element: LogLine)])] = []
        for row in shown {
            let day = String(row.element.time.prefix(10))
            if out.last?.0 == day { out[out.count - 1].1.append(row) } else { out.append((day, [row])) }
        }
        return out.map { (day: $0.0, rows: $0.1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(Loc.t("履歴")).sfont(.title2, bold: true)
                Text(pair.name).sfont(.callout).foregroundStyle(.secondary)
                Spacer()
                if let lines { Text(Loc.f("{0} / {1} 行", shown.count, lines.count)).sfont(.callout).foregroundStyle(.secondary).monospacedDigit() }
            }
            HStack(spacing: 12) {
                Picker(Loc.t("種類"), selection: $filter) {
                    ForEach(Filter.allCases) { Text(Loc.t($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TextField(Loc.t("探す（ファイルの名前など）"), text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            if lines == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                Text(Loc.t("ありません")).sfont(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                        ForEach(days, id: \.day) { d in
                            Section {
                                ForEach(d.rows, id: \.offset) { row in line(row.element) }
                            } header: {
                                Text(d.day).sfont(.callout, bold: true)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.background)
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 10)
                    .textSelection(.enabled)
                }
                .background(.background, in: .rect(cornerRadius: 8))
            }
            if let exportMessage {
                Text(exportMessage).sfont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.text(shown.map(\.element)), forType: .string)
                } label: {
                    // 絞り込んでいなければ全部、絞り込んでいればその行だけ（ボタンの名前で分かるように）
                    Label(shown.count == (lines?.count ?? 0) ? Loc.t("全部コピー") : Loc.f("絞り込んだ {0} 行をコピー", shown.count),
                          systemImage: "doc.on.doc")
                }
                .soroeControlSize()
                .disabled(shown.isEmpty)
                Button(Loc.t("Finder で見る")) {
                    NSWorkspace.shared.activateFileViewerSelecting([store.url("logs/\(pair.name).log")])
                }
                .soroeControlSize()
                Button(Loc.t("書き出す…")) { exportPlain() }
                    .soroeControlSize()
                    .disabled(lines?.isEmpty ?? true)
                    .help(Loc.t("この組の履歴を全部、テキストに書き出します（名前はそのまま）"))
                Button(Loc.t("名前を伏せて書き出す…")) { exportMasked() }
                    .soroeControlSize()
                    .disabled(lines?.isEmpty ?? true)
                    .help(Loc.t("ファイル・フォルダー・サーバーの名前を仮の名前にして、テキストに書き出します（会社などから持ち帰るとき）"))
                Spacer()
                Button(Loc.t("閉じる"), action: onClose)
                    .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                    .soroeControlSize()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 860 * scale, height: 640 * scale)
        .sfont(.body)
        .focusEffectDisabled()
        .task {
            let store = store, name = pair.name
            lines = await Task.detached { store.log(name, limit: .max) }.value
        }
    }

    /// 行をテキストに（古い順、1 行に 1 件）
    static func text(_ lines: [LogLine]) -> String {
        lines.reversed().map { [$0.time, $0.host, Loc.t($0.what), $0.path, $0.detail].filter { !$0.isEmpty }.joined(separator: "  ") }
            .joined(separator: "\n")
    }

    /// 名前をそのままで、この組の履歴を全部書き出す（自分で見る・残しておく用。Windows 版と同じ形）
    func exportPlain() {
        guard let lines else { return }
        let panel = NSSavePanel()
        panel.title = Loc.t("履歴を書き出す")
        panel.nameFieldStringValue = Loc.f("Soroe-履歴-{0}-{1}.txt", pair.name, timeText(Date(), "yyyyMMdd-HHmm"))
        panel.allowedContentTypes = [.plainText]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let head = Loc.f("Soroe の履歴　組：{0}（{1}）　書き出した日時：{2}　Soroe {3}", pair.name, pair.kind.label, timeText(Date(), "yyyy-MM-dd HH:mm"), version)
            + "\n" + Loc.f("{0} {1} ⇄ {2} {3}", pair.label(.left), pair.left, pair.label(.right), pair.right) + "\n\n"
        do {
            try (head + Self.text(lines) + "\n").write(to: url, atomically: true, encoding: .utf8)
            exportMessage = Loc.f("書き出しました（{0} 行）。", lines.count)
        } catch {
            exportMessage = Loc.f("書き出せませんでした: {0}", error.localizedDescription)
        }
    }

    /// 名前を伏せて書き出す（Windows 版と同じ形）。書き出したら開いて見せる（中身を見てから持ち帰れるように）
    func exportMasked() {
        guard let lines else { return }
        let panel = NSSavePanel()
        panel.title = Loc.t("名前を伏せた履歴を書き出す")
        panel.nameFieldStringValue = Loc.f("Soroe-履歴-{0}.txt", timeText(Date(), "yyyyMMdd-HHmm"))
        panel.allowedContentTypes = [.plainText]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        do {
            try LogExport.masked(pair: pair, lines: lines, appVersion: version).write(to: url, atomically: true, encoding: .utf8)
            exportMessage = Loc.t("書き出しました。テキストエディットで開くので、会社の名前などが残っていないか、中身を見てから持ち帰ってください。")
            NSWorkspace.shared.open(url)
        } catch {
            exportMessage = Loc.f("書き出せませんでした: {0}", error.localizedDescription)
        }
    }

    func line(_ l: LogLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(l.time.dropFirst(11))).monospacedDigit().foregroundStyle(.secondary)
            Text(Loc.t(l.what)).bold().foregroundStyle(logColor(l.what))
                .frame(minWidth: 90 * scale, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                if !l.path.isEmpty { Text(l.path) }
                if !l.detail.isEmpty { Text(l.detail).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(l.host).foregroundStyle(.tertiary)
        }
        .sfont(.caption)
        .padding(.vertical, 2)
    }
}

/// 履歴の「何をした」の色（メッセージ欄と同じ）
func logColor(_ what: String) -> Color {
    if what.hasPrefix("同期が終わった") && !what.contains("エラー") { return .soroeGreen }
    if what.hasPrefix("ルール") { return .soroeBlueDark }
    if what.hasPrefix("エラー") || what.hasPrefix("中止") || what.contains("エラーあり") { return .red }
    if what.hasPrefix("止めた") || what.contains("途中で止めた") { return .soroeOrange }
    return .primary
}
