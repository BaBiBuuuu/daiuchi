import XCTest

/// 同梱した認識モデルが、アプリの中で読み込めていることを確かめる。
/// 期待するモデルの名前を環境変数 EXPECT_MODEL で渡したときだけ動く（xcodebuild には TEST_RUNNER_EXPECT_MODEL で渡す）。
final class BundledModelUITests: XCTestCase {
    func testBundledModelIsLoaded() throws {
        guard let name = ProcessInfo.processInfo.environment["EXPECT_MODEL"], !name.isEmpty else {
            throw XCTSkip("モデルを入れないビルド")
        }
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(app.buttons["設定"].waitForExistence(timeout: 20))
        // 読み込みは裏で行うので、終わるまで待つ（読めたら対局の案内に変わる）
        XCTAssertTrue(text(app, "配牌を待っています").waitForExistence(timeout: 180), "モデルが読み込まれていない")
        XCTAssertFalse(text(app, "モデルを読み込めません").exists, "モデルの読み込みに失敗した")

        app.buttons["設定"].tap()
        let row = text(app, name)
        // 速く送ると、目当ての行を通り過ぎてしまう
        for _ in 0..<30 where !row.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(row.exists, "設定に「\(name)」が出ていない")
        print("モデルの表示:", row.label)
        XCTAssertFalse(text(app, "モデルを読み込めません").exists, "モデルの読み込みに失敗した")
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = "6_モデル"
        a.lifetime = .keepAlways
        add(a)
    }

    private func text(_ app: XCUIApplication, _ s: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }
}
