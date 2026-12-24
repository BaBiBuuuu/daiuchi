// 手牌トラッカー（spec 6.2節、UR-206・207・208）
// コマごとの検出結果をまとめ、「手が映っていない」かつ「牌の枚数と位置が動かない」状態が続いたときだけ、
// 分類の多数決で手牌を確定させる。時刻は外から渡す（試験しやすくするため）。

/// 1つの牌の観測
public struct ObservedTile: Sendable, Equatable {
    /// 手牌の領域の中の横位置（0〜1、左 = 上家側）
    public var x: Double
    /// 分類の結果（そのコマで分類していなければ nil。読めない・裏なら nil）
    public var tile: Tile?

    public init(x: Double, tile: Tile? = nil) {
        self.x = x
        self.tile = tile
    }
}

/// 1コマの観測
public struct FrameObservation: Sendable, Equatable {
    public var time: Double
    public var handPresent: Bool
    /// 左 → 右の順
    public var tiles: [ObservedTile]
    /// このコマで分類したか
    public var classified: Bool

    public init(time: Double, handPresent: Bool, tiles: [ObservedTile], classified: Bool) {
        self.time = time
        self.handPresent = handPresent
        self.tiles = tiles
        self.classified = classified
    }
}

public enum TrackerOutput: Sendable, Equatable {
    /// 確定した手牌（上家側 → 下家側）。空なら「牌がない状態が続いた」
    case stable([Tile])
    /// 落ち着いているのに、何度読んでも牌が決まらない
    case unreadable(count: Int)
}

public struct TrackerConfig: Sendable {
    /// 落ち着いたとみなすまでの時間（spec 6.2：0.6秒）
    public var stableSeconds = 0.6
    /// 多数決に使う分類済みのコマの数
    public var voteFrames = 5
    /// 牌がない状態が何秒続いたら「空」とするか（spec 6.3：3秒）
    public var emptySeconds = 3.0
    /// 確定したあと、動きがなくても読み直す間隔（読み違いの訂正用。UR-751）
    public var recheckSeconds = 2.5
    /// これ以上動いたら「動いた」とみなす横位置の差の下限（実際は牌の間隔の 0.35 倍と大きいほう）
    public var moveTolerance = 0.02
    /// 牌の枚数の変化が何コマ続いたら「変わった」とみなすか（1コマだけの見落としで読み直さないため）
    public var countChangeFrames = 2
    /// 多数決が何回失敗したら unreadable を出すか
    public var maxVoteFailures = 3

    public init() {}
}

public struct HandTracker: Sendable {
    public var config: TrackerConfig

    private var lastPositions: [Double] = []
    private var stableSince: Double = 0
    private var votes: [[Tile?]] = []
    private var lastEmitTime: Double? = nil
    private var voteFailures = 0
    private var emittedEmpty = false
    private var countChangeSeen = 0
    private var initialized = false

    public init(config: TrackerConfig = TrackerConfig()) {
        self.config = config
    }

    /// いまの状態（デバッグ表示用）
    public func status(at time: Double) -> String {
        let tenths = Int((max(0, time - stableSince) * 10).rounded())
        return "枚数 \(lastPositions.count)・静止 \(tenths / 10).\(tenths % 10)秒・票 \(votes.count)/\(config.voteFrames)"
    }

    /// このコマで分類を走らせるべきか（重い処理なので、落ち着いているときだけ）
    public func shouldClassify(time: Double, handPresent: Bool, positions: [Double]) -> Bool {
        if handPresent || positions.isEmpty { return false }
        if moved(positions) { return false }
        guard time - stableSince >= config.stableSeconds else { return false }
        if let last = lastEmitTime {
            // 確定したあとは、しばらく読み直さない
            return time - last >= config.recheckSeconds || !votes.isEmpty
        }
        return true
    }

    /// 1コマを取り込む。確定したら結果を返す。
    public mutating func feed(_ o: FrameObservation) -> TrackerOutput? {
        let positions = o.tiles.map(\.x)
        if !initialized || o.handPresent {
            initialized = true
            reset(time: o.time, positions: positions)
            return nil
        }
        if positions.count != lastPositions.count {
            // 枚数の変化は、続いたときだけ本物とみなす
            countChangeSeen += 1
            if countChangeSeen < config.countChangeFrames { return nil }
            reset(time: o.time, positions: positions)
            return nil
        }
        countChangeSeen = 0
        if moved(positions) {
            reset(time: o.time, positions: positions)
            return nil
        }
        lastPositions = positions   // 小さな揺れは追う

        if positions.isEmpty {
            if !emittedEmpty && o.time - stableSince >= config.emptySeconds {
                emittedEmpty = true
                lastEmitTime = o.time
                return .stable([])
            }
            return nil
        }

        guard o.classified, o.time - stableSince >= config.stableSeconds else { return nil }
        votes.append(o.tiles.map(\.tile))
        guard votes.count >= config.voteFrames else { return nil }

        let result = Self.vote(votes, count: positions.count)
        votes.removeAll()
        lastEmitTime = o.time
        if let tiles = result {
            voteFailures = 0
            return .stable(tiles)
        }
        voteFailures += 1
        if voteFailures >= config.maxVoteFailures {
            voteFailures = 0
            return .unreadable(count: positions.count)
        }
        return nil
    }

    /// 牌が並びの中で動いたか。手牌全体が一緒にずれた分（カメラの揺れ）は差し引き、
    /// 牌の間隔の 0.35 倍までの揺れは「動いていない」とみなす。
    private func moved(_ positions: [Double]) -> Bool {
        if positions.count != lastPositions.count { return true }
        guard !positions.isEmpty else { return false }
        let diffs = zip(positions, lastPositions).map { $0 - $1 }
        let shift = diffs.reduce(0, +) / Double(diffs.count)
        let spacing = positions.count >= 2
            ? (positions[positions.count - 1] - positions[0]) / Double(positions.count - 1)
            : 0.1
        let tolerance = max(config.moveTolerance, spacing * 0.35)
        return diffs.contains { abs($0 - shift) > tolerance }
    }

    private mutating func reset(time: Double, positions: [Double]) {
        countChangeSeen = 0
        lastPositions = positions
        stableSince = time
        votes.removeAll()
        lastEmitTime = nil
        voteFailures = 0
        emittedEmpty = false
    }

    /// 位置ごとの多数決。過半数に届かない位置があれば nil（spec 6.2）
    static func vote(_ votes: [[Tile?]], count: Int) -> [Tile]? {
        var result: [Tile] = []
        for i in 0..<count {
            var tally: [Tile: Int] = [:]
            for v in votes where v.count == count {
                if let t = v[i] { tally[t, default: 0] += 1 }
            }
            guard let (t, n) = tally.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key.description > $1.key.description) }),
                  n * 2 > votes.count else { return nil }
            result.append(t)
        }
        return result
    }
}
