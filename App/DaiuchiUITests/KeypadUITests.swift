import XCTest

/// テンキー（ハードウェアキーボード）で場の情報を入れる試験（design/keypad-input.md）。
/// シミュレータでは文字の列のキー（3、/、-、Tab、Delete）でまねる。テンキーのキーの番号の読み替えは Core の単体試験で確かめる。
final class KeypadUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    private var status: XCUIElement { app.descendants(matching: .any)["keypadStatus"].firstMatch }

    private func expectStatus(_ text: String, _ message: String) {
        let pred = NSPredicate(format: "label CONTAINS %@", text)
        let exp = expectation(for: pred, evaluatedWith: status)
        let r = XCTWaiter().wait(for: [exp], timeout: 5)
        if r != .completed {
            XCTFail("「\(text)」が出ない（\(message)）。表示：\(status.label) \((status.value as? String) ?? "")")
        }
        print("テンキーの表示:", status.label, (status.value as? String) ?? "", "←", message)
    }

    private func attach(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testKeypadRecordsDiscardsUndoAndModes() throws {
        // シミュレータの試験では Backspace・Return が届かない（Tab と文字のキーは届く）。
        // 取り消しを U、確定を E にも割り当てて、キーから記録までの流れを確かめる。実物の BS・Enter は実機で確かめる
        app.launchArguments = ["-uiTestKeys"]
        app.launch()
        sleep(2)

        // 3 → /（萬子）で三萬。席は打つ順から下家
        app.typeKey("3", modifierFlags: [])
        app.typeKey("/", modifierFlags: [])
        expectStatus("下家、三萬", "捨て牌")
        // 9 → -（索子）で九索。次は対面
        app.typeKey("9", modifierFlags: [])
        app.typeKey("-", modifierFlags: [])
        expectStatus("対面、九索", "捨て牌")
        attach("1_捨て牌を2枚")

        // 取り消し（実物では BS）
        app.typeKey("u", modifierFlags: [])
        expectStatus("取り消し、九索", "取り消し")

        // Tab でモード（牌効率モードは 捨て牌 ⇄ 局）
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        expectStatus("局モード", "モード")
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        expectStatus("捨て牌モード", "モード")

        // 種類のキーだけでは入らない（直前の表示は変わらない）
        app.typeKey("/", modifierFlags: [])
        expectStatus("取り消し、九索", "数字なし")
        // Enter（実物）で読み返し：表示は変わらない
        app.typeKey("e", modifierFlags: [])
        expectStatus("取り消し、九索", "読み返し")

        // 局モードで Enter（E）→ 新しい局。場の情報は空になり、次の捨て牌は下家から
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        expectStatus("局モード", "モード")
        app.typeKey("e", modifierFlags: [])
        expectStatus("捨て牌モード", "新しい局")
        app.typeKey("1", modifierFlags: [])
        app.typeKey("-", modifierFlags: [])
        expectStatus("下家、一索", "新しい局のあとの捨て牌")
        attach("2_取り消しとモード")
    }

    func testDebugLiveOverlayIsShown() throws {
        app.launchArguments = ["-uiTestDebugLive"]
        app.launch()
        let live = app.descendants(matching: .any)["debugLive"].firstMatch
        XCTAssertTrue(live.waitForExistence(timeout: 10), "デバッグ表示が出ていない")
        attach("3_デバッグ表示")
    }
}
