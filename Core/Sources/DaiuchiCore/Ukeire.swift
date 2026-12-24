// 見えている枚数・受け入れ・待ち（design/core-engine.md 4章、UR-506）

/// 卓の状況（打牌の選択に使う公開情報と自分の情報）
public struct TableContext: Sendable, Codable, Equatable {
    /// 場風
    public var bakaze: TileKind
    /// 自風
    public var jikaze: TileKind
    /// ドラ表示牌（ver1 では0枚か1枚）
    public var doraIndicators: [TileKind]
    /// 自分の捨て牌（捨てた順）
    public var ownDiscards: [Tile]
    /// 他家の河・副露で見えている牌（スマートモード。牌効率モードでは空）
    public var othersVisible: [TileKind]
    /// 他家の状況（下家・対面・上家。スマートモードだけ。守りの判断に使う）
    public var opponents: [OpponentState]
    /// 持ち点（自分・下家・対面・上家。わからなければ nil）
    public var scores: [Int?]

    public init(bakaze: TileKind = .east, jikaze: TileKind = .east,
                doraIndicators: [TileKind] = [], ownDiscards: [Tile] = [],
                othersVisible: [TileKind] = [], opponents: [OpponentState] = [],
                scores: [Int?] = []) {
        self.bakaze = bakaze
        self.jikaze = jikaze
        self.doraIndicators = doraIndicators
        self.ownDiscards = ownDiscards
        self.othersVisible = othersVisible
        self.opponents = opponents
        self.scores = scores
    }

    /// ドラの種類（表示牌の数だけ。同じ種類が重なることもある）
    public var doraKinds: [TileKind] { doraIndicators.map(\.doraNext) }
}

/// 見えている枚数を数える（手牌＋自分の捨て牌＋ドラ表示牌＋他家の見えている牌）
public struct Visibility: Sendable {
    private let seen: TileCounts

    /// - Parameter hand: 数えに含める手牌（打牌の選択では切る前の14枚。試作と同じ）
    public init(hand: [Tile], table: TableContext) {
        var c = TileCounts(hand)
        for t in table.ownDiscards { c[t.kind] += 1 }
        for k in table.doraIndicators { c[k] += 1 }
        for k in table.othersVisible { c[k] += 1 }
        seen = c
    }

    public func count(_ kind: TileKind) -> Int { seen[kind] }

    /// 山や他家の手にまだ残っている可能性のある枚数（0〜4）
    public func remaining(_ kind: TileKind) -> Int { max(0, 4 - seen[kind]) }
}

/// 受け入れの1項目：引けば向聴数が進む種類と、その残り枚数
public struct UkeireItem: Sendable, Codable, Equatable {
    public var kind: TileKind
    public var remaining: Int
}

public enum Ukeire {
    /// 受け入れを数える（試作の ukeire と同じ）
    /// - Parameters:
    ///   - counts13: 打牌したあとの13枚の枚数
    ///   - shanten: counts13 の向聴数
    public static func compute(_ counts13: TileCounts, shanten s: Int,
                               visibility: Visibility) -> (total: Int, items: [UkeireItem]) {
        var cache = ShantenCache()
        return compute(counts13, shanten: s, visibility: visibility, cache: &cache)
    }

    public static func compute(_ counts13: TileCounts, shanten s: Int, visibility: Visibility,
                               cache: inout ShantenCache) -> (total: Int, items: [UkeireItem]) {
        var c = counts13
        var total = 0
        var items: [UkeireItem] = []
        for k in TileKind.all {
            if c[k] >= 4 { continue }
            c[k] += 1
            if Shanten.of(c, cache: &cache) < s {
                let r = visibility.remaining(k)
                total += r
                items.append(UkeireItem(kind: k, remaining: r))
            }
            c[k] -= 1
        }
        return (total, items)
    }
}

public enum Waits {
    /// 13枚の手牌の待ち（引けば和了形になる種類）。見えている枚数が4枚の種類も含む。
    public static func of(_ counts13: TileCounts) -> [TileKind] {
        var c = counts13
        var cache = ShantenCache()
        var result: [TileKind] = []
        for k in TileKind.all {
            if c[k] >= 4 { continue }
            c[k] += 1
            if Shanten.of(c, cache: &cache) == -1 { result.append(k) }
            c[k] -= 1
        }
        return result
    }

    public static func of(_ hand13: [Tile]) -> [TileKind] {
        of(TileCounts(hand13))
    }
}
