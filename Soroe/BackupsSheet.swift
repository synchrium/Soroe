//
//  BackupsSheet.swift
//  Soroe
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  古い版（上書き・削除の前に退避したもの）の一覧。Finder で見る・片付ける（いつも確かめてから）
//

import AppKit
import SwiftUI

struct BackupsSheet: View {
    let pair: Pair
    let store: Store
    var onClose: () -> Void
    /// 片付けたあと（履歴を読み直す）
    var onChanged: () -> Void

    @State private var list: [BackupBatch]?
    @State private var toRemove: [BackupBatch] = []
    @State private var message: String?
    @AppStorage(TextSize.key) private var scale = TextSize.standard.rawValue

    /// この日数より古いものをまとめて片付ける
    let oldDays = 30

    var old: [BackupBatch] {
        let limit = Date().addingTimeInterval(-Double(oldDays) * 86400)
        return (list ?? []).filter { ($0.date ?? .distantFuture) < limit }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Loc.t("古い版")).sfont(.title2, bold: true)
            Text(Loc.t("そろえるときに上書き・削除した前の版です。戻したいときは Finder で開いて、元の場所へコピーしてください。"))
                .sfont(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let list {
                if list.isEmpty {
                    Label(Loc.t("古い版はありません"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.soroeGreen)
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack {
                        Text(Loc.f("全部で {0} 回分・{1} 個・{2}", list.count, list.map(\.files).reduce(0, +), size(list.map(\.bytes).reduce(0, +))))
                            .sfont(.callout, bold: true)
                        Spacer()
                        Button(Loc.f("{0} 日より古いものを片付ける…", oldDays)) { toRemove = old }
                            .soroeControlSize()
                            .disabled(old.isEmpty)
                    }
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(list) { b in
                                row(b)
                                Divider()
                            }
                        }
                    }
                    .background(.background, in: .rect(cornerRadius: 8))
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(Loc.t("古い版を探しています…")).sfont(.callout).foregroundStyle(.secondary)
                }
                .padding(18)
            }
            if let message {
                Text(message).sfont(.callout).foregroundStyle(Color.soroeOrange)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(Loc.t("閉じる"), action: onClose)
                    .buttonStyle(.borderedProminent).tint(Color.soroeBlue)
                    .soroeControlSize()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 680 * scale, height: 560 * scale)
        .sfont(.body)
        .focusEffectDisabled()
        .task { await load() }
        .alert(Loc.t("古い版を片付けますか？"), isPresented: Binding(get: { !toRemove.isEmpty }, set: { if !$0 { toRemove = [] } })) {
            Button(Loc.t("片付ける"), role: .destructive) { remove(toRemove) }
            Button(Loc.t("やめる"), role: .cancel) { toRemove = [] }
        } message: {
            Text(removeText)
        }
    }

    var removeText: String {
        let n = toRemove.map(\.files).reduce(0, +)
        let onNAS = toRemove.contains { !$0.local && isNetworkPath($0.path) }
        return Loc.f("{0} 回分・{1} 個・{2}。", toRemove.count, n, size(toRemove.map(\.bytes).reduce(0, +)))
            + (onNAS ? Loc.t("NAS などゴミ箱の無い場所のものは、すぐに消えて戻せません。") : Loc.t("ゴミ箱に入れます。"))
            + Loc.t("そろえたファイル（今の版）には触りません。")
    }

    func row(_ b: BackupBatch) -> some View {
        HStack(spacing: 12) {
            Image(systemName: b.side == .left ? "laptopcomputer" : sideIconFor(path: pair.path(b.side), name: pair.label(b.side)))
                .foregroundStyle(b.side == .left ? Color.soroeBlue : Color.soroeGreen)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(b.date.map { $0.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Loc.locale)) } ?? b.stamp).sfont(.headline)
                    Text(Loc.f("{0} で上書き・削除した前の版", pair.label(b.side)) + (b.local ? Loc.t("（この Mac に保存）") : ""))
                        .sfont(.caption).foregroundStyle(.secondary)
                }
                Text(Loc.f("{0} 個・{1}　", b.files, size(b.bytes)) + b.sample.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: "、")
                     + (b.files > 3 ? Loc.t(" ほか") : ""))
                    .sfont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer()
            Button(Loc.t("Finder で見る")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: b.path)]) }
                .soroeControlSize()
            Button(Loc.t("片付ける…")) { toRemove = [b] }
                .soroeControlSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    func size(_ n: Int64) -> String { Loc.bytes(n) }

    func load() async {
        let store = store, pair = pair
        list = await Task.detached { store.backups(pair) }.value
    }

    func remove(_ items: [BackupBatch]) {
        let store = store, pair = pair
        toRemove = []
        Task {
            let errors = await Task.detached { () -> [String] in
                items.compactMap { b in
                    do { try store.removeBackup(pair, b); return nil } catch { return "\(b.stamp): \(error.localizedDescription)" }
                }
            }.value
            message = errors.isEmpty ? nil : Loc.t("片付けられなかったもの：") + errors.joined(separator: "、")
            onChanged()
            await load()
        }
    }
}
