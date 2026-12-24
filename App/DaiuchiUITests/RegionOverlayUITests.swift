import XCTest

/// 対局画面の「牌を探す領域」の枠を、その場で動かせることを確かめる（0.5.1）。
/// シミュレータにはカメラがないので映像は出ないが、枠と操作は同じように動く。
final class RegionOverlayUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft   // ホームインジケータが右（アプリの向き）
    }

    func testRegionFrameIsShownAndEditableInPlace() throws {
        app.launch()
        dismissPermissionAlerts()

        let frame = app.descendants(matching: .any)["regionFrame"].firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 10), "枠が対局画面に出ていない")
        let before = values(frame)
        attach("1_枠が出ている")
        print("最初の枠（0〜1000）:", before)

        // 鍵をかけた状態（ふだん）では、ドラッグしても動かない
        drag(frame, from: CGVector(dx: 0.5, dy: 0.5), by: CGVector(dx: -60, dy: -30))
        XCTAssertEqual(values(frame), before, "ふだんの状態で枠が動いてしまった")

        // 「枠」ボタンで動かせる状態にする
        let edit = app.buttons["牌を探す領域を動かす"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "枠のボタンがない")
        edit.tap()
        attach("2_動かせる状態")

        // 右下の角を左上へ：小さくなる
        drag(frame, from: CGVector(dx: 1, dy: 1), by: CGVector(dx: -120, dy: -50))
        let resized = values(frame)
        print("右下の角を動かした後:", resized)
        XCTAssertLessThan(resized[2], before[2] - 50, "幅が小さくならない")
        XCTAssertLessThan(resized[3], before[3] - 30, "高さが小さくならない")
        XCTAssertEqual(resized[0], before[0], accuracy: 2, "右下を動かしたのに左が動いた")
        XCTAssertEqual(resized[1], before[1], accuracy: 2, "右下を動かしたのに上が動いた")

        // 左上の角を右下へ：さらに小さくなり、右下は動かない
        drag(frame, from: CGVector(dx: 0, dy: 0), by: CGVector(dx: 40, dy: 20))
        let resized2 = values(frame)
        print("左上の角を動かした後:", resized2)
        XCTAssertGreaterThan(resized2[0], resized[0] + 10, "左上の角で左が動かない")
        XCTAssertEqual(resized2[0] + resized2[2], resized[0] + resized[2], accuracy: 3, "左上を動かしたのに右が動いた")

        // 中をドラッグ：大きさを変えずに動く
        drag(frame, from: CGVector(dx: 0.5, dy: 0.5), by: CGVector(dx: 60, dy: 30))
        let moved = values(frame)
        print("中をドラッグした後:", moved)
        XCTAssertGreaterThan(moved[0], resized2[0] + 10, "右へ動かない")
        XCTAssertGreaterThan(moved[1], resized2[1] + 5, "下へ動かない")
        XCTAssertEqual(moved[2], resized2[2], accuracy: 2, "動かしただけなのに幅が変わった")
        XCTAssertEqual(moved[3], resized2[3], accuracy: 2, "動かしただけなのに高さが変わった")
        attach("3_動かした後")

        // 完了で鍵をかける
        app.buttons["枠を決める"].tap()
        XCTAssertTrue(app.buttons["牌を探す領域を動かす"].waitForExistence(timeout: 5))
        attach("4_完了")

        // 起動し直しても残っている
        app.terminate()
        app.launch()
        dismissPermissionAlerts()
        let again = app.descendants(matching: .any)["regionFrame"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        XCTAssertEqual(values(again), moved, "起動し直したら枠が戻った")
        attach("5_起動し直した後")
    }

    // MARK: - 補助

    private func values(_ e: XCUIElement) -> [Double] {
        let s = (e.value as? String) ?? ""
        let v = s.split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(v.count, 4, "枠の値が読めない: \(s)")
        return v
    }

    private func drag(_ e: XCUIElement, from: CGVector, by: CGVector) {
        let start = e.coordinate(withNormalizedOffset: from)
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(by))
    }

    private func attach(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// カメラ・マイクなどの許可の確認が出たら許可する
    private func dismissPermissionAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<4 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 3) else { return }
            let buttons = alert.buttons
            let allow = buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "OK", "許可", "Allow While Using App"])).firstMatch
            if allow.exists { allow.tap() } else { buttons.element(boundBy: buttons.count - 1).tap() }
        }
    }
}
