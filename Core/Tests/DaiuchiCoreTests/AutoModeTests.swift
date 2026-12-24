// 自動モード：手牌トラッカーと出来事の判定（spec 6.2・6.3節）
import Testing
@testable import DaiuchiCore

private func hand(_ s: String) -> [Tile] { TileNotation.parseHand(s)! }
private func t(_ s: String) -> Tile { TileNotation.parseTile(s)! }

private func obs(_ time: Double, _ tiles: [Tile], hand: Bool = false, classified: Bool = true) -> FrameObservation {
    let n = Double(max(1, tiles.count))
    return FrameObservation(
        time: time, handPresent: hand,
        tiles: tiles.enumerated().map { ObservedTile(x: (Double($0.offset) + 0.5) / n, tile: classified ? $0.element : nil) },
        classified: classified)
}

@Suite("手牌トラッカー")
struct HandTrackerTests {
    var config: TrackerConfig {
        var c = TrackerConfig()
        c.voteFrames = 3
        return c
    }

    @Test("手が映っているあいだは確定させず、落ち着いてから多数決で確定させる")
    func stabilizes() {
        var tr = HandTracker(config: config)
        let h = hand("123m456p789s1122z")
        #expect(tr.feed(obs(0.0, h, hand: true)) == nil)
        #expect(tr.feed(obs(0.2, h, hand: true)) == nil)
        #expect(tr.feed(obs(0.4, h)) == nil)     // 手が消えた（静止は最後に手が映った 0.2秒から数える）
        #expect(tr.feed(obs(0.7, h)) == nil)     // 0.5秒：まだ
        #expect(!tr.shouldClassify(time: 0.75, handPresent: false, positions: obs(0.75, h).tiles.map(\.x)))
        #expect(tr.shouldClassify(time: 1.1, handPresent: false, positions: obs(1.1, h).tiles.map(\.x)))
        #expect(tr.feed(obs(1.1, h)) == nil)     // 票1
        #expect(tr.feed(obs(1.3, h)) == nil)     // 票2
        #expect(tr.feed(obs(1.5, h)) == .stable(h))
    }

    @Test("票が割れたら確定させない")
    func splitVote() {
        var tr = HandTracker(config: config)
        let a = hand("123m"), b = hand("124m"), c = hand("125m")
        _ = tr.feed(obs(0, a))
        #expect(tr.feed(obs(1.0, a)) == nil)
        #expect(tr.feed(obs(1.2, b)) == nil)
        #expect(tr.feed(obs(1.4, c)) == nil)     // 3枚目が a・b・c で割れる
    }

    @Test("動いたらやり直す")
    func resetsOnMove() {
        var tr = HandTracker(config: config)
        let h = hand("123m")
        _ = tr.feed(obs(0, h))
        _ = tr.feed(obs(1.0, h))
        _ = tr.feed(obs(1.2, h))
        var moved = obs(1.3, h)
        moved.tiles[0].x += 0.3                  // 牌の間隔（約0.33）の 0.35 倍を超えて動いた
        #expect(tr.feed(moved) == nil)
        #expect(tr.feed(obs(1.4, h)) == nil)     // 位置が戻った → また静止の数え直し
        #expect(tr.feed(obs(1.6, h)) == nil)     // 0.2秒：まだ
    }

    @Test("牌がない状態が3秒続いたら空を知らせる（1回だけ）")
    func empty() {
        var tr = HandTracker(config: config)
        _ = tr.feed(obs(0, hand("123m")))
        #expect(tr.feed(obs(1, [])) == nil)      // 1コマ目の変化は様子見
        #expect(tr.feed(obs(1.2, [])) == nil)    // 2コマ続いた → ここから数える
        #expect(tr.feed(obs(3.5, [])) == nil)
        #expect(tr.feed(obs(4.3, [])) == .stable([]))
        #expect(tr.feed(obs(5.0, [])) == nil)
    }
}

@Suite("手牌トラッカー：揺れに強い")
struct HandTrackerShakeTests {
    var config: TrackerConfig {
        var c = TrackerConfig()
        c.voteFrames = 3
        return c
    }

    @Test("手牌全体が一緒にずれても（カメラの揺れ）、牌の小さな揺れがあっても確定する")
    func shake() {
        var tr = HandTracker(config: config)
        let h = hand("123m456p789s1122z")
        _ = tr.feed(obs(0, h))
        var a = obs(0.7, h)
        for i in a.tiles.indices { a.tiles[i].x += 0.01 }            // 全体が少しずれる
        #expect(tr.feed(a) == nil)
        var b = obs(0.9, h)
        b.tiles[3].x += 0.015                                       // 1枚だけ少し揺れる（間隔 0.077 の 0.35 倍未満）
        #expect(tr.feed(b) == nil)
        #expect(tr.feed(obs(1.1, h)) == .stable(h))
    }

    @Test("1コマだけ牌を見落としても、読み直しにならない")
    func flicker() {
        var tr = HandTracker(config: config)
        let h = hand("123m456p789s1122z")
        _ = tr.feed(obs(0, h))
        #expect(tr.feed(obs(0.7, h)) == nil)
        #expect(tr.feed(obs(0.8, Array(h.dropLast()), classified: false)) == nil)   // 1枚見落とした
        #expect(tr.feed(obs(0.9, h)) == nil)
        #expect(tr.feed(obs(1.0, h)) == .stable(h))
    }
}

@Suite("自動モードの出来事の判定")
struct AutoReducerTests {
    let engine = Engine()
    let base = hand("123m456m111z456p9s")   // 9s 単騎

    private func ready() -> GameState {
        var s = GameState()
        _ = GameReducer.reduce(&s, .autoStable(base), engine: engine)
        return s
    }

    @Test("配牌13枚を確認する")
    func haipai() {
        var s = GameState()
        #expect(GameReducer.reduce(&s, .autoStable(hand("123m456m")), engine: engine).isEmpty)  // 並べている途中
        #expect(GameReducer.reduce(&s, .autoStable(base), engine: engine) == [.announce(.haipaiRecorded)])
        #expect(s.phase == .waitingTsumo)
    }

    @Test("ツモ → 指示 → 指示どおりの打牌")
    func tsumoAndDiscard() {
        var s = ready()
        let fx = GameReducer.reduce(&s, .autoStable(base + [t("1z")]), engine: engine)
        #expect(fx == [.announce(.discard(position: .tsumogiri, tile: t("1z"), riichi: true))])
        #expect(s.phase == .waitingDiscard)
        #expect(GameReducer.reduce(&s, .autoStable(base), engine: engine).isEmpty)
        #expect(s.phase == .waitingTsumo)
        #expect(s.discards == [t("1z")])
        #expect(s.riichi.isRiichi)
    }

    @Test("ツモ牌が端になくても、増えた牌を見つける")
    func tsumoInMiddle() {
        var s = ready()
        var h14 = base
        h14.insert(t("1z"), at: 3)
        let fx = GameReducer.reduce(&s, .autoStable(h14), engine: engine)
        // ツモ牌は端にないので「ツモ切り」ではなく番号で言う
        guard case let .announce(.discard(position, tile, _))? = fx.first else {
            Issue.record("打牌の指示になるはず")
            return
        }
        #expect(tile.kind == t("1z").kind)
        #expect(position != .tsumogiri)
    }

    @Test("指示と違う牌が捨てられたら知らせる")
    func wrongDiscard() {
        var s = ready()
        _ = GameReducer.reduce(&s, .autoStable(base + [t("1z")]), engine: engine)
        var wrong = base + [t("1z")]
        wrong.remove(at: 12)   // 9s を捨てた
        let fx = GameReducer.reduce(&s, .autoStable(wrong), engine: engine)
        #expect(fx == [.announce(.wrongDiscard(t("9s")))])
        #expect(s.phase == .waitingTsumo)
        #expect(s.discards == [t("9s")])
    }

    @Test("並べ替えは並びだけ更新して何も言わない")
    func rearrange() {
        var s = ready()
        let shuffled = Array(base.reversed())
        #expect(GameReducer.reduce(&s, .autoStable(shuffled), engine: engine).isEmpty)
        #expect(s.hand == shuffled)
    }

    @Test("同じ読み違いが2回続いたら、読み取りで記憶を直す")
    func correction() {
        var s = ready()
        var other = base
        other[0] = t("7m")
        #expect(GameReducer.reduce(&s, .autoStable(other), engine: engine).isEmpty)
        #expect(s.hand == base)
        #expect(GameReducer.reduce(&s, .autoStable(other), engine: engine).isEmpty)
        #expect(s.hand == other)
    }

    @Test("直せない食い違いが続いたら置き直しを頼む")
    func mismatchAnnounce() {
        var s = ready()
        let weird = hand("123m456m")
        #expect(GameReducer.reduce(&s, .autoStable(weird), engine: engine).isEmpty)
        #expect(GameReducer.reduce(&s, .autoStable(weird), engine: engine) == [.announce(.retake(.handMismatch))])
    }

    @Test("牌がなくなったら局を終え、ドラ表示牌を消して次の配牌を待つ")
    func roundEnd() {
        var s = ready()
        s.round.doraIndicators = [.east]
        #expect(GameReducer.reduce(&s, .autoStable([]), engine: engine) == [.announce(.roundEnded)])
        #expect(s.phase == .haipai)
        #expect(s.hand.isEmpty)
        #expect(s.round.doraIndicators.isEmpty)
        #expect(GameReducer.reduce(&s, .autoStable([]), engine: engine).isEmpty)
    }
}
