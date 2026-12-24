import DaiuchiCore
import SwiftUI
import UniformTypeIdentifiers

/// 設定と局の操作（spec 10.2・10.3節、12章「局の合間」「設定」「モデル」）
struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var importBusy = false
    @State private var showDebug = false
    @State private var authFailed = false

    private let winds: [TileKind] = [.east, .south, .west, .north]

    var body: some View {
        NavigationStack {
            Form {
                Section("局") {
                    Picker("場風", selection: roundBinding(\.bakaze)) {
                        Text("東").tag(TileKind.east)
                        Text("南").tag(TileKind.south)
                    }
                    Picker("自風（代打ち）", selection: roundBinding(\.jikaze)) {
                        ForEach(winds, id: \.index) { w in
                            Text(Phrase.displayName(Tile(w)) + (w == .east ? "（親）" : "")).tag(w)
                        }
                    }
                    Picker("ドラ表示牌", selection: doraBinding) {
                        Text("なし").tag(-1)
                        ForEach(TileKind.all, id: \.index) { k in
                            Text(Phrase.displayName(Tile(k))).tag(k.index)
                        }
                    }
                    Button("新しい局を始める") {
                        app.newRound()
                        dismiss()
                    }
                    .bold()
                }

                Section("操作") {
                    Button("直前の指示をもう一度") { app.repeatLast() }
                    Button("一手戻す") { app.undo() }
                    Button("音声テスト") { app.announcer.speak("代打ちくんです。よろしくお願いします") }
                }

                Section {
                    Picker("モード", selection: $app.settings.autoMode) {
                        Text("自動（カメラが常に見る）").tag(true)
                        Text("予備（音量ボタンで撮る）").tag(false)
                    }
                    if app.settings.autoMode {
                        NavigationLink("手牌の領域を決める") { RegionSetupView() }
                    }
                } header: {
                    Text("モード")
                } footer: {
                    Text(app.settings.autoMode
                         ? "iPhone を代打ちの席の後ろに固定し、手牌の表が見えるようにします。手牌の領域は、牌を並べる前に決めてください。対局画面の「枠」ボタンでも、その場で動かせます。"
                         : "iPhone を手に持ち、牌に近づけて音量ボタンで撮ります。")
                }

                Section {
                    Picker("判断", selection: $app.settings.playMode) {
                        Text("牌効率").tag(PlayMode.efficiency)
                        Text("スマート").tag(PlayMode.smart)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("判断のモード")
                } footer: {
                    Text(app.settings.playMode == .smart
                         ? (BundledBrain.shared?.summary
                            ?? "テンキーで入れた河・鳴き・リーチ・ドラ・風・点数を使います。リーチの人がいて手が遠いときは、安全な牌を切って降ります。")
                         : "手牌の牌効率だけで選びます（河・ドラ・風は見ません）。テンキーで入れた捨て牌は、リーチ中のロンの判定に使います。")
                }

                Section {
                    Toggle("テンキーで場の情報を入れる", isOn: $app.settings.keypadEnabled)
                    if app.settings.keypadEnabled {
                        Picker("入力の知らせ方", selection: $app.settings.keypadReadback) {
                            ForEach(KeypadReadback.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        NavigationLink("キーを登録する") { KeyRegistrationView() }
                        LabeledContent("つながり", value: app.keyboard.connected ? "つながっています" : "つながっていません")
                    }
                } header: {
                    Text("テンキー")
                } footer: {
                    Text("牌は「数字 → 種類」で入れます（/ 萬子、* 筒子、- 索子、+ 字牌。0 は赤五）。Tab でモードを切り替え、BS で取り消し、Enter で読み返し、= で直前の指示をもう一度。")
                }

                Section("設定") {
                    VStack(alignment: .leading) {
                        Text("カメラのズーム ×\(app.settings.zoom, specifier: "%.1f")（対局画面を2本指でつまんでも変えられます）")
                        Slider(value: zoomBinding, in: 1...CaptureService.maxZoom, step: 0.1)
                    }
                    Toggle("テンパイしたら即リーチ", isOn: $app.settings.autoRiichi)
                    Toggle("背面ライトで合図", isOn: $app.settings.torchSignal)
                    Toggle("撮影の目安にカメラをモザイクで表示", isOn: $app.settings.mosaicPreview)
                    if app.settings.mosaicPreview {
                        VStack(alignment: .leading) {
                            Text("モザイクの細かさ：横 \(app.settings.mosaicColumns) マス")
                            Slider(value: mosaicBinding, in: 16...96, step: 8)
                            Text("細かくしすぎると、同卓者に牌の絵柄が見えることがあります。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("読み上げの速さ \(app.settings.speechRate, specifier: "%.2f") 倍")
                        Slider(value: $app.settings.speechRate, in: 0.5...1.3, step: 0.05)
                    }
                }

                Section {
                    if app.models.isEmpty {
                        Text("読み込まれたモデルはありません").foregroundStyle(.secondary)
                    }
                    ForEach(app.models) { m in
                        Button {
                            app.selectModel(m)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text((m.isBundled ? "同梱：" : "") + m.manifest.name)
                                    Text("パターン \(m.manifest.pattern)・\(m.manifest.obtained)・\(m.id)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if app.activeModel?.id == m.id { Image(systemName: "checkmark") }
                            }
                        }
                        .swipeActions {
                            if !m.isBundled {
                                Button("削除", role: .destructive) { app.deleteModel(m) }
                            }
                        }
                    }
                    Button(importBusy ? "読み込み中…" : "モデルを読み込む（フォルダを選ぶ）") { importing = true }
                        .disabled(importBusy)
                    if let e = app.modelError { Text(e).foregroundStyle(.red).font(.callout) }
                } header: {
                    Text("認識モデル")
                } footer: {
                    Text("「同梱」のモデルは、はじめから入っています。別のモデルを使うときは、「ファイル」アプリで zip をタップして展開し、できたフォルダを選んでください。")
                }

                Section {
                    Button("デバッグ画面を開く") {
                        Task {
                            if await PrivacyGate.authenticate() { showDebug = true } else { authFailed = true }
                        }
                    }
                    if authFailed { Text("本人確認ができませんでした").foregroundStyle(.red).font(.callout) }
                } header: {
                    Text("デバッグ")
                } footer: {
                    Text("手牌・判断の根拠・認識の結果が見えます。同卓者に見せないでください。対局画面の左上を3秒長押ししても開けます。")
                }

                Section("情報") {
                    LabeledContent("版", value: AppVersion.display)
                    NavigationLink("クレジット（使っているデータの出典）") { CreditsView() }
                }
            }
            .navigationTitle("設定")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
            }
            .fullScreenCover(isPresented: $showDebug) { DebugView().environmentObject(app) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
                guard case let .success(url) = result else { return }
                importBusy = true
                Task {
                    await app.importModel(from: url)
                    importBusy = false
                }
            }
        }
    }

    private func roundBinding(_ kp: WritableKeyPath<RoundSettings, TileKind>) -> Binding<TileKind> {
        Binding(
            get: { app.state.round[keyPath: kp] },
            set: { v in
                var r = app.state.round
                r[keyPath: kp] = v
                app.updateRound(r)
            })
    }

    private var zoomBinding: Binding<Double> {
        Binding(get: { app.settings.zoom }, set: { app.setZoom($0, commit: true) })
    }

    private var mosaicBinding: Binding<Double> {
        Binding(get: { Double(app.settings.mosaicColumns) },
                set: { app.settings.mosaicColumns = Int($0) })
    }

    private var doraBinding: Binding<Int> {
        Binding(
            get: { app.state.round.doraIndicators.first?.index ?? -1 },
            set: { v in
                var r = app.state.round
                r.doraIndicators = TileKind(index: v).map { [$0] } ?? []
                r.doraIndicatorRed = 0
                app.updateRound(r)
            })
    }
}
