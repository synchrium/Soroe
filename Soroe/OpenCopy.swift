//
//  OpenCopy.swift
//  Soroe
//
//  Created by synchrium on 2026/12/05
//
//  Copyright (C) 2026  synchrium
//
//  聞くことの版を開いて確かめる：本物ではなく、開くときに写しを一時フォルダーへ作り、ロックして開く。
//  本物には一切触らないので、開いても判断が変わらない（うっかり保存もできない）。比べるのは FileMerge があれば（Windows 版 OpenCopy.cs と同じ考え）
//

import AppKit

enum OpenCopy {
    /// 写しの置き場所（一時フォルダー/Soroe/open）。起動のときに片付ける
    static var base: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Soroe/open", isDirectory: true) }

    /// 写しを全部片付ける（ロックを外してから消す）
    static func cleanup() {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: base, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in e {
            try? fm.setAttributes([.immutable: false, .posixPermissions: 0o644], ofItemAtPath: url.path)
        }
        try? fm.removeItem(at: base)
    }

    /// その側にこのファイルがあるか
    static func has(_ sides: [SideID: SideScan]?, _ side: SideID, _ rel: String) -> Bool {
        sides?[side]?.files[rel] != nil
    }

    /// 写しを作る。見なおしたあとに本物が変わっていたら changed
    private static func make(_ pair: Pair, _ sides: [SideID: SideScan], _ side: SideID, _ rel: String, in dir: URL) throws -> (url: URL, changed: Bool) {
        guard let scan = sides[side], let ent = scan.files[rel], let full = scan.fullPath(rel) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let a = try FileManager.default.attributesOfItem(atPath: full)
        let size = (a[.size] as? NSNumber)?.int64Value ?? -1
        let mtime = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let changed = size != ent.size || abs(mtime - ent.mtime) > mtimeSlack
        let label = pair.label(side).replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let name = (rel as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        let dst = dir.appendingPathComponent(stem + Loc.f("（{0} の版）", label) + (ext.isEmpty ? "" : "." + ext))
        try FileManager.default.copyItem(at: URL(fileURLWithPath: full), to: dst)
        // 読み取り専用＋ロック（Finder の「ロック」と同じ。開いたアプリで保存しようとすると止まる）
        try? FileManager.default.setAttributes([.posixPermissions: 0o444, .immutable: true], ofItemAtPath: dst.path)
        return (dst, changed)
    }

    private static func newDir() throws -> URL {
        let dir = base.appendingPathComponent(timeText(Date(), "yyyyMMdd-HHmmss-SSS"), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func notice(_ text: String) {
        let a = NSAlert()
        a.messageText = text
        a.addButton(withTitle: Loc.t("OK"))
        a.runModal()
    }

    private static func changedNotice() {
        notice(Loc.t("見なおしたあとに、このファイルは変わっています。開いたのは今の中身です。決める前に、もう一度見なおしてください。"))
    }

    /// その側の版の写しを、いつものアプリで開く
    static func open(_ pair: Pair, _ sides: [SideID: SideScan], _ side: SideID, _ rel: String) {
        do {
            let (url, changed) = try make(pair, sides, side, rel, in: newDir())
            NSWorkspace.shared.open(url)
            if changed { changedNotice() }
        } catch {
            notice(Loc.f("開けませんでした：{0}", error.localizedDescription))
        }
    }

    /// FileMerge（Xcode に入っている）の場所。無ければ nil
    static func fileMerge() -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.FileMerge")
    }

    /// FileMerge と同じ Xcode の opendiff（あれば。FileMerge が起動中でも新しい比べる窓を開ける）
    private static func opendiff(_ app: URL) -> URL? {
        // …/Xcode.app/Contents/Applications/FileMerge.app → …/Xcode.app/Contents/Developer/usr/bin/opendiff
        let p = app.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Developer/usr/bin/opendiff")
        return FileManager.default.isExecutableFile(atPath: p.path) ? p : nil
    }

    /// 左右の版の写しを FileMerge で並べる
    static func compare(_ pair: Pair, _ sides: [SideID: SideScan], _ rel: String) {
        guard let app = fileMerge() else { return }
        do {
            let dir = try newDir()
            let (l, lc) = try make(pair, sides, .left, rel, in: dir)
            let (r, rc) = try make(pair, sides, .right, rel, in: dir)
            if let od = opendiff(app) {
                let p = Process()
                p.executableURL = od
                p.arguments = [l.path, r.path]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try p.run()
            } else {
                let c = NSWorkspace.OpenConfiguration()
                c.arguments = ["-left", l.path, "-right", r.path]
                NSWorkspace.shared.openApplication(at: app, configuration: c)
            }
            if lc || rc { changedNotice() }
        } catch {
            notice(Loc.f("比べられませんでした：{0}", error.localizedDescription))
        }
    }

    /// その側の場所を Finder で見せる（ファイルがあれば選んだ状態、無ければ入るはずのフォルダー）
    static func reveal(_ pair: Pair, _ sides: [SideID: SideScan]?, _ side: SideID, _ rel: String) {
        if let full = sides?[side]?.fullPath(rel) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: full)])
            return
        }
        let root = pair.path(side)
        var dir = ((root as NSString).appendingPathComponent(rel) as NSString).deletingLastPathComponent
        var isDir: ObjCBool = false
        while dir.count > root.count && !(FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) && isDir.boolValue) {
            dir = (dir as NSString).deletingLastPathComponent
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: dir.count >= root.count ? dir : root, isDirectory: true))
    }
}
