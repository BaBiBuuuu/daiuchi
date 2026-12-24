// 役・翻・符・支払いの計算（Rules/）の試験。答えは一般的な点数表から手で求めたもの。
// Python 版との大量の照合は rules-check.yml。
import Testing
@testable import DaiuchiCore

@Suite struct RulesTests {
    /// 手の内（和了牌を含む）と和了牌から入力を作る。場風は東、自風は南（子）が初期値
    static func input(_ hand: String, _ win: String, tsumo: Bool = false, melds: [Meld] = [],
                      round: TileKind = .east, seat: TileKind = .south) -> WinInput {
        WinInput(concealed: TileNotation.parseHand(hand)!, melds: melds, winningTile: TileNotation.parseTile(win)!,
                 isTsumo: tsumo, roundWind: round, seatWind: seat)
    }

    static func meld(_ form: Meld.Form, _ tiles: String) -> Meld {
        Meld(form, TileNotation.parseHand(tiles)!)
    }

    static func score(_ input: WinInput, _ rules: ScoringRules = ScoringRules()) throws -> WinScore {
        try #require(try WinCalculator.evaluate(input, rules: rules).score)
    }

    // MARK: 和了と役なし

    @Test("和了形でない手と、役のない手を分ける")
    func notWinningAndNoYaku() throws {
        #expect(try WinCalculator.evaluate(Self.input("123m456p789s11234z", "1z")) == .notWinning)
        // 嵌張待ちのダマは、ロンなら役なし、ツモなら門前清自摸和、リーチしていればロンできる
        var hand = Self.input("123m456p234s99s789m", "5p")
        #expect(try WinCalculator.evaluate(hand) == .noYaku)
        hand.isTsumo = true
        #expect(try Self.score(hand).yaku == [.menzenTsumo])
        hand.isTsumo = false
        hand.riichi = .riichi
        #expect(try Self.score(hand).yaku == [.riichi])
    }

    @Test("ドラだけでは和了れない")
    func doraIsNotYaku() throws {
        var hand = Self.input("123m406p234s99s789m", "0p")
        hand.doraIndicators = TileNotation.parseHand("8s")!
        #expect(try WinCalculator.evaluate(hand) == .noYaku)
    }

    @Test("喰いタンは設定で決まる")
    func openTanyao() throws {
        let hand = Self.input("234m567p55s678s", "6s", melds: [Self.meld(.pon, "888m")])
        #expect(try Self.score(hand).yaku == [.tanyao])
        var rules = ScoringRules()
        rules.openTanyao = false
        #expect(try WinCalculator.evaluate(hand, rules: rules) == .noYaku)
    }

    @Test("形だけの判定")
    func shape() {
        func shape(_ s: String, _ melds: Int = 0) -> Bool {
            WinCalculator.isWinningShape(TileCounts(TileNotation.parseHand(s)!), meldCount: melds)
        }
        #expect(shape("123m456p789s11122z"))
        #expect(shape("1122m3344p5566s77z"))
        #expect(shape("19m19p19s12345677z"))
        #expect(shape("11m", 4))
        #expect(!shape("1111m3344p5566s77z"))   // 同じ牌4枚は七対子にならない
        #expect(!shape("19m19p19s1234567z5m"))
        #expect(!shape("123m456p789s1112z", 0))
    }

    // MARK: 符と点

    @Test("平和：ツモは20符、ロンは30符")
    func pinfu() throws {
        let tsumo = try Self.score(Self.input("234m456p678s22s678p", "8p", tsumo: true))
        #expect(Set(tsumo.yaku) == [.pinfu, .menzenTsumo, .tanyao])
        #expect(tsumo.han == 3 && tsumo.fu == 20)
        #expect(tsumo.payment.fromDealer == 1300 && tsumo.payment.fromEachNonDealer == 700)
        #expect(tsumo.payment.total == 2700)

        let ron = try Self.score(Self.input("123m456p678s99s678p", "8p"))
        #expect(ron.yaku == [.pinfu])
        #expect(ron.han == 1 && ron.fu == 30 && ron.payment.total == 1000)
    }

    @Test("役牌の雀頭では平和にならない")
    func pinfuPair() throws {
        for (pair, isPinfu) in [("11z", false), ("22z", false), ("33z", true), ("55z", false)] {
            var hand = Self.input("123m456p678s\(pair)678p", "8p")
            hand.riichi = .riichi
            #expect(try Self.score(hand).yaku.contains(.pinfu) == isPinfu)
        }
    }

    @Test("連風牌の雀頭は4符、設定で2符")
    func doubleWindPair() throws {
        // 門前ロン 20+10、中張の暗刻 4、么九の明刻 4（ロンで完成）…… 雀頭 4 で42符、2 で40符
        var hand = Self.input("234m222p999s567s11z", "9s", seat: .east)
        hand.riichi = .riichi
        let four = try Self.score(hand)
        #expect(four.fuItems.first { $0.reason == .pair }?.fu == 4)
        #expect(four.fu == 50)
        var rules = ScoringRules()
        rules.doubleWindPairFu = 2
        let two = try Self.score(hand, rules)
        #expect(two.fuItems.first { $0.reason == .pair }?.fu == 2)
        #expect(two.fu == 40)
    }

    @Test("鳴いた平和形のロンは30符")
    func openPinfuShape() throws {
        let s = try Self.score(Self.input("456p678s55s678p", "8p", melds: [Self.meld(.chi, "234m")]))
        #expect(s.yaku == [.tanyao])
        #expect(s.han == 1 && s.fu == 30 && s.payment.total == 1000)
    }

    @Test("カンの符：么九牌の暗槓32、中張牌の明槓8")
    func quads() throws {
        let hand = Self.input("234m567p99s", "9s", tsumo: true,
                              melds: [Self.meld(.closedKan, "5555z"), Self.meld(.addedKan, "2222s")])
        let s = try Self.score(hand)
        #expect(s.yaku == [.haku])
        // 20 + ツモ2 + 単騎2 + 32 + 8 = 64 → 70符
        #expect(s.fuItems.reduce(0) { $0 + $1.fu } == 64)
        #expect(s.fu == 70)
        #expect(s.payment.fromDealer == 1200 && s.payment.fromEachNonDealer == 600)
    }

    @Test("七対子は25符")
    func chiitoitsu() throws {
        let ron = try Self.score(Self.input("1133m5577p2299s44z", "4z"))
        #expect(ron.yaku == [.chiitoitsu])
        #expect(ron.han == 2 && ron.fu == 25 && ron.payment.total == 1600)
        let tsumo = try Self.score(Self.input("1133m5577p2299s44z", "4z", tsumo: true))
        #expect(tsumo.han == 3 && tsumo.payment.total == 3200)
    }

    @Test("本場と供託")
    func honbaAndSticks() throws {
        var ron = Self.input("123m456p678s99s678p", "8p")
        ron.honba = 2
        ron.riichiSticks = 1
        let r = try Self.score(ron).payment
        #expect(r.fromDiscarder == 1600 && r.riichiSticks == 1000 && r.total == 2600)

        var tsumo = Self.input("123m456p678s99s678p", "8p", tsumo: true, seat: .east)
        tsumo.honba = 1
        let t = try Self.score(tsumo).payment   // 2翻20符の親：700オール＋100
        #expect(t.fromEachNonDealer == 800 && t.fromDealer == 0 && t.total == 2400)
    }

    @Test("点数表：段階の境目", arguments: [
        // 翻、符、子のロン、親のロン
        (1, 30, 1000, 1500), (1, 40, 1300, 2000), (2, 25, 1600, 2400), (2, 40, 2600, 3900), (3, 30, 3900, 5800),
        (3, 60, 7700, 11600), (3, 70, 8000, 12000), (4, 25, 6400, 9600), (4, 30, 7700, 11600), (4, 40, 8000, 12000),
        (5, 30, 8000, 12000), (6, 30, 12000, 18000), (7, 30, 12000, 18000), (8, 30, 16000, 24000),
        (10, 30, 16000, 24000), (11, 30, 24000, 36000), (12, 30, 24000, 36000), (13, 30, 32000, 48000),
        (20, 30, 32000, 48000),
    ])
    func scoreTable(han: Int, fu: Int, child: Int, dealer: Int) {
        let base = ScoreTable.basePoints(han: han, fu: fu, yakumanUnits: 0, rules: ScoringRules()).points
        func ron(_ isDealer: Bool) -> Int {
            ScoreTable.payment(basePoints: base, isDealer: isDealer, isTsumo: false, honba: 0, riichiSticks: 0).total
        }
        #expect(ron(false) == child && ron(true) == dealer)
    }

    @Test("切り上げ満貫と、13翻以上の扱い")
    func optionalLimits() {
        var rules = ScoringRules()
        rules.kiriageMangan = true
        rules.countedYakuman = .sanbaiman
        func limit(_ han: Int, _ fu: Int, _ rules: ScoringRules) -> ScoreLimit {
            ScoreTable.basePoints(han: han, fu: fu, yakumanUnits: 0, rules: rules).limit
        }
        #expect(limit(4, 30, rules) == .mangan)
        #expect(limit(3, 60, rules) == .mangan)
        #expect(limit(4, 25, rules) == .none)
        #expect(limit(13, 30, rules) == .sanbaiman)
        #expect(limit(4, 30, ScoringRules()) == .none)
        #expect(limit(13, 30, ScoringRules()) == .countedYakuman)
    }

    // MARK: ドラ

    @Test("ドラ・赤五・裏ドラ。赤五の表示牌はふつうの五と同じ、裏はリーチのときだけ")
    func dora() throws {
        var hand = Self.input("234m406p678s66s678p", "8p")
        hand.doraIndicators = TileNotation.parseHand("0s")!    // ドラは 6s：3枚
        hand.uraDoraIndicators = TileNotation.parseHand("1m")! // 裏は 2m：1枚
        let dama = try Self.score(hand)
        #expect(dama.dora == 3 && dama.redDora == 1 && dama.uraDora == 0 && dama.han == 6)
        hand.riichi = .double
        hand.ippatsu = true
        let riichi = try Self.score(hand)
        #expect(riichi.uraDora == 1 && riichi.han == 10 && riichi.limit == .baiman)
    }

    @Test("赤五筒が2枚の卓（赤4枚）と、同じ表示牌が2枚のとき")
    func manyDora() throws {
        var hand = Self.input("234m406p067p678s88s", "8s")
        hand.riichi = .riichi
        hand.doraIndicators = TileNotation.parseHand("77s")!   // ドラは 8s が2重：3枚 × 2
        let s = try Self.score(hand)
        #expect(s.redDora == 2 && s.dora == 6)
    }

    // MARK: 取り方の選び方

    @Test("いちばん高い取り方を選ぶ")
    func bestDivision() throws {
        // 七対子より二盃口
        let twice = try Self.score(Self.input("223344m556677p88s", "8s"))
        #expect(Set(twice.yaku) == [.ryanpeikou, .tanyao])
        // 三連刻は、ツモなら三暗刻、ロンなら（暗刻が2つになるので）順子に取れるほうと比べる
        let tsumo = try Self.score(Self.input("222333444m678p55s", "8p", tsumo: true))
        #expect(tsumo.yaku.contains(.sanankou))
        // 4枚持ちの和了牌を、順子の側に入れて三暗刻を残す
        let ron = try Self.score(Self.input("111123m99m222p333s", "1m"))
        #expect(ron.yaku.contains(.sanankou))
    }

    @Test("シャンポン待ちのロンは三暗刻、ツモは四暗刻")
    func ankou() throws {
        let hand = "222m444p666s88s999m"
        let ron = try Self.score(Self.input(hand, "9m"))
        #expect(Set(ron.yaku) == [.toitoi, .sanankou])
        let tsumo = try Self.score(Self.input(hand, "9m", tsumo: true))
        #expect(tsumo.yaku == [.suuankou] && tsumo.limit == .yakuman(1))
        #expect(tsumo.payment.fromDealer == 16000 && tsumo.payment.fromEachNonDealer == 8000)
    }

    // MARK: 役満

    @Test("2倍にするかは設定、重なりはいつも足す")
    func yakuman() throws {
        var double = ScoringRules()
        double.doubleYakuman = true
        let tanki = Self.input("222m444p666s88s999m", "8s")
        #expect(try Self.score(tanki).limit == .yakuman(1))
        #expect(try Self.score(tanki, double).payment.total == 64000)

        let orphans = Self.input("19m19p19s12345677z", "7z")
        #expect(try Self.score(orphans).yaku == [.kokushiMusou13])
        #expect(try Self.score(orphans).fu == 0)
        #expect(try Self.score(orphans, double).limit == .yakuman(2))
        #expect(try Self.score(Self.input("19m19p19s12345677z", "1m"), double).yaku == [.kokushiMusou])

        // 大三元＋字一色＋四暗刻単騎
        let honors = Self.input("11z222z555666777z", "1z")
        let s = try Self.score(honors)
        #expect(Set(s.yaku) == [.daisangen, .tsuuiisou, .suuankouTanki])
        #expect(s.han == 39 && s.payment.total == 96000)
    }

    @Test("九蓮宝燈：9種類の待ちだけ純正。暗槓があれば清一色")
    func nineGates() throws {
        #expect(try Self.score(Self.input("11123455678999m", "5m")).yaku == [.junseiChuurenPoutou])
        #expect(try Self.score(Self.input("11123455678999m", "3m")).yaku == [.chuurenPoutou])
        #expect(try Self.score(Self.input("11112345678999m", "1m")).yaku == [.junseiChuurenPoutou])
        let withQuad = Self.input("11122345678m", "2m", melds: [Self.meld(.closedKan, "9999m")])
        #expect(try Self.score(withQuad).yaku == [.chinitsu])
    }

    @Test("天和・地和では、ドラやほかの役を数えない")
    func firstDraw() throws {
        var hand = Self.input("234m406p678s66s678p", "8p", tsumo: true, seat: .east)
        hand.circumstance = .firstDraw
        let dealer = try Self.score(hand)
        #expect(dealer.yaku == [.tenhou] && dealer.redDora == 0)
        #expect(dealer.payment.fromEachNonDealer == 16000 && dealer.payment.total == 48000)
        hand.seatWind = .west
        #expect(try Self.score(hand).yaku == [.chiihou])
    }

    // MARK: 入力の誤り

    @Test("おかしな入力は誤りとして返す")
    func invalidInput() {
        func failure(_ hand: String = "123m456p678s99s678p", _ change: (inout WinInput) -> Void) -> WinInputError? {
            var i = Self.input(hand, "8p")
            change(&i)
            do {
                _ = try WinCalculator.evaluate(i)
                return nil
            } catch let e {
                return e
            }
        }
        #expect(failure { _ in } == nil)
        #expect(failure { $0.concealed.removeLast(3) } == .wrongTileCount)
        #expect(failure { $0.winningTile = Tile(.red) } == .winningTileNotInHand)
        #expect(failure { $0.concealed = TileNotation.parseHand("99999s123456m8p99p")! } == .tooManyOfAKind)
        #expect(failure { $0.seatWind = .white } == .notWind)
        #expect(failure { $0.honba = -1 } == .negativeCount)
        #expect(failure { $0.ippatsu = true } == .ippatsuWithoutRiichi)
        #expect(failure { $0.circumstance = .afterKan } == .impossibleCircumstance)
        #expect(failure { $0.circumstance = .firstDraw } == .impossibleCircumstance)
        #expect(failure { $0.isTsumo = true; $0.circumstance = .robbingKan } == .impossibleCircumstance)
        #expect(failure {
            $0.concealed.removeFirst(3)
            $0.melds = [Self.meld(.chi, "123m")]
            $0.riichi = .riichi
        } == .riichiWithOpenHand)
        #expect(failure {
            $0.concealed.removeFirst(3)
            $0.melds = [Self.meld(.chi, "124m")]
        } == .invalidMeld)
    }

    @Test("出典の表示が残っている")
    func attribution() {
        #expect(RulesAttribution.license.contains("Copyright (c) 2017 mahjong Python library contributors"))
        #expect(RulesAttribution.license.contains("THE SOFTWARE IS PROVIDED \"AS IS\""))
    }
}
