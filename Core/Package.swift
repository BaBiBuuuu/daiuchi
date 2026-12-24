// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "DaiuchiCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "DaiuchiCore", targets: ["DaiuchiCore"]),
    ],
    targets: [
        .target(name: "DaiuchiCore"),
        // 判断の速さを測る道具（アプリには入らない）
        .executableTarget(name: "DaiuchiBench", dependencies: ["DaiuchiCore"]),
        // 役と点数の計算を Python 版と照合する道具（アプリには入らない。rules-check.yml）
        .executableTarget(name: "DaiuchiRulesCheck", dependencies: ["DaiuchiCore"]),
        // AI どうしの自己対戦（アプリには入らない。arena.yml）
        .executableTarget(name: "DaiuchiArena", dependencies: ["DaiuchiCore"]),
        .testTarget(
            name: "DaiuchiCoreTests",
            dependencies: ["DaiuchiCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
