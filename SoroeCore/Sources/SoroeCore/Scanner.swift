//
//  Scanner.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  片側のフォルダーの中身を調べる。名前は NFC で引き、実際の名前（NFD のこともある）も覚えておく
//

import CryptoKit
import Darwin
import Foundation

nonisolated public let defaultExcludes = [
    ".DS_Store", "._*", "Thumbs.db", "desktop.ini", "@Recycle", "#recycle", "@eaDir",
    ".soroe-tmp-*", "_Soroe_古い版", ".sync.ffs_db", "*.ffs_tmp", ".Trashes", ".fseventsd",
    ".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100",
]

/// NFC にそろえる（NAS では濁点が分かれた NFD の名前があるため）
nonisolated public func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

/// 1 つのファイル
nonisolated public struct FileInfo: Sendable, Hashable {
    /// 実際の相対パス（NFD のこともある）
    public var real: String
    public var size: Int64
    public var mtime: Double
}

/// 片側の中身
nonisolated public final class SideScan: @unchecked Sendable {
    public let side: SideID
    public let root: String
    /// NFC の相対パス → ファイル
    public private(set) var files: [String: FileInfo] = [:]
    /// NFC の相対パス → 実際の相対パス
    public private(set) var dirs: [String: String] = [:]
    /// 読めなかったフォルダー（NFC の相対パス、"" は一番上）。この中は何も分からないので、何も判断しない
    public private(set) var unreadable: [String] = []
    private var shaCache: [String: String] = [:]
    private let excludes: [String]

    public init(pair: Pair, side: SideID) {
        self.side = side
        self.root = pair.path(side)
        self.excludes = defaultExcludes + (pair.exclude ?? [])
    }

    func excluded(rel: String, name: String) -> Bool {
        excludes.contains { fnmatch($0, name, 0) == 0 || fnmatch($0, rel, 0) == 0 }
    }

    /// フォルダーの中を全部調べる。シンボリックリンクはたどらない
    /// フォルダーごとに getattrlistbulk で名前・種類・大きさ・日時をまとめて受け取る（SMB でも往復がフォルダーの数だけで済む）。
    /// 使えないフォルダーだけ、1 個ずつ調べる方法に戻す。progress には見つけたファイルの数を、ときどき知らせる
    @discardableResult
    public func scan(stop: StopFlag? = nil, progress: ((Int) -> Void)? = nil) -> SideScan {
        var stack = [""]
        var lastTold = 0
        while let dir = stack.popLast() {
            if stop?.isStopped == true { break }
            let full = dir.isEmpty ? root : (root as NSString).appendingPathComponent(dir)
            guard let entries = listBulk(full, parent: dir) ?? listSlow(full, parent: dir) else {
                unreadable.append(nfc(dir))
                continue
            }
            for e in entries {
                let name = (e.rel as NSString).lastPathComponent
                let key = nfc(e.rel)
                if excluded(rel: key, name: name) { continue }
                switch e.kind {
                case .dir:
                    dirs[key] = e.rel
                    stack.append(e.rel)
                case .file:
                    files[key] = FileInfo(real: e.rel, size: e.size, mtime: e.mtime)
                case .other:
                    break
                }
            }
            if let progress, files.count - lastTold >= 200 {
                lastTold = files.count
                progress(files.count)
            }
        }
        progress?(files.count)
        return self
    }

    public func fullPath(_ p: String) -> String? {
        files[p].map { (root as NSString).appendingPathComponent($0.real) }
    }

    /// p が読めなかったフォルダーの中か
    public func inUnreadable(_ p: String) -> Bool {
        unreadable.contains { $0.isEmpty || p == $0 || p.hasPrefix($0 + "/") }
    }

    /// 中身の SHA-256（一度計算したら覚えておく）
    public func sha(_ p: String) -> String? {
        if let s = shaCache[p] { return s }
        guard let path = fullPath(p), let s = try? sha256(path: path) else { return nil }
        shaCache[p] = s
        return s
    }

    // ---------------------------------------------------------------- 実行のときに使う

    /// 計算済みの SHA-256 だけ（無ければ計算しない）
    func knownSha(_ p: String) -> String? { shaCache[p] }

    func setSha(_ p: String, _ s: String) { shaCache[p] = s }

    /// こちら側にある今の名前に合わせたフォルダーのパス（無い部分は NFC で作る）
    func realDir(_ nfcDir: String) -> String {
        guard !nfcDir.isEmpty else { return root }
        let parts = nfcDir.split(separator: "/").map(String.init)
        var real: [String] = []
        for i in parts.indices {
            let key = parts[0...i].joined(separator: "/")
            real.append(dirs[key].map { ($0 as NSString).lastPathComponent } ?? parts[i])
        }
        return (root as NSString).appendingPathComponent(real.joined(separator: "/"))
    }

    /// p を書くときの実際のパス（既にあればその名前、無ければ NFC）
    func target(_ p: String) -> String {
        if let f = fullPath(p) { return f }
        return (realDir((p as NSString).deletingLastPathComponent) as NSString)
            .appendingPathComponent((p as NSString).lastPathComponent)
    }

    /// 書いたあとの実際のファイルで覚え直す
    func refresh(_ p: String, at full: String) throws {
        let rel = full.hasPrefix(root + "/") ? String(full.dropFirst(root.count + 1)) : (full as NSString).lastPathComponent
        let st = try fileStat(full)
        files[p] = FileInfo(real: rel, size: st.size, mtime: st.mtime)
    }

    func drop(_ p: String) {
        files[p] = nil
        shaCache[p] = nil
    }
}

// ---------------------------------------------------------------- フォルダー 1 つ分を読む

nonisolated struct DirEntry {
    enum Kind { case file, dir, other }
    var rel: String
    var kind: Kind
    var size: Int64 = 0
    var mtime: Double = 0
}

nonisolated private func attrs(_ x: some BinaryInteger) -> attrgroup_t { attrgroup_t(truncatingIfNeeded: x) }

/// getattrlistbulk でフォルダー 1 つ分をまとめて読む。使えないときは nil
nonisolated func listBulk(_ path: String, parent: String) -> [DirEntry]? {
    let fd = open(path, O_RDONLY | O_DIRECTORY)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var al = attrlist()
    al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
    al.commonattr = attrs(ATTR_CMN_RETURNED_ATTRS) | attrs(ATTR_CMN_NAME) | attrs(ATTR_CMN_ERROR)
        | attrs(ATTR_CMN_OBJTYPE) | attrs(ATTR_CMN_MODTIME)
    al.fileattr = attrs(ATTR_FILE_DATALENGTH)
    let bufSize = 256 * 1024
    let buf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 16)
    defer { buf.deallocate() }
    var out: [DirEntry] = []
    while true {
        let n = getattrlistbulk(fd, &al, buf, bufSize, 0)
        if n < 0 { return nil }
        if n == 0 { return out }
        var cur = buf
        for _ in 0..<n {
            // 1 件の並び：長さ・返ってきた項目・(エラー)・名前・種類・更新日時・(ファイルなら大きさ)
            let len = Int(cur.loadUnaligned(as: UInt32.self))
            defer { cur += len }
            var f = cur + 4
            let ret = f.loadUnaligned(as: attribute_set_t.self)
            f += MemoryLayout<attribute_set_t>.size
            if ret.commonattr & attrs(ATTR_CMN_ERROR) != 0 {
                if f.loadUnaligned(as: UInt32.self) != 0 { continue }
                f += 4
            }
            guard ret.commonattr & attrs(ATTR_CMN_NAME) != 0 else { continue }
            let ref = f.loadUnaligned(as: attrreference_t.self)
            let name = String(cString: (f + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
            f += MemoryLayout<attrreference_t>.size
            guard ret.commonattr & attrs(ATTR_CMN_OBJTYPE) != 0 else { continue }
            let type = f.loadUnaligned(as: UInt32.self)
            f += 4
            var mtime = 0.0
            if ret.commonattr & attrs(ATTR_CMN_MODTIME) != 0 {
                let ts = f.loadUnaligned(as: timespec.self)
                mtime = Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
                f += MemoryLayout<timespec>.size
            }
            let rel = parent.isEmpty ? name : parent + "/" + name
            switch type {
            case VDIR.rawValue:
                out.append(DirEntry(rel: rel, kind: .dir, mtime: mtime))
            case VREG.rawValue:
                guard ret.fileattr & attrs(ATTR_FILE_DATALENGTH) != 0 else {
                    // 大きさが返ってこなかったら、このファイルだけ 1 個ずつ調べる
                    if let st = try? fileStat(path + "/" + name) {
                        out.append(DirEntry(rel: rel, kind: .file, size: st.size, mtime: st.mtime))
                    }
                    continue
                }
                out.append(DirEntry(rel: rel, kind: .file, size: f.loadUnaligned(as: Int64.self), mtime: mtime))
            default:
                out.append(DirEntry(rel: rel, kind: .other))   // シンボリックリンクなどはたどらない
            }
        }
    }
}

/// 1 個ずつ調べる（getattrlistbulk が使えないとき）。フォルダーが読めなければ nil
nonisolated func listSlow(_ path: String, parent: String) -> [DirEntry]? {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
    return names.compactMap { name in
        let rel = parent.isEmpty ? name : parent + "/" + name
        guard let a = try? FileManager.default.attributesOfItem(atPath: path + "/" + name) else { return nil }
        let date = (a[.modificationDate] as? Date ?? .distantPast).timeIntervalSince1970
        switch a[.type] as? FileAttributeType {
        case .typeDirectory: return DirEntry(rel: rel, kind: .dir, mtime: date)
        case .typeRegular: return DirEntry(rel: rel, kind: .file, size: (a[.size] as? NSNumber)?.int64Value ?? 0, mtime: date)
        default: return DirEntry(rel: rel, kind: .other)
        }
    }
}

/// サイズと日時
nonisolated func fileStat(_ path: String) throws -> (size: Int64, mtime: Double) {
    let a = try FileManager.default.attributesOfItem(atPath: path)
    let size = (a[.size] as? NSNumber)?.int64Value ?? 0
    let date = a[.modificationDate] as? Date ?? .distantPast
    return (size, date.timeIntervalSince1970)
}

nonisolated public func sha256(path: String, onRead: ((Int64) -> Void)? = nil) throws -> String {
    let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? h.close() }
    var hasher = SHA256()
    var read: Int64 = 0
    // 1 MB ごとに手放す。autoreleasepool がないと、読んだ分がファイル（や比べ終わるまでの全部）の大きさだけたまる
    while try autoreleasepool(invoking: {
        guard let data = try h.read(upToCount: 1 << 20), !data.isEmpty else { return false }
        hasher.update(data: data)
        read += Int64(data.count)
        onRead?(read)
        return true
    }) {}
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// 少しずつ読みながら SHA-256 を計算する
nonisolated struct SHA256Stream {
    private var h = SHA256()

    mutating func update(_ data: Data) { h.update(data: data) }

    var hex: String { h.finalize().map { String(format: "%02x", $0) }.joined() }
}
