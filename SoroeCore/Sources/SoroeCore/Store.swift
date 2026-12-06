//
//  Store.swift
//  SoroeCore
//
//  Created by synchrium on 2026/11/18
//
//  Copyright (C) 2026  synchrium
//
//  組・前回の記録・ルール・履歴を読み書きする（CLI と同じ ~/Library/Application Support/Soroe、SOROE_HOME で変えられる）
//  形も CLI と同じなので、CLI とアプリのどちらでそろえても続きができる
//

import Darwin
import Foundation

nonisolated public struct Store: Sendable {
    public let home: String

    public init(home: String? = nil) {
        if let home {
            self.home = home
        } else if let env = ProcessInfo.processInfo.environment["SOROE_HOME"], !env.isEmpty {
            self.home = env
        } else {
            self.home = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/Soroe")
        }
    }

    public func url(_ rel: String) -> URL { URL(fileURLWithPath: home).appendingPathComponent(rel) }

    func load<T: Decodable>(_ rel: String, as: T.Type) throws -> T? {
        let u = url(rel)
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: u))
    }

    /// 組の一覧（名前の順）
    public func pairs() throws -> [Pair] {
        let dict = try load("pairs.json", as: [String: Pair].self) ?? [:]
        return dict.map { name, p in
            var p = p
            p.name = name
            return p
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func state(_ name: String) throws -> SyncState {
        try load("state/\(name).json", as: SyncState.self) ?? SyncState()
    }

    public func rules(_ name: String) throws -> [Rule] {
        try load("rules/\(name).json", as: [Rule].self) ?? []
    }

    // ---------------------------------------------------------------- 書く（CLI と同じ形）

    /// 一時ファイルに書いてから入れ替える（途中で落ちても前の版が残る）
    func save<T: Encodable>(_ value: T, _ rel: String) throws {
        let u = url(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let tmp = u.appendingPathExtension("tmp")
        try enc.encode(value).write(to: tmp)
        guard rename(tmp.path, u.path) == 0 else { throw RunError.io(Loc.f("保存できませんでした: {0}", u.path), errno) }
    }

    public func saveState(_ name: String, _ state: SyncState) throws {
        try save(state, "state/\(name).json")
    }

    public func saveRules(_ name: String, _ rules: [Rule]) throws {
        try save(rules, "rules/\(name).json")
    }

    /// 組ごとの鍵（そろえている間だけ持つ）。ほかで持っていたら止める
    public func lockPair(_ name: String) throws(PlanStop) -> PairLock {
        let u = url("locks/\(name).lock")
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(u.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { throw .busy(name: name) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw .busy(name: name) }
        return PairLock(fd: fd)
    }

    /// 履歴に 1 行足す（時刻・PC・何をした・どれ・くわしく）
    public func appendLog(_ name: String, _ what: String, _ path: String = "", _ detail: String = "") {
        let u = url("logs/\(name).log")
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "\(timeText(Date(), "yyyy-MM-dd HH:mm:ss"))\t\(hostName())\t\(what)\t\(path)\t\(detail)\n"
        guard let data = line.data(using: .utf8) else { return }
        if !FileManager.default.fileExists(atPath: u.path) {
            FileManager.default.createFile(atPath: u.path, contents: nil)
        }
        guard let h = try? FileHandle(forWritingTo: u) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }

    /// 履歴（logs/<組>.log）の新しい方から limit 件
    public func log(_ name: String, limit: Int = 50) -> [LogLine] {
        guard let text = try? String(contentsOf: url("logs/\(name).log"), encoding: .utf8) else { return [] }
        let lines = text.split(separator: "\n").suffix(limit).compactMap { LogLine(tsv: String($0)) }
        return lines.reversed()
    }
}

/// 組の鍵。unlock で放す（プロセスが落ちたら OS が放す）
nonisolated public final class PairLock: @unchecked Sendable {
    private var fd: Int32
    init(fd: Int32) { self.fd = fd }
    public func unlock() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }
    deinit { unlock() }
}

/// 履歴の 1 行（時刻・PC・何をした・どれ・くわしく）
nonisolated public struct LogLine: Sendable, Hashable, Identifiable {
    public var time: String
    public var host: String
    public var what: String
    public var path: String
    public var detail: String

    public var id: String { time + what + path + detail }

    public init(time: String, host: String, what: String, path: String, detail: String) {
        (self.time, self.host, self.what, self.path, self.detail) = (time, host, what, path, detail)
    }

    init?(tsv: String) {
        let f = tsv.components(separatedBy: "\t")
        guard f.count >= 5 else { return nil }
        (time, host, what, path, detail) = (f[0], f[1], f[2], f[3], f[4])
    }
}

/// 時刻を決まった形の文字にする（この Mac の時間帯で）
nonisolated func timeText(_ d: Date, _ format: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = format
    return f.string(from: d)
}

/// この PC の名前（CLI の socket.gethostname() と同じ）
nonisolated func hostName() -> String {
    var buf = [CChar](repeating: 0, count: 256)
    guard gethostname(&buf, buf.count) == 0 else { return "?" }
    return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}
