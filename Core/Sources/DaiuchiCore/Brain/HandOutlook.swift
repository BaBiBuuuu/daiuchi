// 手の見通し：「あと何巡のうちに、どれだけの点で和了れそうか」を、引く牌と切る牌を先読みして求める
//
// 値はすべて点（着順の重みを含む）。t は「この後、自分がツモれる回数」。
// 1巡は、他家3人の打牌（ロン・他家の和了）→ 自分のツモ → 自分の打牌、の順に進むとみなす。

final class HandOutlook {
    struct Setting {
        var roundWind: TileKind
        var seatWind: TileKind
        var doraIndicators: [Tile]
        var honba: Int
        var riichiSticks: Int
        /// 自分の捨て牌（振聴の判定）
        var ownDiscards: Set<Int>
        var canRiichi: Bool
        /// この後、自分がツモれる回数
        var draws: Int
        var tuning: BrainTuning
    }

    /// テンパイの見通し
    struct Ready {
        /// リーチしたとき（できないなら nil）と、ダマのときの値
        var riichi: Double?
        var dama: Double
    }

    private struct Key: Hashable {
        var lo: UInt64 = 0
        var hi: UInt64 = 0
    }

    private let setting: Setting
    private let danger: DangerMap
    private let remaining: [Int]
    private let unseen: Double
    private let utility: (Double) -> Double
    private let table = ShapeTable()

    private var counts: [Int]
    private var reds: [Int]
    private let original: [Int]

    /// 値の置き場。1つの手につき draws+1 個
    private var values: [Double] = []
    private var memo: [Key: Int] = [:]
    private var riichiMemo: [Key: Int] = [:]
    private var bestMemo: [Key: Int] = [:]
    private let width: Int

    /// 1巡のうちに他家が和了る見込み（t ごと）と、そのときの失点
    private var othersWin: [Double]
    private let othersLoss: Double
    /// 引いた牌をそのまま切るときの、放銃の見込みと失点の平均
    private let blindRisk: Double
    private let blindCost: Double
    /// 降りたときの値（t ごと）
    let fold: [Double]
    /// 打点を細かく調べるか（2向聴の先読みでは、速さのために1種類の待ちで代表させる）
    private var exact = true

    init(hand14: [Tile], remaining: [Int], setting: Setting, danger: DangerMap, utility: @escaping (Double) -> Double) {
        self.setting = setting
        self.danger = danger
        self.remaining = remaining
        self.utility = utility
        var c = [Int](repeating: 0, count: 34)
        var r = [0, 0, 0]
        for t in hand14 {
            c[t.kind.index] += 1
            if t.isRed { r[t.kind.index / 9] += 1 }
        }
        counts = c
        original = c
        reds = r
        unseen = Double(max(1, remaining.reduce(0, +)))
        width = setting.draws + 1

        let tuning = setting.tuning
        othersWin = (0..<width).map { t in
            // 静かな他家：5巡目あたりから少しずつ増える
            let turn = Double(max(0, 17 - t) + 1)
            let quiet = min(0.12, tuning.quietWinPerTurn * max(0, turn - 3))
            return min(0.6, quiet + danger.threatWin)
        }
        othersLoss = max(900, danger.threatWinLoss)
        var risk = 0.0, cost = 0.0
        for k in 0..<34 {
            risk += Double(remaining[k]) * danger.probability[k]
            cost += Double(remaining[k]) * danger.cost[k]
        }
        blindRisk = risk / unseen
        blindCost = cost / unseen

        var f = [Double](repeating: 0, count: width)
        for t in 0..<width {
            let next = t == 0 ? tuning.drawNoten : f[t - 1]
            f[t] = -othersWin[t] * othersLoss + (1 - othersWin[t]) * next
        }
        fold = f
    }

    // MARK: 14枚から1枚切った後の値

    /// tile を切った後の向聴数
    func shantenAfter(_ tile: Tile) -> Int {
        table.removing(tile.kind.index, counts, table.frame(counts))
    }

    /// tile を切ってテンパイした手の見通し
    func ready(discarding tile: Tile) -> Ready {
        with(discarding: tile) {
            let dama = values[readyVector() + setting.draws]
            return Ready(riichi: riichiMemo[key()].map { values[$0 + setting.draws] }, dama: dama)
        }
    }

    /// tile を切った後（1〜2向聴）の見通し
    func outlook(discarding tile: Tile, shanten: Int, exact: Bool) -> Double {
        self.exact = exact
        return with(discarding: tile) { values[vector(shanten) + setting.draws] }
    }

    private func with<T>(discarding tile: Tile, _ body: () -> T) -> T {
        let k = tile.kind.index
        let savedReds = reds
        counts[k] -= 1
        if tile.isRed { reds[k / 9] -= 1 }
        defer {
            counts[k] += 1
            reds = savedReds
        }
        return body()
    }

    // MARK: 先読み

    private func key() -> Key {
        var key = Key()
        for k in 0..<21 { key.lo |= UInt64(counts[k]) << UInt64(3 * k) }
        for k in 21..<34 { key.hi |= UInt64(counts[k]) << UInt64(3 * (k - 21)) }
        key.hi |= UInt64(reds[0] | reds[1] << 2 | reds[2] << 4) << 40
        return key
    }

    /// 13枚の手（向聴数 s）の値の置き場所。テンパイなら、リーチとダマの高いほう
    private func vector(_ s: Int) -> Int {
        if s <= 0 {
            let dama = readyVector()
            let key = key()
            guard let riichi = riichiMemo[key] else { return dama }
            if let hit = bestMemo[key] { return hit }
            let best = values.count
            bestMemo[key] = best
            for t in 0..<width { values.append(max(values[dama + t], values[riichi + t])) }
            return best
        }
        let key = key()
        if let hit = memo[key] { return hit }

        var sum = [Double](repeating: 0, count: width)   // Σ 引く見込み × 引いた後の値
        var progress = 0.0
        let frame = table.frame(counts)
        for k in 0..<34 where remaining[k] > 0 && counts[k] < 4 && table.adding(k, counts, frame) < s {
            let p = Double(remaining[k]) / unseen
            progress += p
            counts[k] += 1
            let best = afterDraw(k, s)
            counts[k] -= 1
            for t in 0..<width { sum[t] += p * best[t] }
        }

        let at = values.count
        for t in 0..<width {
            var next = setting.tuning.drawNoten
            if t > 0 {
                let keep = -blindCost + (1 - blindRisk) * values[at + t - 1]
                next = sum[t - 1] + (1 - progress) * max(fold[t - 1], keep)
            }
            values.append(-othersWin[t] * othersLoss + (1 - othersWin[t]) * next)
        }
        memo[key] = at
        return at
    }

    /// k を引いて向聴数が進んだ14枚から、いちばん良い牌を切った後の値
    private func afterDraw(_ k: Int, _ s: Int) -> [Double] {
        var best = fold
        let frame = table.frame(counts)
        var discards = (0..<34).filter { $0 != k && counts[$0] > 0 && table.removing($0, counts, frame) == s - 1 }
        if s >= 2 && discards.count > 2 {
            // 先が長いときは、受け入れの多い2つだけを調べる
            discards = discards.map { d -> (Int, Double) in
                counts[d] -= 1
                let f = table.frame(counts)
                var n = 0
                for x in 0..<34 where remaining[x] > 0 && counts[x] < 4 && table.adding(x, counts, f) < s - 1 {
                    n += remaining[x]
                }
                counts[d] += 1
                return (d, Double(n) * (isDora(d) ? 0.7 : 1))
            }.sorted { $0.1 > $1.1 }.prefix(2).map(\.0)
        }
        for d in discards {
            let savedReds = reds
            counts[d] -= 1
            // 赤とふつうの五があれば、ふつうの五を切る
            if d < 27 && d % 9 == 4 { reds[d / 9] = min(reds[d / 9], counts[d]) }
            let at = vector(s - 1)
            counts[d] += 1
            reds = savedReds
            let safe = 1 - danger.probability[d], cost = danger.cost[d]
            for t in 0..<width { best[t] = max(best[t], safe * values[at + t] - cost) }
        }
        return best
    }

    private lazy var doraKinds = Set(setting.doraIndicators.map(\.kind.doraNext.index))
    private func isDora(_ k: Int) -> Bool { doraKinds.contains(k) }

    // MARK: テンパイ

    private struct Win {
        var tsumoChance: Double
        var ronChance: Double
        var riichiRon = 0.0, riichiTsumo = 0.0
        /// 役がなければ nil
        var damaRon: Double?
        var damaTsumo = 0.0
    }

    /// テンパイの13枚の、ダマの値の置き場所。リーチの値は riichiMemo に入れる
    private func readyVector() -> Int {
        let key = key()
        if let hit = memo[key] { return hit }
        let tuning = setting.tuning
        let frame = table.frame(counts)
        let waits = (0..<34).filter { counts[$0] < 4 && table.adding($0, counts, frame) == -1 }
        // 自分が捨てた牌（先読みの中で切った牌も）が待ちにあれば振聴
        let furiten = waits.contains { setting.ownDiscards.contains($0) || original[$0] > counts[$0] }
        let live = waits.filter { remaining[$0] > 0 }
        let represent = exact ? nil : live.max { remaining[$0] < remaining[$1] }.map { win(on: $0) }
        let wins = live.map { k -> Win in
            var w = represent ?? win(on: k)
            w.tsumoChance = Double(remaining[k]) / unseen
            w.ronChance = furiten ? 0 : 3 * w.tsumoChance * discardRate(k)
            return w
        }

        // 1巡で起こることを、先にまとめておく
        var tsumo = 0.0, damaTsumo = 0.0, riichiTsumo = 0.0
        var damaRonChance = 0.0, damaRon = 0.0, riichiRonChance = 0.0, riichiRon = 0.0
        for w in wins {
            tsumo += w.tsumoChance
            damaTsumo += w.tsumoChance * w.damaTsumo
            riichiTsumo += w.tsumoChance * w.riichiTsumo
            if let v = w.damaRon {
                damaRonChance += w.ronChance * tuning.ronRateDama
                damaRon += w.ronChance * tuning.ronRateDama * v
            }
            riichiRonChance += w.ronChance * tuning.ronRateRiichi
            riichiRon += w.ronChance * tuning.ronRateRiichi * w.riichiRon
        }

        let dama = values.count
        for t in 0..<width {
            var next = tuning.drawTenpai
            if t > 0 {
                let keep = -blindCost + (1 - blindRisk) * values[dama + t - 1]
                next = damaTsumo + (1 - tsumo) * max(fold[t - 1], keep)
            }
            let others = -othersWin[t] * othersLoss + (1 - othersWin[t]) * next
            values.append(damaRon + (1 - damaRonChance) * others)
        }
        memo[key] = dama

        // リーチ：あと1回はツモれるときだけ。棒の1,000点は先に払い、和了れば戻る
        if setting.canRiichi && !live.isEmpty {
            let at = values.count
            for t in 0..<width {
                let othersWin = othersWin[t] * tuning.riichiPressure
                var next = tuning.drawTenpai
                if t > 0 {
                    let previous = values[at + t - 1]
                    next = riichiTsumo + (1 - tsumo) * (-blindCost + (1 - blindRisk) * previous)
                }
                let others = -othersWin * othersLoss + (1 - othersWin) * next
                values.append(riichiRon + (1 - riichiRonChance) * others)
            }
            for t in 0..<width { values[at + t] = t == 0 ? -1e9 : values[at + t] - 1000 }
            riichiMemo[key] = at
        }
        return dama
    }

    /// 捨てられやすさ（牌の種類による差。平均が1くらい）
    private func discardRate(_ k: Int) -> Double {
        guard k < 27 else { return 1.5 }
        let n = k % 9
        let rate = [1.25, 1.1, 0.9, 0.75, 0.75, 0.75, 0.9, 1.1, 1.25][n]
        // 自分の捨て牌のスジになる牌は、出やすい
        let isSuji = (n <= 2 && setting.ownDiscards.contains(k + 3)) || (n >= 6 && setting.ownDiscards.contains(k - 3))
        return isSuji ? rate * 1.25 : rate
    }

    /// k で和了ったときの点
    private func win(on k: Int) -> Win {
        var tiles: [Tile] = []
        tiles.reserveCapacity(14)
        for i in 0..<34 where counts[i] > 0 {
            let red = i < 27 && i % 9 == 4 ? reds[i / 9] : 0
            for n in 0..<counts[i] { tiles.append(Tile(TileKind(unchecked: i), red: n < red)) }
        }
        let tile = Tile(TileKind(unchecked: k))
        tiles.append(tile)
        var input = WinInput(concealed: tiles, winningTile: tile, isTsumo: false,
                             roundWind: setting.roundWind, seatWind: setting.seatWind)
        input.riichi = .riichi
        input.doraIndicators = setting.doraIndicators
        var out = Win(tsumoChance: 0, ronChance: 0)
        guard let ron = (try? WinCalculator.evaluate(input))?.score else { return out }

        func units(_ s: WinScore) -> Int {
            if case .yakuman(let n) = s.limit { return n }
            return 0
        }
        func points(_ han: Int, _ fu: Int, _ units: Int, tsumo: Bool) -> Double {
            let base = ScoreTable.basePoints(han: han, fu: fu, yakumanUnits: units, rules: ScoringRules()).points
            return utility(Double(ScoreTable.payment(basePoints: base, isDealer: setting.seatWind == .east, isTsumo: tsumo,
                                                     honba: setting.honba, riichiSticks: setting.riichiSticks).total))
        }
        // リーチのときは、一発と裏ドラの分を、+0翻6割・+1翻3割・+2翻1割とみる
        func withLuck(_ han: Int, _ fu: Int, _ units: Int, tsumo: Bool) -> Double {
            0.6 * points(han, fu, units, tsumo: tsumo) + 0.3 * points(han + 1, fu, units, tsumo: tsumo)
                + 0.1 * points(han + 2, fu, units, tsumo: tsumo) + 1000
        }

        let ronUnits = units(ron)
        out.riichiRon = withLuck(ron.han, ron.fu, ronUnits, tsumo: false)
        if ron.yaku != [.riichi] { out.damaRon = points(ron.han - 1, ron.fu, ronUnits, tsumo: false) }

        var tsumoHan = ron.han + 1, tsumoFu = ron.yaku.contains(.pinfu) ? 20 : ron.fu, tsumoUnits = ronUnits
        if exact {
            input.isTsumo = true
            if let s = (try? WinCalculator.evaluate(input))?.score {
                (tsumoHan, tsumoFu, tsumoUnits) = (s.han, s.fu, units(s))
            }
        }
        out.riichiTsumo = withLuck(tsumoHan, tsumoFu, tsumoUnits, tsumo: true)
        out.damaTsumo = points(tsumoHan - 1, tsumoFu, tsumoUnits, tsumo: true)
        return out
    }
}
