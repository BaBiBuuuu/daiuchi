// 自前の AI（RulesBrain）の試験。流れの試験は、アプリと同じく GameReducer に入力を渡して行う。
import Testing
@testable import DaiuchiCore

private func hand(_ s: String) -> [Tile] { TileNotation.parseHand(s)! }
private func t(_ s: String) -> Tile { TileNotation.parseTile(s)! }
private func k(_ s: String) -> TileKind { t(s).kind }

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 31)
    }
}

@Suite struct RulesBrainTests {
    static let engine = Engine.make(EngineSettings(mode: .smart), brain: RulesBrain())
    static let noRiichi = Engine.make(EngineSettings(autoRiichi: false, mode: .smart), brain: RulesBrain())

    static func waiting(_ tiles: String, round: RoundSettings = RoundSettings(jikaze: .south)) -> GameState {
        var s = GameState(round: round)
        _ = GameReducer.reduce(&s, .replaceHand(hand(tiles)), engine: engine)
        return s
    }

    @discardableResult
    static func other(_ s: inout GameState, _ tile: String, _ seat: Seat, _ e: Engine = engine) -> [GameEffect] {
        GameReducer.reduce(&s, .publicInput(.discard(t(tile), seat: seat)), engine: e)
    }

    static func draw(_ s: inout GameState, _ tile: String, _ e: Engine = engine) -> Instruction? {
        guard case let .announce(i)? = GameReducer.reduce(&s, .fallbackCapture([t(tile)]), engine: e).last else { return nil }
        return i
    }

    // MARK: ロン

    @Test("ダマでも役があればロンする")
    func damaRon() {
        var s = Self.waiting("234m456p345s6688s")
        #expect(Self.other(&s, "6s", .toimen).contains(.announce(.ron)))
        #expect(s.phase == .finished)
    }

    @Test("役がなければ何も言わない。同じ手でもツモなら和了る")
    func noYaku() {
        var s = Self.waiting("12368m234p789s99s")
        let fx = Self.other(&s, "7m", .shimocha)
        #expect(!fx.contains { if case .announce = $0 { return true }; return false })
        #expect(s.phase == .waitingTsumo)
        #expect(Self.draw(&s, "7m") == .tsumo)
    }

    @Test("役なしの形でも、リーチしていればロンする")
    func riichiGivesYaku() {
        var s = Self.waiting("12368m234p789s99s")
        s.riichi = RiichiState(isRiichi: true, riichiTurn: 1)
        #expect(Self.other(&s, "7m", .shimocha).contains(.announce(.ron)))
    }

    @Test("場風・自風は、入れた風で役になる")
    func windYaku() {
        var south = Self.waiting("123m456p789s99m22z", round: RoundSettings(jikaze: .south))
        #expect(Self.other(&south, "2z", .kamicha).contains(.announce(.ron)))
        var west = Self.waiting("123m456p789s99m22z", round: RoundSettings(jikaze: .west))
        #expect(!Self.other(&west, "2z", .kamicha).contains(.announce(.ron)))
    }

    @Test("同じ巡に当たり牌を見逃したら、次の自分の番まで振聴")
    func sameTurnFuriten() {
        // 9m（役なし）と 白（役牌）のシャンポン待ち
        var s = Self.waiting("123m456p789s99m55z")
        #expect(!Self.other(&s, "9m", .shimocha, Self.noRiichi).contains(.announce(.ron)))
        #expect(!Self.other(&s, "5z", .toimen, Self.noRiichi).contains(.announce(.ron)))
        // 自分が引いて切れば、振聴は解ける
        guard case let .discard(_, tile, riichi)? = Self.draw(&s, "3z", Self.noRiichi) else { Issue.record("打牌のはず"); return }
        #expect(tile == t("3z") && !riichi)
        #expect(Self.other(&s, "5z", .kamicha, Self.noRiichi).contains(.announce(.ron)))
    }

    @Test("自分の捨て牌が待ちにあれば、ほかの待ちでもロンしない")
    func ownDiscardFuriten() {
        var s = Self.waiting("234m456p345s55p67s")   // 5s・8s 待ち
        s.discards = [t("8s")]
        #expect(!Self.other(&s, "5s", .shimocha).contains(.announce(.ron)))
        #expect(Self.draw(&s, "5s") == .tsumo)
    }

    @Test("リーチ後に見逃したら、ずっとロンしない")
    func riichiFuriten() {
        var s = Self.waiting("234m456p345s55p67s")
        s.riichi = RiichiState(isRiichi: true, riichiTurn: 1, passedWinningTile: true)
        #expect(Self.other(&s, "5s", .shimocha) == [.publicAccepted(.discard(t("5s"), seat: .shimocha), seat: .shimocha),
                                                    .announce(.ronPass)])
    }

    @Test("捨て牌の入力を取り消せば、見逃しも消える")
    func undoClearsFuriten() {
        var s = Self.waiting("123m456p789s99m55z")
        Self.other(&s, "9m", .shimocha)
        _ = GameReducer.reduce(&s, .undoPublicInput, engine: Self.engine)
        #expect(Self.other(&s, "5z", .shimocha).contains(.announce(.ron)))
    }

    // MARK: ツモと役

    @Test("門前のツモには必ず役が付く：ロンでは役なしの手でも、ツモなら和了る")
    func tsumoAlwaysHasYaku() {
        for (tiles, win) in [("12368m234p789s99s", "7m"), ("123m456m999s234p1z", "1z"), ("111m234m567p68s99p", "7s")] {
            var s = Self.waiting(tiles)
            #expect(RulesBrain().ron(s, tile: t(win), seat: 1) == false)
            #expect(Self.draw(&s, win) == .tsumo)
        }
    }

    // MARK: 打牌

    @Test("良い待ちのテンパイはリーチ。自動のリーチがオフなら、宣言しない")
    func riichi() {
        var s = Self.waiting("123m456p678s99s67p")
        #expect(Self.draw(&s, "3z") == Instruction.discard(position: .tsumogiri, tile: t("3z"), riichi: true))
        #expect(s.riichi.isRiichi)
        s = Self.waiting("123m456p678s99s67p")
        #expect(Self.draw(&s, "3z", Self.noRiichi) == Instruction.discard(position: .tsumogiri, tile: t("3z"), riichi: false))
        #expect(!s.riichi.isRiichi)
    }

    @Test("持ち点が1,000点より少ないとわかっていれば、リーチしない")
    func riichiNeedsStick() {
        var s = Self.waiting("123m456p678s99s67p")
        s.publicTable.scores = [900, nil, nil, nil]
        #expect(Self.draw(&s, "3z") == Instruction.discard(position: .tsumogiri, tile: t("3z"), riichi: false))
    }

    @Test("リーチの後はツモ切り")
    func tsumogiri() {
        var s = Self.waiting("123m456p678s99s67p")
        s.riichi = RiichiState(isRiichi: true, riichiTurn: 1)
        #expect(Self.draw(&s, "5m") == Instruction.discard(position: .tsumogiri, tile: t("5m"), riichi: false))
    }

    @Test("手が遠いときにリーチを受けたら、通る牌を切って降りる")
    func foldsToRiichi() {
        var s = Self.waiting("149m258p37s1235z7p", round: RoundSettings(jikaze: .south))
        s.discards = [t("4z"), t("4z"), t("6z")]
        for d in ["9p", "1m", "8p"] { Self.other(&s, d, .toimen) }
        _ = GameReducer.reduce(&s, .publicInput(.riichi(.toimen)), engine: Self.engine)
        guard case let .discard(_, tile, riichi)? = Self.draw(&s, "5m") else { Issue.record("打牌のはず"); return }
        #expect(!riichi)
        #expect(["1m", "8p"].map(t).contains(tile))
        guard case let .discard(choice, _)? = s.lastDecision?.decision else { Issue.record("記録がない"); return }
        #expect(choice.defensive)
    }

    @Test("高くて待ちの良いテンパイなら、リーチを受けても押す")
    func pushesGoodHand() {
        var s = Self.waiting("234m406p34567s88s6p")
        s.round.doraIndicators = [k("7s")]
        for d in ["9p", "1m", "1z"] { Self.other(&s, d, .toimen) }
        _ = GameReducer.reduce(&s, .publicInput(.riichi(.toimen)), engine: Self.engine)
        guard case let .discard(_, tile, _)? = Self.draw(&s, "5p") else { Issue.record("打牌のはず"); return }
        #expect(Waits.of(s.hand).count > 0, "\(tile) を切った後もテンパイのはず")
    }

    // MARK: 場の情報が欠けたとき

    @Test("何も入れていなくても、どんな手でも切る牌を1枚返す")
    func survivesMissingInformation() {
        var dice = Dice(state: 7)
        let deck = TileKind.all.flatMap { k in (0..<4).map { Tile(k, red: $0 == 0 && k.number == 5) } }
        for n in 0..<60 {
            let tiles = deck.shuffled(using: &dice)
            var s = GameState()
            s.discards = Array(tiles[14..<(14 + n % 20)])
            switch n % 5 {
            case 1: s.publicTable.scores = [nil, 30000, nil, 12000]
            case 2: s.publicTable[.kamicha].riichiIndex = 0          // 捨て牌を入れていない人のリーチ
            case 3: s.publicTable[.shimocha].callCount = 4           // さらした牌を入れていない鳴き
            case 4:
                s.round = RoundSettings(bakaze: .south, jikaze: .east, kyoku: 4, honba: 3, kyotaku: 2)
                s.publicTable.scores = [-500, 40000, 40000, 20500]
            default: break
            }
            let h = Array(tiles[0..<14])
            for index in [13, nil] {
                switch RulesBrain().turn(s, hand: h, tsumoIndex: index) {
                case let .discard(choice, riichi)?:
                    #expect(h[choice.index] == choice.candidate.tile)
                    #expect(!riichi || choice.candidate.shantenAfter == 0)
                case .tsumoWin?: #expect(WinCalculator.isWinningShape(TileCounts(h)))
                default: Issue.record("答えがない")
                }
            }
        }
        #expect(RulesBrain().turn(GameState(), hand: hand("123m"), tsumoIndex: nil) == nil)
        #expect(RulesBrain().ron(GameState(), tile: t("1m"), seat: 1) == nil)
    }

    @Test("流れ：ドラも点数も捨て牌も入れずに、リーチだけ入れて1局打っても止まらない")
    func playsThroughWithoutInformation() {
        var dice = Dice(state: 23)
        let deck = TileKind.all.flatMap { k in (0..<4).map { Tile(k, red: $0 == 0 && k.number == 5) } }
        for _ in 0..<4 {
            let wall = deck.shuffled(using: &dice)
            var s = GameState()
            _ = GameReducer.reduce(&s, .replaceHand(Array(wall[0..<13])), engine: Self.engine)
            for n in 0..<18 where s.phase != .finished {
                if n == 6 { _ = GameReducer.reduce(&s, .publicInput(.riichi(.kamicha)), engine: Self.engine) }
                switch GameReducer.reduce(&s, .fallbackCapture([wall[13 + n]]), engine: Self.engine).last {
                case .announce(.discard)?: #expect(s.hand.count == 13 && s.discards.count == n + 1)
                case .announce(.tsumo)?: #expect(s.phase == .finished)
                case let other: Issue.record("打牌かツモのはず: \(String(describing: other))")
                }
            }
        }
    }

    // MARK: 部品

    @Test("速い向聴数は、もとの数え方と同じ（5枚目が要る形だけは、こちらが大きい）")
    func shapeTable() {
        var dice = Dice(state: 11)
        let table = ShapeTable()
        var larger = 0, total = 0
        for n in 0..<1500 {
            // 近い手も試すため、1〜2色に寄せた山も使う
            let pool = n % 3 == 0 ? Array(0..<34) : n % 3 == 1 ? Array(0..<18) : Array(0..<9) + Array(27..<34)
            let tiles = pool.flatMap { [$0, $0, $0, $0] }.shuffled(using: &dice).prefix(n % 2 == 0 ? 13 : 14)
            var c = [Int](repeating: 0, count: 34)
            for x in tiles { c[x] += 1 }
            func reference() -> Int { Shanten.of(TileCounts(kinds: c.indices.flatMap { i in Array(repeating: TileKind(unchecked: i), count: c[i]) })) }
            let old = reference(), new = table.shanten(c)
            total += 1
            #expect(new >= old)
            if new > old { larger += 1 }
            #expect((new == -1) == (old == -1))
            let f = table.frame(c)
            for x in stride(from: n % 5, to: 34, by: 5) where c[x] > 0 {
                let removed = table.removing(x, c, f)
                c[x] -= 1
                #expect(removed == table.shanten(c))
                c[x] += 1
            }
            for x in stride(from: n % 7, to: 34, by: 7) where c[x] < 4 {
                let added = table.adding(x, c, f)
                c[x] += 1
                #expect(added == table.shanten(c))
                c[x] -= 1
            }
        }
        #expect(larger * 50 < total)
    }

    @Test("危険度：スジ・壁・通った牌は安全に寄る。ドラは失点が大きい")
    func danger() {
        var s = GameState()
        for d in ["4m", "9s"] { Self.other(&s, d, .toimen) }
        _ = GameReducer.reduce(&s, .publicInput(.riichi(.toimen)), engine: Self.engine)
        Self.other(&s, "6p", .kamicha)   // リーチの後に通った
        var remaining = [Int](repeating: 4, count: 34)
        remaining[k("8p").index] = 0     // 8p が全部見えている：7p は 8p を使う形で待てない
        let map = DangerMap(state: s, remaining: remaining, tuning: BrainTuning(), utility: { $0 })
        func p(_ x: String) -> Double { map.probability[k(x).index] }
        #expect(map.hasThreat)
        // 対面だけに安全な牌も、ダマの2人には少しだけ危ないので、リーチの人の分だけを比べる
        #expect(p("6p") < 0.02 && p("4m") < 0.02)
        #expect(p("1m") < p("1s") && p("7m") < p("7s"))
        #expect(p("9p") < p("9m"))
        #expect(p("5s") > 0.05 && p("5s") < 0.25)
        s.round.doraIndicators = [k("4s")]
        let withDora = DangerMap(state: s, remaining: remaining, tuning: BrainTuning(), utility: { $0 })
        #expect(withDora.cost[k("5s").index] > map.cost[k("5s").index])
    }

    @Test("着順の重みは、4人の点がそろった南場だけ")
    func placement() {
        var s = GameState(round: RoundSettings(bakaze: .south, jikaze: .west, kyoku: 4))
        s.publicTable.scores = [20000, 25000, 40000, 15000]
        let p = Placement(s, weight: 8000)
        #expect(p.utility(6000) == 14000)     // 3位 → 2位
        #expect(p.utility(-6000) == -14000)   // 3位 → 4位
        #expect(p.utility(1000) == 1000)
        s.publicTable.scores[2] = nil
        #expect(Placement(s, weight: 8000).utility(6000) == 6000)
        s.publicTable.scores[2] = 40000
        s.round.bakaze = .east
        #expect(Placement(s, weight: 8000).utility(6000) == 6000)
    }
}
