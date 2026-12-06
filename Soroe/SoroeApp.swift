//
//  SoroeApp.swift
//  Soroe
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//

import AppKit
import SwiftUI

@main
struct SoroeApp: App {
    @State private var model = AppModel()

    init() {
        // 画面を作る前に言語を決める（Mac に合わせる。-language en のように起動の引数で渡したときだけ変わる）
        Loc.use(UserDefaults.standard.string(forKey: "language") ?? "auto")
        TextSize.migrate()
        #if DEBUG
        Snapshots.runIfAsked()
        #endif
    }

    var body: some Scene {
        Window("Soroe", id: "main") {
            AccentRoot { ContentView(model: model) }
                .sfont(.body)
                .frame(minWidth: 960, minHeight: 640)
                .task { OpenCopy.cleanup(); AppearanceChoice.apply(); model.installEscKey(); model.reload(); model.checkForUpdate() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.becameActive()
                }
        }
        .commands {
            TextSizeCommands()
            CommandGroup(replacing: .appSettings) {
                Button(Loc.t("設定…")) { model.showSettings = true }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button(Loc.t("新しい組…")) { model.showNewPair = true }
                    .keyboardShortcut("n")
            }
            CommandGroup(after: .toolbar) {
                // Esc で組を選ぶのをやめてホームへ（見なおしの途中なら止める。そろえている途中は効かない。
                // シートを出しているときは、シートの［閉じる］などが先に Esc を受け取る）
                Button(Loc.t("すべての組に戻る")) { model.deselect() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .disabled(model.selected == nil || model.running)
                // ホームでは「すべて見なおす」
                Button(model.pair == nil ? Loc.t("すべて見なおす") : Loc.t("見なおす")) { model.pair == nil ? model.checkOthers() : model.check() }
                    .keyboardShortcut("r")
                Button(Loc.t("履歴を全部見る")) { model.showHistory = true }
                    .keyboardShortcut("y")
                    .disabled(model.pair == nil)
            }
        }
    }
}

/// 差し色を変えたら画面を作り直す（色はそのつど設定を読むので、作り直すと新しい色になる）
/// Mac に合わせるときは、システム設定でアクセントカラーを変えたときも作り直す
struct AccentRoot<Content: View>: View {
    @AppStorage(AccentChoice.key) private var accent = AccentChoice.system.rawValue
    @State private var systemColors = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        // 差し色はアプリ全体の tint にはしない（ふつうのボタンまで色付くので）。塗るボタン・リンク・バーにだけ付ける
        content()
            .id("\(accent)-\(systemColors)")
            .onReceive(NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)) { _ in
                if accent == AccentChoice.system.rawValue { systemColors += 1 }
            }
    }
}
