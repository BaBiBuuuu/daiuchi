// 自前の規則で打つ AI（docs/design/rules-brain.md）。公開版のスマートモードで使う。
//
// 切る牌ごとに「和了れる見込み × 打点」から「放銃の見込み × 失点」を引いた値を出し、いちばん高いものを選ぶ。
// 押すか降りるか、リーチかダマかも、同じ値の比べ合いで決まる。
// 手で入れる場の情報（ドラ・点数・他家の捨て牌）は、欠けていれば「わからない」まま計算する。

public struct RulesBrain: TableBrain {
    public var tuning: BrainTuning

    public init(tuning: BrainTuning = BrainTuning()) {
        self.tuning = tuning
    }

    public var summary: String {
        "テンキーで入れた河・鳴き・リーチ・ドラ・風・点数を使い、和了れる見込みと打点、放銃の危なさを比べて打ちます。リーチしていなくても、役があればロンします。"
    }

    // MARK: ロン

    /// 役があり、振聴でなければロンする
    public func ron(_ state: GameState, tile: Tile, seat: Int) -> Bool? {
        guard state.hand.count == 13, WinCalculator.isWinningShape(TileCounts(state.hand + [tile])) else { return nil }
        if Self.isFuriten(state, waits: Waits.of(state.hand)) { return false }
        var input = WinInput(concealed: state.hand + [tile], winningTile: tile, isTsumo: false,
                             roundWind: state.round.bakaze, seatWind: state.round.jikaze)
        input.riichi = state.riichi.isRiichi ? .riichi : .none
        guard let result = try? WinCalculator.evaluate(input) else { return state.riichi.isRiichi }
        return result.score != nil
    }

    /// 振聴：自分の捨て牌、リーチ後の見逃し、同じ巡の見逃し。
    /// できごとの並びの最後は、いま判断している捨て牌
    static func isFuriten(_ state: GameState, waits: [TileKind]) -> Bool {
        let waits = Set(waits)
        if state.riichi.passedWinningTile || state.discards.contains(where: { waits.contains($0.kind) }) { return true }
        for event in state.publicTable.timeline.dropLast().reversed() {
            guard case let .discard(seat, tile, _, _, _) = event else { continue }
            if seat == 0 { return false }   // 自分の打牌より前は、前の巡
            if waits.contains(tile.kind) { return true }
        }
        return false
    }

    // MARK: 自分の番

    public func turn(_ state: GameState, hand: [Tile], tsumoIndex: Int?) -> TurnDecision? {
        turn(state, hand: hand, tsumoIndex: tsumoIndex, settings: EngineSettings(mode: .smart))
    }

    public func turn(_ state: GameState, hand: [Tile], tsumoIndex: Int?, settings: EngineSettings) -> TurnDecision? {
        guard hand.count == 14, TileCounts(hand).counts.allSatisfy({ $0 <= 4 }) else { return nil }
        if WinCalculator.isWinningShape(TileCounts(hand)) {
            // 門前のツモには必ず門前清自摸和が付くので、役なしにはならない。計算できないときも和了形を優先する
            var input = WinInput(concealed: hand, winningTile: hand[tsumoIndex ?? 13], isTsumo: true,
                                 roundWind: state.round.bakaze, seatWind: state.round.jikaze)
            input.riichi = state.riichi.isRiichi ? .riichi : .none
            if (try? WinCalculator.evaluate(input)) != .noYaku { return .tsumoWin }
        }
        if state.riichi.isRiichi {
            guard let i = tsumoIndex, hand.indices.contains(i) else { return nil }
            return .tsumogiriInRiichi(index: i, tile: hand[i])
        }
        return discard(state, hand: hand, tsumoIndex: tsumoIndex, settings: settings)
    }

    private func discard(_ state: GameState, hand: [Tile], tsumoIndex: Int?, settings: EngineSettings) -> TurnDecision {
        let context = state.table(for: .smart)
        var choice = EfficiencyPolicy().choose(hand: hand, tsumoIndex: tsumoIndex, table: context)
        let visible = Visibility(hand: hand, table: context)
        let remaining = TileKind.all.map { visible.remaining($0) }
        let placement = Placement(state, weight: tuning.rankWeight)
        let danger = DangerMap(state: state, remaining: remaining, tuning: tuning, utility: placement.utility)
        // 70枚を4人で引くので、自分のツモは1局に17〜18回
        let draws = max(0, 17 - state.discards.count)
        let score = state.publicTable.scores.first ?? nil
        let outlook = HandOutlook(
            hand14: hand, remaining: remaining,
            setting: .init(roundWind: state.round.bakaze, seatWind: state.round.jikaze,
                           doraIndicators: state.round.doraIndicators.map { Tile($0) },
                           honba: state.round.honba, riichiSticks: state.round.kyotaku,
                           ownDiscards: Set(state.discards.map(\.kind.index)),
                           canRiichi: settings.autoRiichi && draws > 0 && (score ?? 1000) >= 1000,
                           draws: draws, tuning: tuning),
            danger: danger, utility: placement.utility)

        let candidates = choice.candidates
        let shanten = candidates.map { outlook.shantenAfter($0.tile) }
        let nearest = shanten.min()!
        // 2向聴の先読みは重いので、牌効率の上位だけを調べる
        let ranked = candidates.indices.sorted { EfficiencyPolicy.isBetter(candidates[$0], than: candidates[$1]) }
        let searched = nearest == 2 ? Set(ranked.filter { shanten[$0] == 2 }.prefix(5)) : Set(ranked)

        var best: (index: Int, value: Double, riichi: Bool, folds: Bool)?
        for (order, i) in ranked.enumerated() {
            let c = candidates[i]
            let k = c.tile.kind.index
            let fold = outlook.fold[draws] - foldRisk(hand, without: c.tile, danger: danger, draws: draws)
            var attack = -Double.infinity
            var riichi = false
            switch shanten[i] {
            case ...0:
                let r = outlook.ready(discarding: c.tile)
                attack = r.dama
                if let v = r.riichi, v > attack {
                    attack = v
                    riichi = true
                }
            case 1 where nearest <= 1:
                attack = outlook.outlook(discarding: c.tile, shanten: 1, exact: true)
            case 2 where nearest == 2 && searched.contains(i):
                attack = outlook.outlook(discarding: c.tile, shanten: 2, exact: false)
            case nearest where nearest >= 3:
                // 遠い手：受け入れと牌の価値（ドラ・役牌）で比べる。危ない人がいれば攻めない
                if danger.hasThreat { break }
                attack = outlook.fold[draws] + 15 * (Double(c.ukeire) - tuning.farValueWeight * c.value)
            default:
                break
            }
            // 赤五を切ると、その分の打点を失う（遠い手の比べ方は value に入っている）
            let value = (1 - danger.probability[k]) * max(attack, fold) - danger.cost[k] - 0.01 * Double(order)
            if best == nil || value > best!.value {
                best = (i, value, riichi && attack >= fold, fold > attack)
            }
        }

        let picked = best!
        choice.candidate = candidates[picked.index]
        choice.index = EfficiencyPolicy.position(of: choice.candidate.tile, in: hand, tsumoIndex: tsumoIndex)
        choice.defensive = picked.folds && danger.hasThreat
        return .discard(choice, riichi: picked.riichi)
    }

    /// 降り続けるときの失点の見込み：残りの手牌の、安全なほうから3枚分
    private func foldRisk(_ hand: [Tile], without tile: Tile, danger: DangerMap, draws: Int) -> Double {
        var costs = hand.map { danger.cost[$0.kind.index] }
        costs.remove(at: hand.firstIndex(of: tile)!)
        costs.sort()
        var weight = 1.0, total = 0.0
        for c in costs.prefix(min(3, draws)) {
            weight *= 0.8
            total += weight * c
        }
        return total
    }
}

/// 点数の状況：点の増減を、着順の動きも入れた値に直す
struct Placement {
    private let own: Double
    private let others: [Double]
    private let weight: Double

    init(_ state: GameState, weight: Double) {
        let scores = state.publicTable.scores
        let known = scores.compactMap { $0 }
        // 4人分そろっていて、南場以降のときだけ使う
        guard scores.count == 4, known.count == 4, state.round.bakaze != .east else {
            own = 0
            others = []
            self.weight = 0
            return
        }
        own = Double(known[0])
        others = known.dropFirst().map(Double.init)
        self.weight = weight * (state.round.kyoku >= 4 ? 1 : state.round.kyoku == 3 ? 0.4 : 0.15)
    }

    private func rank(_ score: Double) -> Int { others.count { $0 >= score } }

    func utility(_ delta: Double) -> Double {
        guard weight > 0 else { return delta }
        return delta + weight * Double(rank(own) - rank(own + delta))
    }
}
