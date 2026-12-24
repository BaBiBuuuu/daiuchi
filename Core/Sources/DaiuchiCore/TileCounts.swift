// 種類ごとの枚数（34要素）

public struct TileCounts: Hashable, Sendable {
    /// 長さ34。添字は TileKind.index。
    public internal(set) var counts: [Int]

    public init() {
        counts = Array(repeating: 0, count: 34)
    }

    public init(_ tiles: some Sequence<Tile>) {
        self.init()
        for t in tiles { counts[t.kind.index] += 1 }
    }

    public init(kinds: some Sequence<TileKind>) {
        self.init()
        for k in kinds { counts[k.index] += 1 }
    }

    public subscript(kind: TileKind) -> Int {
        get { counts[kind.index] }
        set { counts[kind.index] = newValue }
    }

    public var total: Int { counts.reduce(0, +) }
}
