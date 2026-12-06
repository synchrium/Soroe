//
//  StopMessageTests.swift
//  SoroeCoreTests
//
//  Created by synchrium on 2026/12/06
//
//  Copyright (C) 2026  synchrium
//
//  止める文に出すパスは、ホームフォルダーを ~ に縮める（ユーザー名が、共有するスクリーンショットなどに写らないように）
//

import Foundation
import Testing
@testable import SoroeCore

@Suite struct StopMessageTests {
    @Test func 止める文はホームフォルダーを縮めて出す() {
        let home = NSHomeDirectory()
        let path = home + "/Documents/仕事"
        let stops: [PlanStop] = [
            .notFound(label: "Mac", path: path),
            .empty(label: "Mac", path: path, before: 12),
            .mirrorEmpty(label: "Mac", path: path, other: "NAS"),
        ]
        for stop in stops {
            #expect(stop.message.contains("~/Documents/仕事"))
            #expect(!stop.message.contains(home))
        }
    }

    @Test func ホームの外のパスはそのまま() {
        let stop = PlanStop.notFound(label: "NAS", path: "/Volumes/NAS/仕事")
        #expect(stop.message.contains("/Volumes/NAS/仕事"))
    }
}
