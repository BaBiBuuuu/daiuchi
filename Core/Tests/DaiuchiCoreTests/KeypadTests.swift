// テンキーの入力（design/keypad-input.md）の試験：キーの解釈、場の情報の記録、スマートモードの判断
import Foundation
import Testing
@testable import DaiuchiCore

private func hand(_ s: String) -> [Tile] { TileNotation.parseHand(s)! }
private func t(_ s: String) -> Tile { TileNotation.parseTile(s)! }
private func k(_ s: String) -> TileKind { t(s).kind }

// テンキーのキーの番号（USB HID）
private enum Key {
    static func num(_ n: Int) -> Int { n == 0 ? 0x62 : 0x58 + n }
    static let slash = 0x54, star = 0x55, minus = 0x56, plus = 0x57
    static let enter = 0x58, bs = 0x2A, tab = 0x2B, equal = 0x67, dot = 0x63
}

@Suite("テンキーのキーの解釈")
struct KeypadInterpreterTests {
    /// キーの並びを押して、出てきた結果をすべて返す
    private func run(_ keys: [Int], play: PlayMode = .smart, kp: inout KeypadInterpreter, time: Double = 0) -> [KeypadOutput] {
        var out: [KeypadOutput] = []
        for (i, key) in keys.enumerated() { out += kp.press(key, time: time + Double(i) * 0.1, play: play) }
        return out
    }

    private func inputs(_ o: [KeypadOutput]) -> [PublicInput] {
        o.compactMap { if case let .input(p) = $0 { return p } else { return nil } }
    }

    @Test("数字 → 種類 で1枚：三萬・九筒・一索・白・赤五筒")
    func tiles() {
        var kp = KeypadInterpreter()
        let o = run([Key.num(3), Key.slash, Key.num(9), Key.star, Key.num(1), Key.minus,
                     Key.num(5), Key.plus, Key.num(0), Key.star], kp: &kp)
        #expect(inputs(o) == [.discard(t("3m"), seat: nil), .discard(t("9p"), seat: nil), .discard(t("1s"), seat: nil),
                              .discard(t("5z"), seat: nil), .discard(t("0p"), seat: nil)])
    }

    @Test("ありえない牌（8字・0字）と、数字なしの種類キーはエラー")
    func errors() {
        var kp = KeypadInterpreter()
        #expect(run([Key.num(8), Key.plus], kp: &kp).contains(.error(.impossibleTile)))
        #expect(run([Key.num(0), Key.plus], kp: &kp).contains(.error(.impossibleTile)))
        #expect(run([Key.slash], kp: &kp) == [.error(.suitWithoutNumber)])
    }

    @Test("数字を続けて押したら後の数字。5秒たったら捨てる")
    func digitOverwriteAndTimeout() {
        var kp = KeypadInterpreter()
        #expect(inputs(run([Key.num(2), Key.num(7), Key.minus], kp: &kp)) == [.discard(t("7s"), seat: nil)])
        _ = kp.press(Key.num(4), time: 100, play: .smart)
        let o = kp.press(Key.slash, time: 106, play: .smart)
        #expect(o == [.error(.timeout), .error(.suitWithoutNumber)])
    }

    @Test("Tab でモードが回る。牌効率モードは捨て牌と局だけ")
    func modeCycle() {
        var kp = KeypadInterpreter()
        #expect(run([Key.tab], kp: &kp) == [.mode(.call)])
        #expect(run([Key.dot], kp: &kp) == [.mode(.discard)])
        var e = KeypadInterpreter()
        #expect(run([Key.tab], play: .efficiency, kp: &e) == [.mode(.round)])
        #expect(run([Key.tab], play: .efficiency, kp: &e) == [.mode(.discard)])
    }

    @Test("ドラ・場風・自風は1枚で捨て牌モードに戻る")
    func doraAndWinds() {
        var kp = KeypadInterpreter()
        // 捨て牌 → 鳴き → リーチ → 席 → ドラ
        let o = run([Key.tab, Key.tab, Key.tab, Key.tab, Key.num(5), Key.star], kp: &kp)
        #expect(inputs(o) == [.dora(k("5p"))])
        #expect(kp.mode == .discard)
        let w = run([Key.tab, Key.tab, Key.tab, Key.tab, Key.tab, Key.num(2), Key.plus], kp: &kp)
        #expect(inputs(w) == [.bakaze(.south)])
    }

    @Test("鳴き：席 → さらした牌 → Enter")
    func call() {
        var kp = KeypadInterpreter()
        let o = run([Key.tab, Key.num(2), Key.num(5), Key.slash, Key.num(5), Key.slash, Key.enter], kp: &kp)
        #expect(inputs(o) == [.call(.toimen, exposed: [t("5m"), t("5m")])])
        #expect(kp.mode == .discard)
        // 席なしの Enter はエラー
        #expect(run([Key.tab, Key.enter], kp: &kp) == [.mode(.call), .error(.seatNeeded)])
    }

    @Test("リーチ・席の直し・点数・局")
    func otherModes() {
        var kp = KeypadInterpreter()
        #expect(inputs(run([Key.tab, Key.tab, Key.num(3)], kp: &kp)) == [.riichi(.kamicha)])
        #expect(inputs(run([Key.tab, Key.tab, Key.tab, Key.num(1)], kp: &kp)) == [.fixLastSeat(.shimocha)])
        // 点数：対面 32,500
        let tabs = Array(repeating: Key.tab, count: 7)
        let s = run(tabs + [Key.num(2), Key.num(3), Key.num(2), Key.num(5), Key.enter], kp: &kp)
        #expect(inputs(s) == [.score(player: 2, points: 32500)])
        let r = run(Array(repeating: Key.tab, count: 8) + [Key.enter], kp: &kp)
        #expect(r.contains(.newRound))
    }

    @Test("BS：途中の数字や鳴きの牌を消し、なければ記録の取り消し")
    func undo() {
        var kp = KeypadInterpreter()
        #expect(run([Key.num(3), Key.bs], kp: &kp) == [.pending("3"), .pending("")])
        #expect(run([Key.bs], kp: &kp) == [.undo])
        #expect(run([Key.equal], kp: &kp) == [.repeatLast])
    }

    @Test("Num Lock が切れたキー（End・↓など）も数字として読み、最初の1回だけ知らせる")
    func numLockOff() {
        var kp = KeypadInterpreter()
        let o = run([0x4D, Key.slash, 0x52, Key.star], kp: &kp)   // End=1, ↑=8
        #expect(o.filter { $0 == .numLockOff }.count == 1)
        #expect(inputs(o) == [.discard(t("1m"), seat: nil), .discard(t("8p"), seat: nil)])
    }

    @Test("キーの登録：萬子を別のキーに替えると、前のキーは外れる")
    func register() {
        var map = KeyMap.standard
        map.assign(.man, to: 0x04)   // A キー
        #expect(map.actions[0x04] == .man)
        #expect(map.actions[Key.slash] == nil)
    }
}

@Suite("場の情報の記録")
struct PublicInputTests {
    let engine = Engine()

    private func reduce(_ s: inout GameState, _ i: PublicInput) -> [GameEffect] {
        GameReducer.reduce(&s, .publicInput(i), engine: engine)
    }

    @Test("捨て牌は打つ順に下家・対面・上家へ。自分が捨てたら下家に戻る")
    func seatOrder() {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(hand("123m456m789m123p4s")), engine: engine)
        #expect(reduce(&s, .discard(t("1z"), seat: nil)) == [.publicAccepted(.discard(t("1z"), seat: nil), seat: .shimocha)])
        _ = reduce(&s, .discard(t("2z"), seat: nil))
        _ = reduce(&s, .discard(t("3z"), seat: nil))
        #expect(s.publicTable[.shimocha].discards == [t("1z")])
        #expect(s.publicTable[.toimen].discards == [t("2z")])
        #expect(s.publicTable[.kamicha].discards == [t("3z")])
        #expect(s.publicTable.nextSeat == nil)
        // 自分のツモと打牌（予備モード）で、次は下家
        _ = GameReducer.reduce(&s, .fallbackCapture([t("9s")]), engine: engine)
        #expect(s.publicTable.nextSeat == .shimocha)
    }

    @Test("鳴き：鳴かれた捨て牌に印、鳴いた人が次に捨てる")
    func call() {
        var s = GameState()
        _ = reduce(&s, .discard(t("5m"), seat: nil))      // 下家
        _ = reduce(&s, .call(.kamicha, exposed: [t("5m"), t("5m")]))
        #expect(s.publicTable[.shimocha].calledIndices == [0])
        #expect(s.publicTable[.kamicha].exposed == [t("5m"), t("5m")])
        #expect(s.publicTable[.kamicha].callCount == 1)
        #expect(s.publicTable.nextSeat == .kamicha)
        #expect(reduce(&s, .discard(t("1p"), seat: nil)) == [.publicAccepted(.discard(t("1p"), seat: nil), seat: .kamicha)])
    }

    @Test("5枚目は受け付けない")
    func fifth() {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(hand("1111m234p567s99s1z")), engine: engine)
        #expect(reduce(&s, .discard(t("1m"), seat: nil)) == [.publicRejected(.fifthTile(k("1m")))])
        #expect(s.publicTable.visibleKinds.isEmpty)
    }

    @Test("取り消しで捨て牌・ドラ・風が元に戻る。ロンの後は取り消せない")
    func undo() {
        var s = GameState()
        _ = reduce(&s, .discard(t("3m"), seat: nil))
        _ = reduce(&s, .dora(k("5p")))
        _ = reduce(&s, .bakaze(.south))
        #expect(s.round.bakaze == .south)
        #expect(GameReducer.reduce(&s, .undoPublicInput, engine: engine) == [.publicUndone(.bakaze(.south))])
        #expect(s.round.bakaze == .east)
        _ = GameReducer.reduce(&s, .undoPublicInput, engine: engine)
        #expect(s.round.doraIndicators.isEmpty)
        _ = GameReducer.reduce(&s, .undoPublicInput, engine: engine)
        #expect(s.publicTable.visibleKinds.isEmpty)
        #expect(s.publicTable.nextSeat == .shimocha)
        #expect(GameReducer.reduce(&s, .undoPublicInput, engine: engine) == [.publicRejected(.nothingToUndo)])
    }

    @Test("リーチ中の捨て牌の入力でロンの判定をする（画面の一覧と同じ結果）")
    func ron() {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(hand("123m456m789m123p9s")), engine: engine)
        s.riichi.isRiichi = true
        #expect(reduce(&s, .discard(t("8s"), seat: nil)) == [.publicAccepted(.discard(t("8s"), seat: nil), seat: .shimocha), .announce(.ronPass)])
        #expect(reduce(&s, .discard(t("9s"), seat: nil)).last == .announce(.ron))
        #expect(s.phase == .finished)
        #expect(GameReducer.reduce(&s, .undoPublicInput, engine: engine) == [.publicRejected(.roundFinished)])
    }

    @Test("風でない牌は場風にできない。点数は局をまたいで残る")
    func windsAndScores() {
        var s = GameState()
        #expect(reduce(&s, .jikaze(.white)) == [.publicRejected(.notWind)])
        _ = reduce(&s, .score(player: 0, points: 25000))
        _ = reduce(&s, .discard(t("1m"), seat: nil))
        _ = GameReducer.reduce(&s, .newRound(s.round), engine: engine)
        #expect(s.publicTable.scores[0] == 25000)
        #expect(s.publicTable.visibleKinds.isEmpty)
        #expect(s.publicLog.isEmpty)
    }

    @Test("牌効率モードは河・ドラを見ない。スマートモードは見る")
    func tableByMode() {
        var s = GameState()
        _ = reduce(&s, .discard(t("1m"), seat: nil))
        _ = reduce(&s, .dora(k("5p")))
        #expect(s.table(for: .efficiency).othersVisible.isEmpty)
        #expect(s.table(for: .efficiency).doraIndicators.isEmpty)
        #expect(s.table(for: .smart).othersVisible == [k("1m")])
        #expect(s.table(for: .smart).doraIndicators == [k("5p")])
    }

    @Test("古い保存ファイル（場の情報がない）も読める")
    func decodeOld() throws {
        let json = #"{"phase":"waitingTsumo","hand":["1m","2m"],"haipaiBuffer":[],"discards":[],"riichi":{"isRiichi":false,"passedWinningTile":false},"round":{"bakaze":"1z","jikaze":"2z","doraIndicators":[]},"mismatchCount":0}"#
        let s = try JSONDecoder().decode(GameState.self, from: Data(json.utf8))
        #expect(s.hand == hand("12m"))
        #expect(s.round.jikaze == .south)
        #expect(s.publicTable == PublicTable())
    }
}

@Suite("スマートモードの判断")
struct SmartPolicyTests {
    @Test("リーチの人がいて手が遠ければ、現物を切って降りる（リーチはしない）")
    func foldToGenbutsu() {
        // 2向聴くらいのばらばらの手。下家がリーチして 8p を捨てている
        let h = hand("147m258p369s1234z5z")
        var opp = OpponentState()
        opp.discards = [t("8p")]
        opp.riichiIndex = 0
        let table = TableContext(opponents: [opp, OpponentState(), OpponentState()])
        let c = SmartPolicy().choose(hand: h, tsumoIndex: 13, table: table)
        #expect(c.defensive)
        #expect(h[c.index].kind == k("8p"))
    }

    @Test("現物がなければ、字牌（見えている数が多い）や筋を選ぶ")
    func foldWithoutGenbutsu() {
        let h = hand("147m258p369s1124z5z")   // 南（2z）は手に2枚
        var opp = OpponentState()
        opp.discards = [t("9m")]
        opp.riichiIndex = 0
        let table = TableContext(opponents: [opp, OpponentState(), OpponentState()])
        let c = SmartPolicy().choose(hand: h, tsumoIndex: 13, table: table)
        #expect(c.defensive)
        let d = SmartPolicy.danger(h[c.index].kind, against: opp, visible: Visibility(hand: h, table: table))
        // 選んだ牌より危険度の低い候補はない
        for x in Set(h.map(\.kind)) {
            #expect(SmartPolicy.danger(x, against: opp, visible: Visibility(hand: h, table: table)) >= d)
        }
    }

    @Test("リーチの人がいなければ牌効率と同じ")
    func noThreat() {
        let h = hand("123m456m789m12p55s1z")
        let table = TableContext(opponents: [OpponentState(), OpponentState(), OpponentState()])
        #expect(SmartPolicy().choose(hand: h, tsumoIndex: 13, table: table)
                == EfficiencyPolicy().choose(hand: h, tsumoIndex: 13, table: table))
    }

    @Test("テンパイを保てるなら押す（ふつうの点数）")
    func pushWhenTenpai() {
        let h = hand("123m456m789m123p9s1z")   // 1z を切ればテンパイ
        var opp = OpponentState()
        opp.discards = [t("5s")]
        opp.riichiIndex = 0
        let table = TableContext(opponents: [opp, OpponentState(), OpponentState()])
        let c = SmartPolicy().choose(hand: h, tsumoIndex: 13, table: table)
        #expect(!c.defensive)
        #expect(c.candidate.shantenAfter == 0)
    }

    @Test("降りる線：南場のラスは 2、8,000点以上のトップは 0")
    func foldLine() {
        var t1 = TableContext(bakaze: .south, scores: [10000, 30000, 30000, 30000])
        #expect(SmartPolicy.foldLine(t1) == 2)
        t1.scores = [45000, 20000, 20000, 15000]
        #expect(SmartPolicy.foldLine(t1) == 0)
        t1.bakaze = .east
        #expect(SmartPolicy.foldLine(t1) == 1)
    }

    @Test("筋と字牌の危険度")
    func dangerValues() {
        var o = OpponentState()
        o.discards = [t("4m")]
        let v = Visibility(hand: [], table: TableContext())
        #expect(SmartPolicy.danger(k("1m"), against: o, visible: v) == 2)     // 1-4 の筋
        #expect(SmartPolicy.danger(k("7m"), against: o, visible: v) == 3.5)   // 4-7 の筋
        #expect(SmartPolicy.danger(k("4m"), against: o, visible: v) == 0)     // 現物
        #expect(SmartPolicy.danger(k("5m"), against: o, visible: v) == 8)     // 無筋
        #expect(SmartPolicy.danger(k("1z"), against: o, visible: v) == 4)
    }
}

@Suite struct KP08ProKeyTests {
    @Test func escRepeatsLastInstruction() {
        var k = KeypadInterpreter()
        #expect(k.press(0x29, time: 0, play: .efficiency) == [.repeatLast])
    }
}

@Suite struct KeypadTableRecordTests {
    let engine = Engine()

    @Test("局モード：局・本場・供託を1桁ずつ入れて確定すると、新しい局とその情報")
    func roundInfo() {
        var kp = KeypadInterpreter()
        var out: [KeypadOutput] = []
        let tabs = Array(repeating: 0x2B, count: 8)
        for (i, k) in (tabs + [0x5B, 0x59, 0x62, 0x58]).enumerated() { out += kp.press(k, time: Double(i), play: .smart) }
        #expect(out.contains(.newRound))
        #expect(out.contains(.input(.roundInfo(kyoku: 3, honba: 1, kyotaku: 0))))
        var s = GameState()
        _ = GameReducer.reduce(&s, .publicInput(.roundInfo(kyoku: 3, honba: 1, kyotaku: 0)), engine: engine)
        #expect(s.round.kyoku == 3 && s.round.honba == 1 && s.round.kyotaku == 0)
    }

    @Test("ドラモードで赤五を入れると赤のドラ表示牌")
    func redDora() {
        var kp = KeypadInterpreter()
        var out: [KeypadOutput] = []
        for (i, k) in [0x2B, 0x2B, 0x2B, 0x2B, 0x62, 0x55].enumerated() { out += kp.press(k, time: Double(i), play: .smart) }
        #expect(out.contains(.input(.redDora(TileKind(index: 13)!))))
        var s = GameState()
        _ = GameReducer.reduce(&s, .publicInput(.dora(TileKind(index: 0)!)), engine: engine)
        _ = GameReducer.reduce(&s, .publicInput(.redDora(TileKind(index: 13)!)), engine: engine)
        #expect(s.round.doraIndicators.map(\.index) == [0, 13] && s.round.doraIndicatorRed == 2)
    }

    @Test("捨て牌の直後に同じ種類のキー：ツモ切り")
    func tsumogiri() {
        var kp = KeypadInterpreter()
        var out: [KeypadOutput] = []
        for (i, k) in [0x5D, 0x54, 0x54].enumerated() { out += kp.press(k, time: Double(i), play: .smart) }
        #expect(out.contains(.input(.tsumogiri)))
        var s = GameState()
        _ = GameReducer.reduce(&s, .publicInput(.discard(Tile(.init(index: 4)!), seat: .shimocha)), engine: engine)
        _ = GameReducer.reduce(&s, .publicInput(.tsumogiri), engine: engine)
        #expect(s.publicTable.timeline == [.discard(seat: 1, tile: Tile(.init(index: 4)!), tsumogiri: true, riichi: false, calledBy: nil)])
    }

    @Test("鳴きモードで同じ牌4枚は暗槓、ポンした牌1枚は加槓")
    func kans() {
        var s = GameState()
        let east = Tile(.init(index: 27)!), m1 = Tile(.init(index: 0)!)
        _ = GameReducer.reduce(&s, .publicInput(.call(.toimen, exposed: [east, east, east, east])), engine: engine)
        _ = GameReducer.reduce(&s, .publicInput(.discard(m1, seat: .toimen)), engine: engine)
        _ = GameReducer.reduce(&s, .publicInput(.call(.kamicha, exposed: [m1, m1])), engine: engine)
        _ = GameReducer.reduce(&s, .publicInput(.call(.kamicha, exposed: [m1])), engine: engine)
        #expect(s.publicTable.timeline == [
            .closedKan(seat: 2, tiles: [east, east, east, east]),
            .discard(seat: 2, tile: m1, tsumogiri: false, riichi: false, calledBy: 3),
            .call(seat: 3, from: 2, called: m1, exposed: [m1, m1]),
            .addedKan(seat: 3, tile: m1),
        ])
    }
}
