// swift-tools-version: 6.0
// SoroeCore：Soroe の中身（組・前回の記録・ルール・何をするかの判断）。Python の試作 CLI（cli/soroe.py）を Swift に移したもの
// アプリ（Soroe.xcodeproj）は Sources/SoroeCore のフォルダーをそのまま取り込んで使う
import PackageDescription

let package = Package(
    name: "SoroeCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SoroeCore", targets: ["SoroeCore"]),
        .executable(name: "soroe-plan", targets: ["soroe-plan"]),
    ],
    targets: [
        .target(name: "SoroeCore"),
        .executableTarget(name: "soroe-plan", dependencies: ["SoroeCore"]),
        .testTarget(name: "SoroeCoreTests", dependencies: ["SoroeCore"]),
    ]
)
