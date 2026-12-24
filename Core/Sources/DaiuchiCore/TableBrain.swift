// 場の情報まで見て判断する AI の差し込み口。
// Core は中身を知らない。どの AI を入れるかは、アプリが起動のときに決めて Engine に渡す。

public protocol TableBrain: Sendable {
    /// 設定の画面に出す説明
    var summary: String { get }

    /// 自分の番（ツモの後）の判断。判断できないときは nil（今までの選び方に任せる）
    func turn(_ state: GameState, hand: [Tile], tsumoIndex: Int?) -> TurnDecision?

    /// 同じ判断。設定（即リーチなど）も使う AI は、こちらを実装する
    func turn(_ state: GameState, hand: [Tile], tsumoIndex: Int?, settings: EngineSettings) -> TurnDecision?

    /// 他家の打牌へのロンの判断。ロンできない牌なら nil、ロンするなら true、見送るなら false
    func ron(_ state: GameState, tile: Tile, seat: Int) -> Bool?
}

extension TableBrain {
    public func turn(_ state: GameState, hand: [Tile], tsumoIndex: Int?, settings: EngineSettings) -> TurnDecision? {
        turn(state, hand: hand, tsumoIndex: tsumoIndex)
    }
}
