// 手で書く試験（design/core-engine.md 8.3節）
import Testing
@testable import DaiuchiCore

private func hand(_ s: String) -> [Tile] { TileNotation.parseHand(s)! }
private func t(_ s: String) -> Tile { TileNotation.parseTile(s)! }
private func k(_ s: String) -> TileKind { t(s).kind }
private func sh(_ s: String) -> Int { Shanten.of(TileCounts(hand(s))) }

@Suite("牌の表記")
struct NotationTests {
    @Test func roundTrip() {
        let h = hand("123m406p789s1177z")
        #expect(h.count == 13)
        #expect(h[4] == Tile(k("5p"), red: true))
        #expect(TileNotation.format(h) == "123m406p789s1177z")
    }

    @Test func rejectsInvalid() {
        #expect(TileNotation.parseHand("123x") == nil)
        #expect(TileNotation.parseHand("8z") == nil)
        #expect(TileNotation.parseHand("0z") == nil)
        #expect(TileNotation.parseHand("12") == nil)
    }

    @Test("ドラ表示牌の次の牌")
    func doraNext() {
        #expect(k("9m").doraNext == k("1m"))
        #expect(k("3p").doraNext == k("4p"))
        #expect(k("9s").doraNext == k("1s"))
        #expect(k("3z").doraNext == k("4z"))
        #expect(k("4z").doraNext == k("1z"))
        #expect(k("5z").doraNext == k("6z"))
        #expect(k("7z").doraNext == k("5z"))
    }
}

@Suite("向聴数")
struct ShantenTests {
    @Test func agari() {
        #expect(sh("123m456p789s11122z") == -1)       // 通常形
        #expect(sh("1122m3344p5566s77z") == -1)       // 七対子
        #expect(sh("19m19p19s12345677z") == -1)       // 国士無双
        #expect(sh("111222333m444p55s") == -1)        // 四暗刻形
    }

    @Test func tenpai() {
        #expect(sh("123m456p789s1122z") == 0)
        #expect(sh("19m19p19s1234567z") == 0)         // 国士の13面待ち
        #expect(Waits.of(hand("19m19p19s1234567z")).count == 13)
    }

    @Test("4枚使いは七対子の対子2つにならない")
    func chiitoiWithFour() {
        #expect(Shanten.chiitoi(TileCounts(hand("1111m2233p4455s66z"))) == 1)
    }
}

@Suite("打牌の選択")
struct DiscardTests {
    let policy = EfficiencyPolicy()

    @Test("赤五と普通の五があれば普通の五を切る")
    func keepsRedFive() {
        // 9s を切ると 5p 単騎（残り2枚）、5p を切ると 9s 単騎（残り3枚）→ 5p を切る。赤は残す。
        let h = hand("123m456m111z456p0p9s")
        let c = policy.choose(hand: h, tsumoIndex: 13, table: TableContext())
        #expect(c.candidate.tile == t("5p"))
        #expect(c.candidate.shantenAfter == 0)
        #expect(h[c.index] == t("5p"))
    }

    @Test("客風から切る（場風は残す）")
    func dropsGuestWind() {
        // 東（場風）と北（客風）が同じ条件 → 北を切る
        let h = hand("123m456m789p11s5s14z")
        let c = policy.choose(hand: h, tsumoIndex: nil, table: TableContext(bakaze: .east, jikaze: .south))
        #expect(c.candidate.tile == t("4z"))
    }

    @Test("ドラは残す")
    func keepsDora() {
        // 表示牌 西 → ドラ 北。北を残して東を切る
        let h = hand("123m456m789p11s5s14z")
        let table = TableContext(bakaze: .east, jikaze: .south, doraIndicators: [.west])
        let c = policy.choose(hand: h, tsumoIndex: nil, table: table)
        #expect(c.candidate.tile == t("1z"))
    }

    @Test("同じ牌が複数あれば、ツモ牌を優先し、次に下家側に近いものを切る")
    func position() {
        let h = hand("1z23m1z45m1z")
        #expect(EfficiencyPolicy.position(of: t("1z"), in: h, tsumoIndex: 6) == 6)
        #expect(EfficiencyPolicy.position(of: t("1z"), in: h, tsumoIndex: 5) == 6)
        #expect(EfficiencyPolicy.position(of: t("1z"), in: h, tsumoIndex: nil) == 6)
        #expect(EfficiencyPolicy.position(of: t("1z"), in: h, tsumoIndex: 3) == 3)  // ツモ牌が東なら、それを切る
        let h2 = hand("1z23m1z45m6m")
        #expect(EfficiencyPolicy.position(of: t("1z"), in: h2, tsumoIndex: 6) == 3)
    }

    @Test("見えている枚数を受け入れから差し引く")
    func visibleCounts() {
        // 5p を切ると 9s 単騎。9s が捨て牌に2枚あれば残り1枚 → 9s を切って 5p 単騎（残り2枚）
        let h = hand("123m456m111z456p0p9s")
        let table = TableContext(ownDiscards: [t("9s"), t("9s")])
        let c = policy.choose(hand: h, tsumoIndex: 13, table: table)
        #expect(c.candidate.tile == t("9s"))
        #expect(c.candidate.ukeire == 2)
    }
}

@Suite("ツモの番の判断")
struct TurnTests {
    let engine = Engine()

    @Test func tsumoWin() {
        let d = engine.onTsumo(hand: hand("123m456p789s11122z"), tsumoIndex: 13,
                               table: TableContext(), riichi: RiichiState())
        #expect(d == .tsumoWin)
    }

    @Test("リーチ中の和了もツモ")
    func tsumoWinInRiichi() {
        let d = engine.onTsumo(hand: hand("123m456p789s11122z"), tsumoIndex: 13,
                               table: TableContext(), riichi: RiichiState(isRiichi: true))
        #expect(d == .tsumoWin)
    }

    @Test("リーチ中はツモ切り")
    func tsumogiriInRiichi() {
        let h = hand("123m456m111z456p9s1s")
        let d = engine.onTsumo(hand: h, tsumoIndex: 13, table: TableContext(),
                               riichi: RiichiState(isRiichi: true))
        #expect(d == .tsumogiriInRiichi(index: 13, tile: t("1s")))
    }

    @Test("テンパイなら即リーチ")
    func autoRiichi() {
        let d = engine.onTsumo(hand: hand("123m456m111z456p0p9s"), tsumoIndex: 13,
                               table: TableContext(), riichi: RiichiState())
        guard case let .discard(choice, riichi) = d else { Issue.record("打牌になるはず"); return }
        #expect(riichi)
        #expect(choice.candidate.tile == t("5p"))
    }

    @Test("即リーチがオフならリーチしない")
    func noAutoRiichi() {
        let e = Engine(settings: EngineSettings(autoRiichi: false))
        let d = e.onTsumo(hand: hand("123m456m111z456p0p9s"), tsumoIndex: 13,
                          table: TableContext(), riichi: RiichiState())
        guard case let .discard(_, riichi) = d else { Issue.record("打牌になるはず"); return }
        #expect(!riichi)
    }
}

@Suite("ロンとフリテン")
struct RonTests {
    let h13 = hand("123m456m111z456p9s")   // 9s 単騎
    let riichi = RiichiState(isRiichi: true)

    @Test func ron() {
        #expect(judgeRon(hand13: h13, discarded: k("9s"), ownDiscards: [], riichi: riichi) == .ron)
    }

    @Test func passOnOtherTile() {
        #expect(judgeRon(hand13: h13, discarded: k("8s"), ownDiscards: [], riichi: riichi) == .pass)
    }

    @Test("捨て牌フリテン")
    func furitenByDiscard() {
        #expect(judgeRon(hand13: h13, discarded: k("9s"), ownDiscards: [t("9s")], riichi: riichi) == .pass)
    }

    @Test("見逃しフリテン")
    func furitenByPass() {
        let r = RiichiState(isRiichi: true, passedWinningTile: true)
        #expect(judgeRon(hand13: h13, discarded: k("9s"), ownDiscards: [], riichi: r) == .pass)
    }

    @Test("リーチ前は判定しない")
    func notInRiichi() {
        #expect(judgeRon(hand13: h13, discarded: k("9s"), ownDiscards: [], riichi: RiichiState()) == .pass)
    }
}
