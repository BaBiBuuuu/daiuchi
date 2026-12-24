// 危険度：牌ごとの「当たる見込み」と「失点の見込み」
//
// 相手の待ちを、両面・嵌張・辺張・シャンポン・単騎の形に分けて数え上げる。形ごとの起こりやすさは、
// 材料の牌が何枚残っているか（壁）と、待ちのどれかが安全とわかっているか（現物・スジ・通った牌）で変わる。
// 牌の危険度は「その牌を待つ形の重み ÷ すべての形の重み」。巡目が進んで消える形が増えると、残りの牌は自然に危なくなる。

struct DangerMap {
    /// 1枚切ったときに放銃する見込み（0〜1）
    private(set) var probability = [Double](repeating: 0, count: 34)
    /// 1枚切ったときの失点の見込み（点）
    private(set) var cost = [Double](repeating: 0, count: 34)
    /// リーチした人か、3回以上鳴いた人がいる
    private(set) var hasThreat = false
    /// 1巡のうちに、自分の放銃以外で他家が和了る見込みと、そのときの失点（リーチや鳴きの分だけ）
    private(set) var threatWin = 0.0
    private(set) var threatWinLoss = 0.0

    // 形の重み。何も見えていないときに、両面6割弱・嵌張とシャンポンが15%前後・辺張と単騎が5〜7%になるように決めた
    private static let ryanmen = 2.0e-3, kanchan = 4.2e-4, penchan = 5.2e-4, shanpon = 1.57e-3, tanki = 5.0e-4

    init(state: GameState, remaining: [Int], tuning: BrainTuning, utility: (Double) -> Double) {
        let dora = Set(state.round.doraIndicators.map(\.doraNext.index))
        for seat in Seat.allCases {
            let o = state.publicTable[seat]
            let turn = o.discards.count
            let isDealer = Self.seatWind(of: seat, own: state.round.jikaze) == .east

            var tenpai: Double, loss: Double
            if o.isRiichi {
                tenpai = 1
                loss = tuning.riichiLoss
                hasThreat = true
                threatWin += tuning.riichiWinPerTurn
            } else {
                let progress = min(1, Double(turn) / 9)
                let byCalls = [0, 0.1, 0.3, 0.6, 0.9][min(o.callCount, 4)] * progress
                tenpai = min(0.9, tuning.quietTenpaiPerTurn * Double(max(0, turn - 4)) + byCalls)
                let openDora = o.exposed.count { $0.isRed || dora.contains($0.kind.index) }
                loss = o.callCount > 0 ? min(12000, 2500 + 1700 * Double(openDora)) : 4500
                if o.callCount >= 3 { hasThreat = true }
                threatWin += tenpai * tuning.riichiWinPerTurn * (o.callCount > 0 ? 1 : 0)
            }
            if isDealer { loss *= 1.5 }
            loss += 300 * Double(state.round.honba)
            if tenpai <= 0 { continue }

            let wait = Self.waitProbability(safe: Self.safeKinds(seat, state), remaining: remaining)
            for k in 0..<34 where wait[k] > 0 {
                let p = tenpai * wait[k]
                probability[k] = 1 - (1 - probability[k]) * (1 - p)
                let extra = dora.contains(k) ? 2000.0 : 0
                cost[k] -= p * utility(-(loss + extra)) * tuning.caution
            }
            // ツモられたときは3人で払う。ロンは自分に関係ないので、合わせて2割とみる
            threatWinLoss = max(threatWinLoss, loss * 0.2)
        }
    }

    /// 他家の風。自分の風から打つ順に数える
    static func seatWind(of seat: Seat, own: TileKind) -> TileKind {
        TileKind(unchecked: 27 + (own.index - 27 + seat.rawValue) % 4)
    }

    /// その席に当たらないとわかっている牌：自分の捨て牌、リーチの後に通った牌、最後の打牌の後に通った牌（同巡の振聴）
    static func safeKinds(_ seat: Seat, _ state: GameState) -> Set<Int> {
        var safe = Set(state.publicTable[seat].discards.map(\.kind.index))
        var passed: [Int] = []
        var riichi = false
        for event in state.publicTable.timeline {
            guard case let .discard(who, tile, _, declares, _) = event else { continue }
            if who == seat.rawValue {
                if !riichi { passed.removeAll() }
                if declares { riichi = true }
            }
            passed.append(tile.kind.index)
        }
        safe.formUnion(passed)
        return safe
    }

    /// テンパイしている相手の待ちに、それぞれの牌が入っている見込み
    static func waitProbability(safe: Set<Int>, remaining r: [Int]) -> [Double] {
        var weight = [Double](repeating: 0, count: 34)
        var total = 0.0
        for k in 0..<34 where !safe.contains(k) {
            let n = Double(r[k])
            // シャンポンは2種類で待つので、合計には半分だけ足す
            let pair = shanpon * n * (n - 1) / 2 * (k >= 27 ? 1.3 : 1)
            let single = tanki * n * (k >= 27 ? 1.5 : 1)
            weight[k] += pair + single
            total += pair / 2 + single
        }
        for s in [0, 9, 18] {
            // 両面：a・a+1 を持って a-1 と a+2 を待つ（どちらかが安全なら振聴なのでない）
            for a in 1...6 where !safe.contains(s + a - 1) && !safe.contains(s + a + 2) {
                let w = ryanmen * Double(r[s + a] * r[s + a + 1])
                weight[s + a - 1] += w
                weight[s + a + 2] += w
                total += w
            }
            for m in 1...7 where !safe.contains(s + m) {
                let w = kanchan * Double(r[s + m - 1] * r[s + m + 1])
                weight[s + m] += w
                total += w
            }
            for (a, b, wait) in [(0, 1, 2), (7, 8, 6)] where !safe.contains(s + wait) {
                let w = penchan * Double(r[s + a] * r[s + b])
                weight[s + wait] += w
                total += w
            }
        }
        guard total > 0 else { return weight }
        return weight.map { min(0.5, $0 / total) }
    }
}
