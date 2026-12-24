import DaiuchiCore
import SwiftUI

/// 対局画面の下に出す、テンキーの入力の状態（公開の情報だけ。design/keypad-input.md 7章）
struct KeypadStatusBar: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var keyboard: KeyboardMonitor

    var body: some View {
        if app.settings.keypadEnabled && (keyboard.connected || !app.keypadLast.isEmpty) {
            HStack(spacing: 10) {
                Image(systemName: keyboard.connected ? "keyboard" : "keyboard.badge.exclamationmark")
                Text("\(app.keypadMode.title)モード").bold()
                if !app.keypadPending.isEmpty { Text(app.keypadPending).foregroundStyle(.yellow) }
                if !app.keypadLast.isEmpty { Text("直前：\(app.keypadLast)") }
            }
            .font(.callout)
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.black.opacity(0.6), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("keypadStatus")
            .accessibilityValue(String(format: "key=0x%02X", app.lastKeyCode))
        }
    }
}

/// デバッグ表示：読み取った牌の枠と名前を、映像の位置に重ねる（デバッグ画面で入れたときだけ）
struct DebugLiveOverlay: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        GeometryReader { geo in
            let shown = RegionOverlay.shownImageRect(in: geo.size)
            let tiles = app.autoStatus.liveTiles
            ZStack(alignment: .topLeading) {
                ForEach(tiles) { t in
                    let r = CGRect(x: shown.minX + t.rect.minX * shown.width, y: shown.minY + t.rect.minY * shown.height,
                                   width: t.rect.width * shown.width, height: t.rect.height * shown.height)
                    Rectangle().stroke(t.score >= 0.6 ? Color.cyan : Color.orange, lineWidth: 2)
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                    Text(t.tile.map(Phrase.displayName) ?? t.label)
                        .font(.caption2.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 2)
                        .background(t.score >= 0.6 ? Color.cyan : Color.orange)
                        .offset(x: r.minX, y: r.maxY + 1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(tiles) { t in
                            if let tile = t.tile {
                                TileFace(tile: tile, compact: true).frame(width: 26)
                            } else {
                                Text("裏").font(.caption2).frame(width: 26, height: 34).background(.gray)
                            }
                        }
                    }
                    Text("デバッグ表示中　\(tiles.count)枚　分類 \(Int(app.autoStatus.classifyMs))ms"
                         + (app.settings.autoMode ? "" : "（自動モードのときだけ読みます）"))
                        .font(.caption.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.red, in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.leading, 16).padding(.bottom, 54)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                .accessibilityIdentifier("debugLive")
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }
}

/// キーの登録（design/keypad-input.md 5.3節）。働きを順に案内し、押されたキーを割り当てる
struct KeyRegistrationView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var map = KeyMap.standard
    @State private var message = ""

    private var actions: [KeyAction] { KeyAction.registrable }

    var body: some View {
        VStack(spacing: 16) {
            if step < actions.count {
                Text("「\(actions[step].title)」に使うキーを押してください")
                    .font(.title2.bold())
                Text("\(step + 1) / \(actions.count)").foregroundStyle(.secondary)
            } else {
                Text("登録できました").font(.title2.bold())
                Button("この割り当てにする") {
                    app.settings.keyMap = map
                    app.announcer.speakInfo("キーの割り当てを保存しました")
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.orange) }
            Text("数字は、テンキーの数字キーのまま使います。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("最初から") { step = 0; map = .standard; message = "" }
                Spacer()
                Button("初期の割り当てに戻す") {
                    app.settings.keyMap = .standard
                    dismiss()
                }
            }
            .padding(.horizontal)
            KeypadCaptureView(enabled: true) { code in press(code) }
                .frame(width: 1, height: 1)
        }
        .padding()
        .navigationTitle("キーの登録")
        .onAppear {
            map = app.settings.keyMap
            app.announcer.speakInfo("「\(actions[0].title)」に使うキーを押してください")
        }
    }

    private func press(_ code: Int) {
        guard step < actions.count else { return }
        if let a = map.actions[code], a.digit != nil {
            message = "数字キーは使えません。別のキーを押してください"
            app.announcer.beep(.error)
            return
        }
        // この登録で、前の働きにもう割り当てたキーなら、やり直し
        if actions[..<step].contains(where: { map.actions[code] == $0 }) {
            message = "そのキーは「\(map.actions[code]!.title)」に使っています"
            app.announcer.beep(.error)
            return
        }
        map.assign(actions[step], to: code)
        message = ""
        app.announcer.beep(.ok)
        step += 1
        if step < actions.count {
            app.announcer.speakInfo("「\(actions[step].title)」に使うキーを押してください")
        } else {
            app.announcer.speakInfo("登録できました")
        }
    }
}
