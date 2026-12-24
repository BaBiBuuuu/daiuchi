// ツモの番の判断（design/core-engine.md 6章、UR-601〜603）

public struct EngineSettings: Sendable, Codable, Equatable {
    /// テンパイしたら即リーチする（UR-601。初期値オン）
    public var autoRiichi: Bool
    /// 牌効率モードか、スマートモードか
    public var mode: PlayMode

    public init(autoRiichi: Bool = true, mode: PlayMode = .efficiency) {
        self.autoRiichi = autoRiichi
        self.mode = mode
    }
}

/// リーチの状態（design/core-engine.md 7章）
public struct RiichiState: Sendable, Codable, Equatable {
    public var isRiichi: Bool
    /// リーチした巡目
    public var riichiTurn: Int?
    /// リーチ後に当たり牌を見逃した（UR-606）
    public var passedWinningTile: Bool

    public init(isRiichi: Bool = false, riichiTurn: Int? = nil, passedWinningTile: Bool = false) {
        self.isRiichi = isRiichi
        self.riichiTurn = riichiTurn
        self.passedWinningTile = passedWinningTile
    }
}

public enum TurnDecision: Sendable, Codable, Equatable {
    /// 「ツモ」と宣言して手牌を倒す
    case tsumoWin
    /// 打牌。riichi が true ならリーチ宣言牌（横向きに置き、リーチ棒を出す）
    case discard(DiscardChoice, riichi: Bool)
    /// リーチ中のツモ切り
    case tsumogiriInRiichi(index: Int, tile: Tile)
}

public struct Engine: Sendable {
    public var policy: any DiscardPolicy
    public var settings: EngineSettings
    /// スマートモードの AI（TableBrain）。無ければ nil で、今までの選び方を使う
    public var brain: (any TableBrain)?

    public init(policy: any DiscardPolicy = EfficiencyPolicy(), settings: EngineSettings = .init(),
                brain: (any TableBrain)? = nil) {
        self.policy = policy
        self.settings = settings
        self.brain = brain
    }

    /// モードに合った選び方で作る
    public static func make(_ settings: EngineSettings, brain: (any TableBrain)? = nil) -> Engine {
        Engine(policy: settings.mode == .smart ? SmartPolicy() as any DiscardPolicy : EfficiencyPolicy(),
               settings: settings, brain: settings.mode == .smart ? brain : nil)
    }

    /// 他家の打牌へのロンの判断を AI に任せられるなら、その答え（ロンするか）
    func brainRon(_ state: GameState, tile: Tile, seat: Int) -> Bool? {
        guard settings.mode == .smart, let brain else { return nil }
        return brain.ron(state, tile: tile, seat: seat)
    }

    /// ツモの番の判断（試作 ver1 の act と同じ順序）
    /// - Parameters:
    ///   - hand: 14枚（上家側 → 下家側）
    ///   - tsumoIndex: ツモ牌の位置（わかっていれば）
    public func onTsumo(hand: [Tile], tsumoIndex: Int?, table: TableContext,
                        riichi: RiichiState, state: GameState? = nil) -> TurnDecision {
        // 0. スマートモードで AI が使えるなら任せる（場の記録が足りないときは今までの選び方）
        if settings.mode == .smart, let brain, let state,
           let d = brain.turn(state, hand: hand, tsumoIndex: tsumoIndex, settings: settings) {
            return d
        }
        // 1. 和了形ならツモ（役の判定はしない。spec 8.4）
        if Shanten.of(TileCounts(hand)) == -1 {
            return .tsumoWin
        }
        // 2. リーチ中はツモ切り
        if riichi.isRiichi {
            if let ti = tsumoIndex, hand.indices.contains(ti) {
                return .tsumogiriInRiichi(index: ti, tile: hand[ti])
            }
            // ツモ牌を特定できないとき（自動モード）は、選んだ牌を切る（試作と同じ）
            return .discard(policy.choose(hand: hand, tsumoIndex: nil, table: table), riichi: false)
        }
        // 3. 牌効率で選び、テンパイなら即リーチ
        let choice = policy.choose(hand: hand, tsumoIndex: tsumoIndex, table: table)
        let declare = settings.autoRiichi && choice.candidate.shantenAfter == 0 && !choice.defensive
        return .discard(choice, riichi: declare)
    }
}
