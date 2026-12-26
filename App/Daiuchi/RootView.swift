import DaiuchiCore
import SwiftUI

/// 対局中の画面（spec 12章）。黒い画面に「動作中」と状態だけを出す。手牌の情報は出さない（UR-101・102）。
/// - 音量ボタン：撮影（予備モード）
/// - 画面を2回たたく：直前の指示をもう一度（UR-703）
/// - 右上の歯車：設定・局の操作
/// - 左上を3秒長押し：デバッグ（本人確認つき）
struct RootView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var announcer: Announcer
    @State private var showSettings = false
    @State private var showDebug = false
    @State private var flashOpacity = 0.0
    @State private var zoomBase: Double?
    /// 牌を探す領域の枠を、その場で動かしているか
    @State private var editingRegion = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // 撮影の目安：カメラの映像をモザイクで出す（牌の絵柄は読めない粗さ。オーナーの判断 2026-12-04）
            if app.settings.mosaicPreview, let img = app.preview {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fill)
                    .ignoresSafeArea()
                    .opacity(0.6)
                    .allowsHitTesting(false)
            }
            CaptureEventView(enabled: !showSettings && !showDebug && !editingRegion) { app.shutter() }
                .ignoresSafeArea()
            // テンキーのキーを受け取る（見えない。design/keypad-input.md 5.1節）
            KeypadCaptureView(enabled: !showSettings && !showDebug) { app.keyPressed($0) }
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            HStack(spacing: 0) {
                if app.state.riichi.isRiichi && app.state.phase == .waitingTsumo {
                    RonPalette { app.opponentDiscard($0) }
                        .frame(maxWidth: 520)
                        .padding(.leading, 24)
                }
                Spacer(minLength: 0)
                StatusPanel()
                    .frame(maxWidth: .infinity)
            }

            // 自動モードで牌を探す領域の枠（常に出す。鍵のボタンで動かせる）
            if app.settings.autoMode {
                RegionOverlay(editing: editingRegion)
                    .ignoresSafeArea()
            }

            // デバッグ表示：読み取った牌を常に出す（デバッグ画面で入れたときだけ）
            if app.debugLive {
                DebugLiveOverlay().ignoresSafeArea()
            }

            // テンキーの入力の状態（下の真ん中）
            VStack {
                Spacer()
                KeypadStatusBar(keyboard: app.keyboard)
                    .padding(.bottom, 10)
            }
            .allowsHitTesting(false)

            // 画面の点滅（spec 9.3）
            if let f = announcer.flash {
                f.color.opacity(flashOpacity).ignoresSafeArea().allowsHitTesting(false)
                    .onChange(of: f.id, initial: true) { _, _ in blink(times: f.count) }
            }

            VStack {
                HStack {
                    // 左上：3秒長押しでデバッグ
                    Color.clear.frame(width: 90, height: 90).contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 3) {
                            Task {
                                if await PrivacyGate.authenticate() { showDebug = true }
                            }
                        }
                    Spacer()
                    if app.settings.autoMode {
                        Button { editingRegion.toggle() } label: {
                            Label(editingRegion ? "完了" : "枠", systemImage: editingRegion ? "checkmark.circle.fill" : "viewfinder")
                                .font(.title3.bold())
                                .foregroundStyle(editingRegion ? .black : .green)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(editingRegion ? Color.green : Color.black.opacity(0.5), in: Capsule())
                        }
                        .accessibilityLabel(editingRegion ? "枠を決める" : "牌を探す領域を動かす")
                    }
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill").font(.title2).foregroundStyle(.gray)
                            .padding(18)
                    }
                    .accessibilityLabel("設定")
                }
                Spacer()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.repeatLast() }
        // 2本指でつまむ・広げるとズーム
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { g in
                    let base = zoomBase ?? app.zoom
                    zoomBase = base
                    app.setZoom(base * g.magnification, commit: false)
                }
                .onEnded { g in
                    app.setZoom((zoomBase ?? app.zoom) * g.magnification, commit: true)
                    zoomBase = nil
                }
        )
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(app) }
        .fullScreenCover(isPresented: $showDebug) { DebugView().environmentObject(app) }
    }

    private func blink(times: Int) {
        Task { @MainActor in
            for _ in 0..<max(1, times) {
                withAnimation(.easeOut(duration: 0.12)) { flashOpacity = 0.85 }
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeIn(duration: 0.12)) { flashOpacity = 0 }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}

/// 状態の表示（手牌の情報は出さない）
private struct StatusPanel: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Text("代打ちくん").font(.title3.bold()).foregroundStyle(.gray)
            if app.busy {
                ProgressView().tint(.white).scaleEffect(1.6)
                Text("読み取り中…").font(.title2).foregroundStyle(.white)
            } else {
                Text(mainText).font(.largeTitle.bold()).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }
            Text(subText).font(.title3).foregroundStyle(.gray).multilineTextAlignment(.center)
            if let e = app.cameraError ?? app.modelError {
                Text(e).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Text("\(app.settings.autoMode ? "自動モード" : "予備モード")　\(app.settings.playMode == .smart ? "スマート" : "牌効率")　ズーム ×\(String(format: "%.1f", app.zoom))　\(AppVersion.display)").font(.caption.monospaced()).foregroundStyle(.gray.opacity(0.6))
        }
        .padding()
        // モザイクの上でも文字が読めるように
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .padding()
    }

    private var mainText: String {
        if !app.hasRecognizer { return app.modelLoading ? "準備しています" : "認識モデルがありません" }
        let auto = app.settings.autoMode
        switch app.state.phase {
        case .haipai: return auto ? "配牌を待っています" : "配牌を撮影"
        case .waitingTsumo:
            if app.state.riichi.isRiichi { return "リーチ中" }
            return auto ? "ツモを待っています" : "動作中"
        case .waitingDiscard: return "打牌を待っています"
        case .finished: return "局の終わり"
        }
    }

    private var subText: String {
        if !app.hasRecognizer && app.modelLoading { return "牌を読む準備をしています。入れた直後は少し時間がかかります" }
        if !app.hasRecognizer { return "右上の歯車 → 認識モデル から読み込んでください" }
        if app.settings.autoMode {
            switch app.state.phase {
            case .haipai: return "配牌を立てて並べてください。並べ終わると自動で読みます"
            case .waitingTsumo: return "ツモ牌を手牌の下家側の端に置いてください"
            case .waitingDiscard: return "指示された牌を捨ててください\n音量ボタンか2回たたくと指示をもう一度"
            case .finished: return "手牌を片付けると、次の局を待ちます"
            }
        }
        switch app.state.phase {
        case .haipai:
            let n = app.state.haipaiBuffer.count
            return "上家側から \(app.state.expectedCaptureCount) 枚を大きく写して音量ボタン（\(n)/13）"
        case .waitingTsumo, .waitingDiscard:
            return "ツモ牌を1枚大きく写して音量ボタン\n2回たたくと指示をもう一度"
        case .finished:
            return "歯車 → 新しい局を始める"
        }
    }
}

/// リーチ中のロンの判定：他家の捨て牌をたたく（spec 8.5）。手牌の情報は出さない。
struct RonPalette: View {
    var onTap: (TileKind) -> Void
    @State private var message = ""

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 9)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("リーチ中：他家の捨て牌をタップ").font(.headline).foregroundStyle(.white)
            Text("実際に捨てられた牌だけを押してください").font(.caption).foregroundStyle(.gray)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(TileKind.all, id: \.index) { k in
                    Button {
                        onTap(k)
                    } label: {
                        TileFace(tile: Tile(k))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// 牌の表示（ロンの一覧とデバッグ用）
struct TileFace: View {
    var tile: Tile
    var compact = false

    var body: some View {
        let name = Phrase.displayName(tile)
        let k = tile.kind
        VStack(spacing: 0) {
            if let n = k.number {
                Text(["一", "二", "三", "四", "五", "六", "七", "八", "九"][n - 1])
                Text(["萬", "筒", "索"][k.index / 9]).font(.system(size: compact ? 9 : 12))
            } else {
                Text(k == .white ? "□" : name)
            }
        }
        .font(.system(size: compact ? 14 : 20, weight: .black, design: .serif))
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: compact ? 34 : 50)
        .background(Color(red: 0.98, green: 0.97, blue: 0.94), in: RoundedRectangle(cornerRadius: 5))
        .overlay(tile.isRed ? RoundedRectangle(cornerRadius: 5).stroke(.red, lineWidth: 2) : nil)
        .accessibilityLabel(name)
    }

    private var color: Color {
        let k = tile.kind
        switch k.suit {
        case .man: return Color(red: 0.7, green: 0.07, blue: 0.12)
        case .pin: return Color(red: 0.11, green: 0.31, blue: 0.64)
        case .sou: return Color(red: 0.07, green: 0.46, blue: 0.25)
        case .honor:
            if k == .green { return Color(red: 0.07, green: 0.46, blue: 0.25) }
            if k == .red { return .red }
            return .black
        }
    }
}

/// 版・ビルド番号・コミットの表示（design/build-ci.md 6章）
enum AppVersion {
    static var display: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let v = info["CFBundleShortVersionString"] as? String ?? "?"
        let b = info["CFBundleVersion"] as? String ?? "?"
        let c = (info["DaiuchiCommit"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "local"
        return "v\(v) (\(b)) \(c)"
    }
}
