// 打牌の選択（design/core-engine.md 5章、UR-502・503・505）

/// 打牌の候補1つ分の評価
public struct DiscardCandidate: Sendable, Codable, Equatable {
    /// 候補の牌（種類と赤の印）
    public var tile: Tile
    /// 切ったあとの向聴数
    public var shantenAfter: Int
    /// 受け入れ枚数の合計
    public var ukeire: Int
    /// 受け入れの内訳
    public var ukeireDetail: [UkeireItem]
    /// 牌の価値（小さいほど先に切る）
    public var value: Double
}

/// 打牌の選択の結果
public struct DiscardChoice: Sendable, Codable, Equatable {
    /// 手牌の中で切る牌の位置（0 = 上家側の端）
    public var index: Int
    /// 選んだ候補
    public var candidate: DiscardCandidate
    /// すべての候補（手牌に最初に現れた順。デバッグ・牌譜用）
    public var candidates: [DiscardCandidate]
    /// 守りのために選んだ（スマートモードで降りた）。リーチはしない
    public var defensive = false

    public init(index: Int, candidate: DiscardCandidate, candidates: [DiscardCandidate], defensive: Bool = false) {
        self.index = index
        self.candidate = candidate
        self.candidates = candidates
        self.defensive = defensive
    }
}

extension DiscardChoice {
    /// 古い保存ファイル（defensive がない）でも読めるようにする
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(index: try c.decode(Int.self, forKey: .index),
                  candidate: try c.decode(DiscardCandidate.self, forKey: .candidate),
                  candidates: try c.decode([DiscardCandidate].self, forKey: .candidates),
                  defensive: try c.decodeIfPresent(Bool.self, forKey: .defensive) ?? false)
    }
}

/// 打牌の選び方。ver1 は EfficiencyPolicy、ver2 で押し引きを足す（architecture 12章）。
public protocol DiscardPolicy: Sendable {
    /// - Parameters:
    ///   - hand: 手牌（上家側 → 下家側）。ツモの番なので14枚。
    ///   - tsumoIndex: ツモ牌の位置（わかっていれば）
    func choose(hand: [Tile], tsumoIndex: Int?, table: TableContext) -> DiscardChoice
}

/// 牌効率で選ぶ（試作 ver1 の choose と同じ）
public struct EfficiencyPolicy: DiscardPolicy {
    public init() {}

    public func choose(hand: [Tile], tsumoIndex: Int?, table: TableContext) -> DiscardChoice {
        precondition(!hand.isEmpty, "手牌が空")
        var counts = TileCounts(hand)
        let visibility = Visibility(hand: hand, table: table)

        // 候補：種類と赤の印の組ごとに、手牌に最初に現れた順（試作の new Set(hand) と同じ順）
        var seen = Set<Tile>()
        let order = hand.filter { seen.insert($0).inserted }

        // 色ごとの向聴数の計算結果を、この1回の選択の中で使い回す（core-engine.md 3.3節）
        var cache = ShantenCache()
        var candidates: [DiscardCandidate] = []
        var best: DiscardCandidate? = nil
        for t in order {
            counts[t.kind] -= 1
            let s = Shanten.of(counts, cache: &cache)
            let u = Ukeire.compute(counts, shanten: s, visibility: visibility, cache: &cache)
            counts[t.kind] += 1
            let cand = DiscardCandidate(tile: t, shantenAfter: s, ukeire: u.total,
                                        ukeireDetail: u.items, value: Self.value(of: t, table: table))
            candidates.append(cand)
            if let b = best {
                if Self.isBetter(cand, than: b) { best = cand }
            } else {
                best = cand
            }
        }
        let chosen = best!
        return DiscardChoice(index: Self.position(of: chosen.tile, in: hand, tsumoIndex: tsumoIndex),
                             candidate: chosen, candidates: candidates)
    }

    /// 向聴数が小さい → 受け入れが多い → 価値が小さい。同点なら先の候補が残る。
    static func isBetter(_ a: DiscardCandidate, than b: DiscardCandidate) -> Bool {
        if a.shantenAfter != b.shantenAfter { return a.shantenAfter < b.shantenAfter }
        if a.ukeire != b.ukeire { return a.ukeire > b.ukeire }
        return a.value < b.value
    }

    /// 牌の価値（5.3節）。客風 0、役牌 1.5、1・9 は 2、2・8 は 3、3〜7 は 4。ドラ・赤五は +6。
    public static func value(of tile: Tile, table: TableContext) -> Double {
        let k = tile.kind
        var v: Double
        if k.isHonor {
            v = (k.isDragon || k == table.bakaze || k == table.jikaze) ? 1.5 : 0
        } else {
            let n = k.index % 9
            v = (n == 0 || n == 8) ? 2 : (n == 1 || n == 7) ? 3 : 4
        }
        v += 6 * Double(table.doraKinds.filter { $0 == k }.count)
        if tile.isRed { v += 6 }
        return v
    }

    /// 切る位置（5.5節）：ツモ牌が同じ牌ならツモ切り。そうでなければ下家側の端に最も近いもの。
    static func position(of tile: Tile, in hand: [Tile], tsumoIndex: Int?) -> Int {
        if let ti = tsumoIndex, hand.indices.contains(ti), hand[ti] == tile {
            return ti
        }
        return hand.lastIndex(of: tile)!
    }
}
