//
//  Models.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  組・前回の記録・ルール。保存の形は Python の試作 CLI（cli/soroe.py）と同じなので、
//  CLI で作った組・記録・ルールをそのまま読める
//

import Foundation

/// 組の種類
nonisolated public enum PairKind: String, Codable, Sendable, CaseIterable {
    /// 両側がほぼ同じ中身（作業フォルダー ⇄ NAS）
    case both
    /// 片方（正）が全部、もう片方はその一部（NAS の資料 ⇄ 持ち出す分）
    case fav
    /// 片方から正へ足していく（Mac → NAS）
    case add
    /// 正の写し（PC → OneDrive）。正は絶対に変えず、相手を正に合わせる（上書き・削除も聞かない）
    case mirror

    public var label: String {
        switch self {
        case .both: Loc.t("双方向")
        case .fav: Loc.t("お気に入り")
        case .add: Loc.t("足すだけ")
        case .mirror: Loc.t("ミラー")
        }
    }
}

/// 左右どちらの側か
nonisolated public enum SideID: String, Codable, Sendable, CaseIterable {
    case left, right

    public var other: SideID { self == .left ? .right : .left }
}

/// 2 か所の組（pairs.json の 1 件）
nonisolated public struct Pair: Codable, Sendable, Identifiable, Hashable {
    public var name: String = ""
    public var left: String
    public var right: String
    public var kind: PairKind
    public var main: SideID?
    public var names: [String]
    public var allowDelete: [SideID]
    public var backup: String?
    public var exclude: [String]?
    public var mounts: [String: String]?
    /// そろえる前に閉じておくアプリ（例：Betterbird）。起動していたら、見なおす・そろえるの前に止めて知らせる。
    /// Windows 版と同じ close_apps。Mac はアプリの名前・実行ファイルの名前・バンドル ID のどれかと（大文字小文字を区別せず）くらべる
    public var closeApps: [String]?

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case left, right, kind, main, names, backup, exclude, mounts
        case allowDelete = "allow_delete"
        case closeApps = "close_apps"
    }

    public init(name: String, left: String, right: String, kind: PairKind, main: SideID? = .right,
                names: [String] = [Loc.t("左"), Loc.t("右")], allowDelete: [SideID] = [.left, .right],
                backup: String? = "side", exclude: [String]? = nil, mounts: [String: String]? = nil,
                closeApps: [String]? = nil) {
        self.name = name
        self.left = left
        self.right = right
        self.kind = kind
        self.main = main
        self.names = names
        self.allowDelete = allowDelete
        self.backup = backup
        self.exclude = exclude
        self.mounts = mounts
        self.closeApps = closeApps
    }

    /// 正の側（お気に入り・足すだけ）
    public var mainSide: SideID { main ?? .right }

    public func path(_ side: SideID) -> String { side == .left ? left : right }

    public func label(_ side: SideID) -> String {
        let i = side == .left ? 0 : 1
        return names.indices.contains(i) ? names[i] : (side == .left ? Loc.t("左") : Loc.t("右"))
    }

    /// 消してよいか。ミラーは正では絶対に消さず、相手では（正に合わせるので）いつも消す
    public func canDelete(_ side: SideID) -> Bool {
        kind == .mirror ? side != mainSide : allowDelete.contains(side)
    }

    /// その側に書いてよいか（ミラーの正には何も書かない）
    /// 本当に消してよい側（ミラーは保存した値ではなく「相手側だけ」）
    public var deletableSides: [SideID] { [SideID.left, .right].filter(canDelete) }

    /// 消してよい側を人に見せる文（なし・Mac・NAS など）
    public var deletableText: String {
        deletableSides.isEmpty ? Loc.t("なし") : deletableSides.map(label).joined(separator: Loc.t("・"))
    }

    public func canWrite(_ side: SideID) -> Bool { kind != .mirror || side != mainSide }

    /// 古い版を残さない（ミラーだけ選べる。OneDrive の版の履歴などに任せる）
    public var keepsNoBackup: Bool { kind == .mirror && backup == "none" }

    public func mount(_ side: SideID) -> String? { mounts?[side.rawValue] }
}

/// 前回そろえたときの、片側のファイルの状態
nonisolated public struct SideRecord: Codable, Sendable, Hashable {
    public var size: Int64
    /// 日時（1970 年からの秒）
    public var m: Double
    /// 中身（SHA-256）。分かっているときだけ
    public var sha: String?

    public init(size: Int64, m: Double, sha: String? = nil) {
        self.size = size
        self.m = m
        self.sha = sha
    }
}

/// 前回そろえたときの、1 つのファイルの左右の状態
nonisolated public struct Recorded: Codable, Sendable, Hashable {
    public var left: SideRecord
    public var right: SideRecord

    public init(left: SideRecord, right: SideRecord) {
        self.left = left
        self.right = right
    }

    public subscript(side: SideID) -> SideRecord { side == .left ? left : right }
}

/// 前回の記録（state/<組>.json）
nonisolated public struct SyncState: Codable, Sendable {
    public var files: [String: Recorded]
    public var syncedAt: String?
    /// 初回に「飛ばす」と答えたもの。決めるまで聞き続ける
    public var undecided: [String]?

    enum CodingKeys: String, CodingKey {
        case files, undecided
        case syncedAt = "synced_at"
    }

    public init(files: [String: Recorded] = [:], syncedAt: String? = nil, undecided: [String]? = nil) {
        self.files = files
        self.syncedAt = syncedAt
        self.undecided = undecided
    }

    /// 前回の記録が無い ＝ 初めての同期
    public var isFirst: Bool { files.isEmpty && syncedAt == nil }
}

/// 聞くことの種類
nonisolated public enum Question: String, Codable, Sendable {
    /// 両方で変わった
    case conflict
    /// 初回で片方にだけある
    case only
    /// 片方で消えた
    case gone
    /// 足すだけで、上書きするか
    case overwrite

    public var label: String {
        switch self {
        case .conflict: Loc.t("両方で変わった")
        case .only: Loc.t("初回で片方にだけある")
        case .gone: Loc.t("片方で消えた")
        case .overwrite: Loc.t("上書き")
        }
    }
}

/// 「今後もこうする」で覚えたルール（rules/<組>.json の 1 件）
nonisolated public struct Rule: Codable, Sendable, Hashable {
    /// どのフォルダー（"" は全体）
    public var folder: String
    public var q: Question
    /// 答えの記号（l・r・n・b・c・d・o・k など、CLI と同じ）
    public var a: String

    public init(folder: String, q: Question, a: String) {
        self.folder = folder
        self.q = q
        self.a = a
    }
}
