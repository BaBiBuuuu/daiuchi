// スマートモードの打牌の選び方（design/keypad-input.md 10章）
// 牌効率（河・ドラ・風を入れて数える）を基本に、他家のリーチ（や3回鳴いた人）がいて
// 自分の手が遠いときは、安全な牌を切って降りる。点数がわかれば、降りる線を変える。

public struct SmartPolicy: DiscardPolicy {
    public init() {}

    public func choose(hand: [Tile], tsumoIndex: Int?, table: TableContext) -> DiscardChoice {
        let base = EfficiencyPolicy().choose(hand: hand, tsumoIndex: tsumoIndex, table: table)
        let threats = Self.threats(table)
        guard !threats.isEmpty else { return base }
        // 切ったあとの向聴数がこの線以上なら降りる（0 ならテンパイでも降りる）
        guard base.candidate.shantenAfter >= Self.foldLine(table) else { return base }

        let visible = Visibility(hand: hand, table: table)
        var best = base.candidates[0]
        var bestDanger = Double.infinity
        for c in base.candidates {
            let d = Self.danger(c.tile.kind, threats: threats, visible: visible)
            if d < bestDanger || (d == bestDanger && EfficiencyPolicy.isBetter(c, than: best)) {
                best = c
                bestDanger = d
            }
        }
        var choice = DiscardChoice(index: EfficiencyPolicy.position(of: best.tile, in: hand, tsumoIndex: tsumoIndex),
                                   candidate: best, candidates: base.candidates)
        choice.defensive = true
        return choice
    }

    /// 警戒する他家：リーチした人と、3回鳴いた人
    static func threats(_ table: TableContext) -> [OpponentState] {
        table.opponents.filter { $0.isRiichi || $0.callCount >= 3 }
    }

    /// 降りる線（切ったあとの向聴数）。ふつうは 1（テンパイを保てないなら降りる）。
    /// 南場以降で、ラスなら 2（1向聴までは押す）、トップで 8,000 点以上離していれば 0（テンパイでも降りる）。
    static func foldLine(_ table: TableContext) -> Int {
        guard table.bakaze != .east, table.scores.count == 4,
              let me = table.scores[0] else { return 1 }
        let others = table.scores[1...].compactMap { $0 }
        guard others.count == 3 else { return 1 }
        if others.allSatisfy({ me < $0 }) { return 2 }
        if let second = others.max(), me - second >= 8000 { return 0 }
        return 1
    }

    /// 危険度（小さいほど安全）。警戒する他家のうち、いちばん危ない人に対する値
    static func danger(_ kind: TileKind, threats: [OpponentState], visible: Visibility) -> Double {
        threats.map { danger(kind, against: $0, visible: visible) }.max() ?? 0
    }

    static func danger(_ kind: TileKind, against o: OpponentState, visible: Visibility) -> Double {
        let discarded = Set(o.discards.map(\.kind))
        // 現物（リーチした人は自分の捨て牌ではロンできない）
        if discarded.contains(kind) { return 0 }
        if kind.isHonor {
            switch visible.count(kind) {
            case 3...: return 1      // 残り1枚：単騎だけ
            case 2: return 2
            default: return 4
            }
        }
        let n = kind.number!
        func seen(_ m: Int) -> Bool {
            guard (1...9).contains(m), let k = TileKind(index: kind.index - n + m) else { return false }
            return discarded.contains(k)
        }
        let low = seen(n - 3), high = seen(n + 3)
        switch n {
        case 1, 9: return (n == 1 ? high : low) ? 2 : 5
        case 2, 8: return (n == 2 ? high : low) ? 3 : 6
        case 3, 7: return (n == 3 ? high : low) ? 3.5 : 7
        default:   // 4〜6：両側の筋がそろって安全。片側なら少し下がる
            if low && high { return 3.5 }
            return (low || high) ? 6 : 8
        }
    }
}
