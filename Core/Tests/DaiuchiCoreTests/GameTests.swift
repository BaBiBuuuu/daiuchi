// 局の進行（予備モード）と指示の文の試験
import Testing
@testable import DaiuchiCore

private func hand(_ s: String) -> [Tile] { TileNotation.parseHand(s)! }
private func t(_ s: String) -> Tile { TileNotation.parseTile(s)! }

@Suite("予備モードの局の進行")
struct GameReducerTests {
    let engine = Engine()

    @Test("配牌を3・3・3・4枚で記録する")
    func haipai() {
        var s = GameState()
        var fx = GameReducer.reduce(&s, .fallbackCapture(hand("123m")), engine: engine)
        #expect(fx == [.announce(.haipaiProgress(remaining: 10, next: 3))])
        _ = GameReducer.reduce(&s, .fallbackCapture(hand("456p")), engine: engine)
        fx = GameReducer.reduce(&s, .fallbackCapture(hand("789s")), engine: engine)
        #expect(fx == [.announce(.haipaiProgress(remaining: 4, next: 4))])
        fx = GameReducer.reduce(&s, .fallbackCapture(hand("1122z")), engine: engine)
        #expect(fx == [.announce(.haipaiRecorded)])
        #expect(s.phase == .waitingTsumo)
        #expect(s.hand == hand("123m456p789s1122z"))
    }

    @Test("枚数が違えば撮り直し")
    func wrongCount() {
        var s = GameState()
        let fx = GameReducer.reduce(&s, .fallbackCapture(hand("12m")), engine: engine)
        #expect(fx == [.announce(.retake(.wrongCount(expected: 3, seen: 2)))])
        #expect(s.haipaiBuffer.isEmpty)
    }

    @Test("ツモで打牌を指示し、ツモ切りと言う")
    func tsumoAndDiscard() {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(hand("123m456m111z456p9s")), engine: engine)
        // 9s 単騎テンパイに4枚目の東をツモ → ツモ切りで 9s 待ちを残し、リーチ
        let fx = GameReducer.reduce(&s, .fallbackCapture([t("1z")]), engine: engine)
        #expect(fx == [.announce(.discard(position: .tsumogiri, tile: t("1z"), riichi: true))])
        #expect(s.riichi.isRiichi)
        #expect(s.discards == [t("1z")])
        #expect(s.hand.count == 13)
    }

    @Test("リーチ中のロンと見逃し")
    func ronFlow() {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(hand("123m456m111z456p9s")), engine: engine)
        _ = GameReducer.reduce(&s, .fallbackCapture([t("1z")]), engine: engine)  // リーチ
        #expect(GameReducer.reduce(&s, .opponentDiscard(t("8s").kind), engine: engine) == [.announce(.ronPass)])
        #expect(GameReducer.reduce(&s, .opponentDiscard(t("9s").kind), engine: engine) == [.announce(.ron)])
        #expect(s.phase == .finished)
    }

    @Test("ツモ和了")
    func tsumoWin() {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(hand("123m456p789s1112z")), engine: engine)
        let fx = GameReducer.reduce(&s, .fallbackCapture([t("2z")]), engine: engine)
        #expect(fx == [.announce(.tsumo)])
        #expect(s.phase == .finished)
    }
}

@Suite("指示の文")
struct PhraseTests {
    @Test("近い側から数える")
    func position() {
        #expect(HandPosition.of(index: 0, count: 14, tsumoIndex: 13) == .fromKamicha(1))
        #expect(HandPosition.of(index: 10, count: 14, tsumoIndex: 13) == .fromShimocha(4))
        #expect(HandPosition.of(index: 13, count: 14, tsumoIndex: 13) == .tsumogiri)
        #expect(HandPosition.of(index: 13, count: 14, tsumoIndex: nil) == .fromShimocha(1))
        #expect(HandPosition.of(index: 6, count: 14, tsumoIndex: 13) == .fromKamicha(7))
        #expect(HandPosition.of(index: 7, count: 14, tsumoIndex: 13) == .fromShimocha(7))
    }

    @Test func sentences() {
        #expect(Phrase.spoken(.discard(position: .fromShimocha(4), tile: t("3z"), riichi: false))
                == "下家側から、よんまいめ、シャー切り")
        #expect(Phrase.spoken(.discard(position: .tsumogiri, tile: t("5p"), riichi: false)) == "ツモ切り、ウーピン")
        #expect(Phrase.spoken(.discard(position: .fromKamicha(2), tile: t("1s"), riichi: true))
                == "リーチ。上家側から、にまいめ、イーソーを横に。リーチ棒を出してください")
        #expect(Phrase.reading(t("0p")) == "アカウーピン")
        #expect(Phrase.spoken(.ronPass) == nil)
    }
}
