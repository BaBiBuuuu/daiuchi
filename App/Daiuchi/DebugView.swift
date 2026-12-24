import CoreImage
import DaiuchiCore
import SwiftUI

/// デバッグ画面（spec 11.1、UR-801・802）。本人確認のあとだけ開く。手牌・判断・認識の結果を出す。
struct DebugView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var handText = ""
    @State private var handError = false
    @State private var saveMessage = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("対局画面に、読み取った牌を常に出す", isOn: $app.debugLive)
                        .accessibilityIdentifier("debugLiveToggle")
                } header: {
                    Text("デバッグ表示")
                } footer: {
                    Text("自動モードで、手牌の領域の牌を毎回読み、枠と牌の名前を対局画面に重ねます。手牌が見えるので、同卓者に見せないでください。アプリを起動し直すと切れます。")
                }
                stateSection
                publicSection
                decisionSection
                if app.settings.autoMode { autoSection }
                recognitionSection
                editSection
                Section("出来事（新しい順）") {
                    ForEach(Array(app.eventLog.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
            .navigationTitle("デバッグ")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
            }
            .onAppear { handText = TileNotation.format(app.state.hand) }
        }
    }

    // MARK: - 状態

    private var stateSection: some View {
        Section("記録している手牌（上家側 → 下家側）") {
            TileRow(tiles: app.state.hand)
            if !app.state.haipaiBuffer.isEmpty {
                Text("配牌の入力中：").font(.caption)
                TileRow(tiles: app.state.haipaiBuffer)
            }
            let c = TileCounts(app.state.hand)
            if app.state.hand.count == 13 {
                let s = Shanten.of(c)
                Text(s == 0 ? "テンパイ　待ち：" + Waits.of(app.state.hand).map { Phrase.displayName(Tile($0)) }.joined(separator: "・")
                     : "\(s)向聴")
            }
            Text("段階：\(app.state.phase.rawValue)　リーチ：\(app.state.riichi.isRiichi ? "あり" : "なし")\(app.state.riichi.passedWinningTile ? "（見逃しフリテン）" : "")")
                .font(.caption)
            Text("捨て牌：" + app.state.discards.map(Phrase.displayName).joined(separator: " ")).font(.caption)
            Text("場風 \(Phrase.displayName(Tile(app.state.round.bakaze)))　自風 \(Phrase.displayName(Tile(app.state.round.jikaze)))　ドラ表示 \(app.state.round.doraIndicators.map { Phrase.displayName(Tile($0)) }.joined())")
                .font(.caption)
        }
    }

    // MARK: - 場の情報（テンキー）

    private var publicSection: some View {
        Section("場の情報（テンキー・\(app.settings.playMode == .smart ? "スマート" : "牌効率")モード）") {
            let t = app.state.publicTable
            ForEach(Seat.allCases, id: \.rawValue) { seat in
                let o = t[seat]
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(seat.name)\(o.isRiichi ? "　リーチ" : "")\(o.callCount > 0 ? "　鳴き\(o.callCount)回" : "")")
                        .font(.caption.bold())
                    Text(Self.riverText(o)).font(.caption)
                    if !o.exposed.isEmpty {
                        Text("さらした牌：" + o.exposed.map(Phrase.displayName).joined(separator: " ")).font(.caption)
                    }
                }
            }
            Text(Self.tableText(t)).font(.caption)
        }
    }

    private static func riverText(_ o: OpponentState) -> String {
        var parts: [String] = []
        for (i, tile) in o.discards.enumerated() {
            var p = Phrase.displayName(tile)
            if o.calledIndices.contains(i) { p = "(" + p + ")" }
            if o.riichiIndex == i { p += "↺" }
            parts.append(p)
        }
        return "河：" + parts.joined(separator: " ")
    }

    private static func tableText(_ t: PublicTable) -> String {
        var scores: [String] = []
        for (i, v) in t.scores.enumerated() {
            scores.append(KeypadPhrase.playerName(i) + " " + (v.map { String($0) } ?? "-"))
        }
        return "次に捨てる見込み：" + (t.nextSeat?.name ?? "自分") + "　点数：" + scores.joined(separator: "・")
    }

    // MARK: - 判断

    @ViewBuilder
    private var decisionSection: some View {
        if let d = app.state.lastDecision {
            Section("直前の判断（ツモ後14枚）") {
                TileRow(tiles: d.hand14, highlight: d.tsumoIndex)
                switch d.decision {
                case .tsumoWin:
                    Text("ツモ和了")
                case let .tsumogiriInRiichi(index, tile):
                    Text("リーチ中のツモ切り：\(index + 1)枚目 \(Phrase.displayName(tile))")
                case let .discard(choice, riichi):
                    Text("切る：\(Phrase.displayName(choice.candidate.tile))（\(Phrase.positionText(HandPosition.of(index: choice.index, count: 14, tsumoIndex: d.tsumoIndex))))\(riichi ? "　リーチ" : "")")
                        .bold()
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow {
                            Text("打牌"); Text("切った後"); Text("受入"); Text("価値")
                        }
                        .font(.caption.bold())
                        ForEach(sorted(choice.candidates), id: \.tile) { c in
                            GridRow {
                                Text(Phrase.displayName(c.tile))
                                Text(c.shantenAfter == 0 ? "テンパイ" : "\(c.shantenAfter)向聴")
                                Text("\(c.ukeire)枚")
                                Text(String(format: "%.1f", c.value))
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(c.tile == choice.candidate.tile ? Color.orange : Color.primary)
                        }
                    }
                }
            }
        }
    }

    private func sorted(_ cs: [DiscardCandidate]) -> [DiscardCandidate] {
        cs.sorted {
            ($0.shantenAfter, -$0.ukeire, $0.value) < ($1.shantenAfter, -$1.ukeire, $1.value)
        }
    }

    // MARK: - 認識

    private var recognitionSection: some View {
        Section("直前の撮影の認識（\(String(format: "%.0f", app.lastTotalMs)) ms）") {
            if let img = app.lastImage, let f = app.lastFrames.last {
                RecognitionOverlay(image: img, frame: f)
                    .frame(height: 220)
            }
            ForEach(Array(app.lastFrames.enumerated()), id: \.offset) { i, f in
                VStack(alignment: .leading, spacing: 2) {
                    Text("コマ\(i + 1)：\(f.tiles.count)枚　検出 \(Int(f.detectMs))ms　分類 \(Int(f.classifyMs))ms")
                        .font(.caption.bold())
                    Text(f.tiles.map { "\($0.label)(\(Int($0.labelScore * 100)))" }.joined(separator: " "))
                        .font(.caption.monospaced())
                    if !f.rawInfo.isEmpty {
                        Text(f.rawInfo).font(.caption2.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            Button(app.busy ? "認識中…" : "いまのコマで認識テスト（局は進めない）") { app.testRecognition() }
                .disabled(app.busy)
            Button("直前のコマと結果を保存（「ファイル」アプリの 代打ちくん/Captures）") {
                saveMessage = app.saveLastCapture()
            }
            .disabled(app.lastImage == nil)
            if !saveMessage.isEmpty { Text(saveMessage).font(.caption) }
            Text(app.settings.autoMode ? "自動モード：手牌の領域を切り出して読みます" : "予備モード：コマ全体を読みます")
                .font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading) {
                Text("検出の自信度の下限 \(app.settings.detThreshold, specifier: "%.2f")")
                Slider(value: $app.settings.detThreshold, in: 0.1...0.8, step: 0.05)
            }
            Text("モデル：\(app.activeModel?.title ?? "なし")").font(.caption)
        }
    }

    // MARK: - 自動モード

    private var autoSection: some View {
        let st = app.autoStatus
        return Section("自動モードの解析") {
            Text("手：\(st.handPresent ? "あり" : "なし")　牌：\(st.tileCount)枚　\(st.tracker)")
                .font(.caption.monospaced())
            Text("検出 \(Int(st.detectMs))ms　手 \(Int(st.handMs))ms　分類 \(Int(st.classifyMs))ms　間隔 \(String(format: "%.2f", st.interval))秒　温度 \(st.thermal)")
                .font(.caption.monospaced())
            if !st.rawInfo.isEmpty {
                Text(st.rawInfo).font(.caption2.monospaced()).foregroundStyle(.secondary)
            }
            if !st.lastLabels.isEmpty {
                Text("直前の分類：\(st.lastLabels)").font(.caption.monospaced())
            }
            if let p = app.state.pendingDiscard {
                Text("指示した打牌：\(Phrase.displayName(p.tile))（\(p.index + 1)枚目）").font(.caption)
            }
        }
    }

    // MARK: - 手修正

    private var editSection: some View {
        Section {
            TextField("例：123m456p789s1122z", text: $handText)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("この並びで上書き（14枚なら最後をツモとして判断）") {
                handError = !app.replaceHand(handText)
            }
            if handError { Text("13枚か14枚の表記にしてください").foregroundStyle(.red) }
        } header: {
            Text("手牌を手で直す（上家側から順に。0は赤五）")
        }
    }
}

/// 牌の並びの表示
struct TileRow: View {
    var tiles: [Tile]
    var highlight: Int? = nil

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { i, t in
                TileFace(tile: t, compact: true)
                    .frame(width: 30)
                    .overlay(i == highlight ? RoundedRectangle(cornerRadius: 5).stroke(.orange, lineWidth: 3) : nil)
            }
        }
    }
}

/// 撮影したコマに、検出した枠と読んだ牌を重ねる
struct RecognitionOverlay: View {
    var image: CIImage
    var frame: FrameRecognition
    private static let ctx = CIContext()

    var body: some View {
        GeometryReader { geo in
            if let cg = Self.ctx.createCGImage(image, from: image.extent) {
                let size = frame.imageSize
                let scale = min(geo.size.width / size.width, geo.size.height / size.height)
                ZStack(alignment: .topLeading) {
                    Image(decorative: cg, scale: 1)
                        .resizable()
                        .frame(width: size.width * scale, height: size.height * scale)
                    ForEach(Array(frame.tiles.enumerated()), id: \.offset) { _, t in
                        Rectangle()
                            .stroke(t.tile == nil ? Color.red : Color.green, lineWidth: 2)
                            .frame(width: t.box.width * scale, height: t.box.height * scale)
                            .offset(x: t.box.minX * scale, y: t.box.minY * scale)
                        Text(t.label)
                            .font(.caption2.bold())
                            .foregroundStyle(.black)
                            .padding(2)
                            .background(.yellow)
                            .offset(x: t.box.minX * scale, y: max(0, t.box.minY * scale - 16))
                    }
                }
            }
        }
    }
}
