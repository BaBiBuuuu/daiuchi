// 和了の判定と、役・翻・符・支払いの計算
// 参考：MahjongRepository/mahjong 2.3.0（MIT、Copyright (c) 2017 mahjong Python library contributors）。
// 全文は RulesAttribution.swift、採ったルールは docs/design/rules-scoring.md。

public enum WinCalculator {
    /// 和了形か（役は見ない）。concealed は手の内だけで、meldCount は副露と暗槓の数
    public static func isWinningShape(_ concealed: TileCounts, meldCount: Int = 0) -> Bool {
        if meldCount == 0 && (HandDivision.isChiitoitsu(concealed) || HandDivision.isKokushi(concealed)) {
            return true
        }
        return !HandDivision.standard(concealed, setCount: 4 - meldCount).isEmpty
    }

    /// 役・翻・符・支払いを求める。取り方がいくつもあるときは、いちばん高いものを返す。
    /// 入力そのものがおかしいとき（枚数が合わないなど）だけ WinInputError を投げる
    public static func evaluate(_ input: WinInput,
                                rules: ScoringRules = ScoringRules()) throws(WinInputError) -> WinResult {
        try input.validate()
        let hand = Hand(input, rules)
        var candidates: [Candidate] = []
        var isWinning = false

        if input.melds.isEmpty {
            if HandDivision.isKokushi(hand.all) {
                isWinning = true
                if let c = hand.kokushi() { candidates.append(c) }
            }
            if HandDivision.isChiitoitsu(hand.all) {
                isWinning = true
                if let c = hand.chiitoitsu() { candidates.append(c) }
            }
        }
        let melds = input.melds.map { Block($0) }
        for blocks in HandDivision.standard(TileCounts(input.concealed), setCount: 4 - melds.count) {
            isWinning = true
            // 和了牌がどの組に入ったかで、待ちの符と暗刻の数が変わる
            var tried = Set<Block>()
            for b in blocks where b.contains(hand.win) && tried.insert(b).inserted {
                if let c = hand.standard(blocks + melds, completed: b) { candidates.append(c) }
            }
        }

        guard isWinning else { return .notWinning }
        guard let best = candidates.max(by: { $0.rank.lexicographicallyPrecedes($1.rank) }) else { return .noYaku }
        return .win(best.score)
    }
}

/// 1つの取り方の計算結果
private struct Candidate {
    var score: WinScore
    /// 比べる順：受け取る合計、役満か、翻、符、切り上げる前の符
    var rank: [Int]
}

/// 手牌全体から決まり、取り方によらないもの
private struct Hand {
    let input: WinInput
    let rules: ScoringRules
    let menzen: Bool
    let win: Int
    /// 副露も含めた全部の牌（カンは4枚）
    let all: TileCounts
    let dora: Int
    let redDora: Int
    let uraDora: Int
    let hasHonor: Bool
    /// 使っている数牌の色の数
    let suitCount: Int

    init(_ input: WinInput, _ rules: ScoringRules) {
        self.input = input
        self.rules = rules
        menzen = input.isMenzen
        win = input.winningTile.kind.index
        let tiles = input.concealed + input.melds.flatMap(\.tiles)
        let counts = TileCounts(tiles)
        all = counts
        func count(_ indicators: [Tile]) -> Int {
            indicators.reduce(0) { $0 + counts[$1.kind.doraNext] }
        }
        dora = count(input.doraIndicators)
        redDora = tiles.count { $0.isRed }
        uraDora = input.riichi == .none ? 0 : count(input.uraDoraIndicators)
        hasHonor = tiles.contains { $0.kind.isHonor }
        suitCount = Set(tiles.map(\.kind.suit)).subtracting([.honor]).count
    }

    // MARK: 取り方ごとの計算

    func kokushi() -> Candidate? {
        let yaku = situational() + [all.counts[win] == 2 ? .kokushiMusou13 : .kokushiMusou]
        return candidate(yaku, fuItems: [], fu: 0)
    }

    func chiitoitsu() -> Candidate? {
        let yaku = situational() + [.chiitoitsu] + tileKindYaku()
        return candidate(yaku, fuItems: [FuItem(reason: .chiitoitsu, fu: 25)], fu: 25)
    }

    /// 4面子1雀頭。completed は和了牌で完成した組
    func standard(_ blocks: [Block], completed: Block) -> Candidate? {
        let sequences = blocks.filter { $0.shape == .sequence }
        let triplets = blocks.filter(\.isTripletOrQuad)
        let pair = blocks.first { $0.shape == .pair }!
        // ロンで完成した刻子は、明刻として数える
        func isConcealed(_ b: Block) -> Bool { !b.isOpen && (input.isTsumo || b != completed) }
        let concealedTriplets = triplets.count(where: isConcealed)
        let quads = triplets.count { $0.shape == .quad }

        let items = fuItems(triplets: triplets, pair: pair, completed: completed, isConcealed: isConcealed)
        let rawFu = items.reduce(0) { $0 + $1.fu }
        let fu = (rawFu + 9) / 10 * 10

        var yaku = situational() + tileKindYaku()

        // 順子の役
        if menzen && items.allSatisfy({ $0.reason == .base || $0.reason == .menzenRon }) {
            yaku.append(.pinfu)
        }
        if menzen {
            let sameSequences = Dictionary(grouping: sequences, by: \.first).values.reduce(0) { $0 + $1.count / 2 }
            if sameSequences == 2 { yaku.append(.ryanpeikou) }
            if sameSequences == 1 { yaku.append(.iipeikou) }
        }
        let sequenceStarts = Set(sequences.map(\.first))
        if (0...6).contains(where: { n in [n, n + 9, n + 18].allSatisfy(sequenceStarts.contains) }) {
            yaku.append(.sanshokuDoujun)
        }
        if [0, 9, 18].contains(where: { s in [s, s + 3, s + 6].allSatisfy(sequenceStarts.contains) }) {
            yaku.append(.ittsuu)
        }
        if !sequences.isEmpty && blocks.allSatisfy(\.hasTerminalOrHonor) {
            yaku.append(hasHonor ? .chanta : .junchan)
        }

        // 刻子の役
        let tripletKinds = Set(triplets.map(\.first))
        if triplets.count == 4 { yaku.append(.toitoi) }
        if concealedTriplets == 3 { yaku.append(.sanankou) }
        if concealedTriplets == 4 { yaku.append(completed.shape == .pair ? .suuankouTanki : .suuankou) }
        if quads == 3 { yaku.append(.sankantsu) }
        if quads == 4 { yaku.append(.suukantsu) }
        if (0...8).contains(where: { n in [n, n + 9, n + 18].allSatisfy(tripletKinds.contains) }) {
            yaku.append(.sanshokuDoukou)
        }

        // 字牌の役
        let dragons = (31...33).count(where: tripletKinds.contains)
        if tripletKinds.contains(31) { yaku.append(.haku) }
        if tripletKinds.contains(32) { yaku.append(.hatsu) }
        if tripletKinds.contains(33) { yaku.append(.chun) }
        if dragons == 3 { yaku.append(.daisangen) }
        if dragons == 2 && pair.first >= 31 { yaku.append(.shousangen) }
        if tripletKinds.contains(input.seatWind.index) { yaku.append(.seatWind) }
        if tripletKinds.contains(input.roundWind.index) { yaku.append(.roundWind) }
        let winds = (27...30).count(where: tripletKinds.contains)
        if winds == 4 { yaku.append(.daisuushii) }
        if winds == 3 && (27...30).contains(pair.first) { yaku.append(.shousuushii) }

        if let nineGates = nineGates() { yaku.append(nineGates) }
        return candidate(yaku, fuItems: items, fu: fu)
    }

    // MARK: 役

    /// 和了の状況で付く役
    private func situational() -> [Yaku] {
        var yaku: [Yaku] = []
        switch input.riichi {
        case .none: break
        case .riichi: yaku.append(.riichi)
        case .double: yaku.append(.doubleRiichi)
        }
        if input.ippatsu { yaku.append(.ippatsu) }
        if input.isTsumo && menzen { yaku.append(.menzenTsumo) }
        switch input.circumstance {
        case .none: break
        case .lastTile: yaku.append(input.isTsumo ? .haitei : .houtei)
        case .afterKan: yaku.append(.rinshan)
        case .robbingKan: yaku.append(.chankan)
        case .firstDraw: yaku.append(input.isDealer ? .tenhou : .chiihou)
        }
        return yaku
    }

    /// 使っている牌の種類だけで決まる役（七対子でも付く）
    private func tileKindYaku() -> [Yaku] {
        var yaku: [Yaku] = []
        let kinds = TileKind.all.filter { all[$0] > 0 }
        if !kinds.contains(where: \.isTerminalOrHonor) && (menzen || rules.openTanyao) { yaku.append(.tanyao) }
        if suitCount == 1 { yaku.append(hasHonor ? .honitsu : .chinitsu) }
        if suitCount == 0 { yaku.append(.tsuuiisou) }
        if kinds.allSatisfy(\.isTerminalOrHonor) { yaku.append(hasHonor ? .honroutou : .chinroutou) }
        // 緑一色：索子の 2・3・4・6・8 と發（發はなくてもよい）
        let green: Set<Int> = [19, 20, 21, 23, 25, 32]
        if kinds.allSatisfy({ green.contains($0.index) }) { yaku.append(.ryuuiisou) }
        return yaku
    }

    /// 九蓮宝燈（1112345678999 と同じ色の1枚。暗槓があれば成立しない）
    private func nineGates() -> Yaku? {
        guard input.melds.isEmpty, !hasHonor, suitCount == 1 else { return nil }
        let start = win / 9 * 9
        for n in 0..<9 where all.counts[start + n] < (n == 0 || n == 8 ? 3 : 1) { return nil }
        // 和了牌を除いた13枚が 1112345678999 なら、9種類の待ち
        let needed = win % 9 == 0 || win % 9 == 8 ? 3 : 1
        return all.counts[win] == needed + 1 ? .junseiChuurenPoutou : .chuurenPoutou
    }

    // MARK: 符

    private func fuItems(triplets: [Block], pair: Block, completed: Block,
                         isConcealed: (Block) -> Bool) -> [FuItem] {
        var items: [FuItem] = []
        for t in triplets {
            var fu = isConcealed(t) ? 4 : 2
            if t.hasTerminalOrHonor { fu *= 2 }
            if t.shape == .quad { fu *= 4 }
            items.append(FuItem(reason: t.shape == .quad ? .quad : .triplet, fu: fu))
        }

        let isSeat = pair.first == input.seatWind.index
        let isRound = pair.first == input.roundWind.index
        if isSeat && isRound {
            items.append(FuItem(reason: .pair, fu: rules.doubleWindPairFu))
        } else if isSeat || isRound || pair.first >= 31 {
            items.append(FuItem(reason: .pair, fu: 2))
        }

        switch completed.shape {
        case .pair:
            items.append(FuItem(reason: .wait, fu: 2))
        case .sequence:
            let n = completed.first % 9
            let isClosedWait = win == completed.first + 1
            let isEdgeWait = (n == 0 && win == completed.first + 2) || (n == 6 && win == completed.first)
            if isClosedWait || isEdgeWait { items.append(FuItem(reason: .wait, fu: 2)) }
        case .triplet, .quad:
            break
        }

        if input.isTsumo {
            // 門前でほかに符がなければ平和ツモなので、ツモの2符は付けない
            if !menzen || !items.isEmpty { items.append(FuItem(reason: .tsumo, fu: 2)) }
        } else if menzen {
            items.append(FuItem(reason: .menzenRon, fu: 10))
        } else if items.isEmpty {
            items.append(FuItem(reason: .openPinfuShape, fu: 2))
        }
        items.append(FuItem(reason: .base, fu: 20))
        return items
    }

    // MARK: 点

    /// 役がなければ nil
    private func candidate(_ found: [Yaku], fuItems: [FuItem], fu: Int) -> Candidate? {
        guard !found.isEmpty else { return nil }
        let units = found.reduce(0) { $0 + $1.yakumanUnits(rules) }
        let isYakuman = units > 0
        let yaku = isYakuman ? found.filter { $0.yakumanUnits(rules) > 0 } : found
        let yakuHan = yaku.reduce(0) { $0 + $1.han(menzen: menzen) }
        let han = isYakuman ? 13 * units : yakuHan + dora + redDora + uraDora
        let (points, limit) = ScoreTable.basePoints(han: han, fu: fu, yakumanUnits: units, rules: rules)
        let payment = ScoreTable.payment(basePoints: points, isDealer: input.isDealer, isTsumo: input.isTsumo,
                                         honba: input.honba, riichiSticks: input.riichiSticks)
        let score = WinScore(yaku: yaku, han: han, fu: fu, fuItems: fuItems,
                             dora: isYakuman ? 0 : dora, redDora: isYakuman ? 0 : redDora,
                             uraDora: isYakuman ? 0 : uraDora, limit: limit, payment: payment)
        let rawFu = fuItems.reduce(0) { $0 + $1.fu }
        return Candidate(score: score, rank: [payment.total, isYakuman ? 1 : 0, han, fu, rawFu])
    }
}
