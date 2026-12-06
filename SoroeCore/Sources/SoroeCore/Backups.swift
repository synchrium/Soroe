//
//  Backups.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/21
//
//  Copyright (C) 2026  synchrium
//
//  古い版（上書き・削除の前に退避したもの）の一覧と片付け。
//  置き場所は、その側の _Soroe_古い版/<日時>/… か、この PC の backups/<組>/<日時>/<表示名>/…
//  片付けるのは人が選んだときだけ。できればゴミ箱へ、ゴミ箱が無い場所（NAS など）はその場で消す
//

import Foundation

/// 1 回分の古い版（そろえた 1 回 × 1 つの側）
nonisolated public struct BackupBatch: Sendable, Identifiable, Hashable {
    /// どちらの側の古い版か（この PC に置いたものは、元の側）
    public var side: SideID
    /// 「2026-11-21_133429」
    public var stamp: String
    /// そのフォルダー
    public var path: String
    /// この PC に置いたもの
    public var local: Bool
    public var files: Int
    public var bytes: Int64
    /// 中のファイルの相対パス（先頭の数件だけ見せる）
    public var sample: [String]

    public var id: String { path }

    /// 日時（stamp から）
    public var date: Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return f.date(from: stamp)
    }
}

nonisolated extension Store {
    /// 組の古い版を、新しい順に
    public func backups(_ pair: Pair) -> [BackupBatch] {
        var out: [BackupBatch] = []
        for side in SideID.allCases {
            let dir = (pair.path(side) as NSString).appendingPathComponent(backupDirName)
            for stamp in subdirs(dir) {
                out.append(batch(side: side, stamp: stamp, path: (dir as NSString).appendingPathComponent(stamp), local: false))
            }
        }
        let localDir = [home, "backups", pair.name].reduce("") { $0.isEmpty ? $1 : ($0 as NSString).appendingPathComponent($1) }
        for stamp in subdirs(localDir) {
            let stampDir = (localDir as NSString).appendingPathComponent(stamp)
            for side in SideID.allCases {
                let p = (stampDir as NSString).appendingPathComponent(pair.label(side))
                if FileManager.default.fileExists(atPath: p) {
                    out.append(batch(side: side, stamp: stamp, path: p, local: true))
                }
            }
        }
        return out.sorted { ($0.stamp, $0.side.rawValue) > ($1.stamp, $1.side.rawValue) }
    }

    func subdirs(_ dir: String) -> [String] {
        (listBulk(dir, parent: "") ?? listSlow(dir, parent: "") ?? []).filter { $0.kind == .dir }.map(\.rel)
    }

    func batch(side: SideID, stamp: String, path: String, local: Bool) -> BackupBatch {
        var files = 0, bytes: Int64 = 0, sample: [String] = []
        var stack = [""]
        while let d = stack.popLast() {
            let full = d.isEmpty ? path : (path as NSString).appendingPathComponent(d)
            for e in listBulk(full, parent: d) ?? listSlow(full, parent: d) ?? [] {
                switch e.kind {
                case .dir: stack.append(e.rel)
                case .file where !e.rel.hasSuffix(".DS_Store"):
                    files += 1
                    bytes += e.size
                    if sample.count < 5 { sample.append(e.rel) }
                default: break
                }
            }
        }
        return BackupBatch(side: side, stamp: stamp, path: path, local: local, files: files, bytes: bytes, sample: sample.sorted())
    }

    /// 古い版を片付ける。ゴミ箱に入れられればゴミ箱へ（戻せる）、入れられない場所はその場で消す。
    /// 戻り値は、ゴミ箱に入れたかどうか
    @discardableResult
    public func removeBackup(_ pair: Pair, _ b: BackupBatch, useTrash: Bool = true) throws -> Bool {
        // 古い版の置き場所の中だけ（ほかの場所を消さないように）
        let allowed = b.local
            ? [home, "backups", pair.name].reduce("") { $0.isEmpty ? $1 : ($0 as NSString).appendingPathComponent($1) } + "/"
            : (pair.path(b.side) as NSString).appendingPathComponent(backupDirName) + "/"
        guard b.path.hasPrefix(allowed), !b.stamp.isEmpty, !b.stamp.contains("/") else {
            throw RunError.notAllowed(Loc.f("古い版の置き場所ではありません: {0}", b.path))
        }
        let fm = FileManager.default
        var trashed = useTrash
        do {
            guard useTrash else { throw CocoaError(.featureUnsupported) }
            try fm.trashItem(at: URL(fileURLWithPath: b.path), resultingItemURL: nil)
        } catch {
            trashed = false
            try fm.removeItem(atPath: b.path)
        }
        // この PC に置いたものは、日時のフォルダーが空になったら片付ける
        if b.local {
            let stampDir = (b.path as NSString).deletingLastPathComponent
            if (try? fm.contentsOfDirectory(atPath: stampDir))?.filter({ $0 != ".DS_Store" }).isEmpty == true {
                try? fm.removeItem(atPath: stampDir)
            }
        }
        appendLog(pair.name, "古い版を片付けた", "", Loc.f("{0} の {1}（{2} 個・", pair.label(b.side), b.stamp, b.files)
                  + Loc.f("{0}）", Loc.bytes(b.bytes))
                  + (trashed ? Loc.t("をゴミ箱へ") : Loc.t("を消した（ゴミ箱の無い場所）")))
        return trashed
    }
}
