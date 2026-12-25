// swift-tools-version:6.2
// アプリの認識のコード（App/Daiuchi/Recognition/*.swift）を Mac で実際の画像に通す試験。
// CI（recognition-test.yml）が、アプリのファイルを Sources/RecognitionTest/ に写してからビルドする。
import PackageDescription

let package = Package(
    name: "RecognitionTest",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../Core")],
    targets: [
        .executableTarget(
            name: "RecognitionTest",
            dependencies: [.product(name: "DaiuchiCore", package: "Core")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
