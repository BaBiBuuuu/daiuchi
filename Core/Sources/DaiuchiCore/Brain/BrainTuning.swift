// 自前の AI（RulesBrain）の数の設定。値の決め方は docs/design/rules-brain.md

public struct BrainTuning: Sendable, Equatable {
    /// 他家が1枚捨てるとき、当たり牌が出る割合（山からでたらめに出るときを1とする）。リーチしたとき
    public var ronRateRiichi = 0.45
    /// 同じ割合。ダマのとき
    public var ronRateDama = 0.75
    /// リーチすると他家が降りるので、他家が先に和了る見込みに掛ける数
    public var riichiPressure = 0.6
    /// 静かな他家が、1巡のうちに和了る見込み（3人分）。巡目が進むほど、この分ずつ増える
    public var quietWinPerTurn = 0.006
    /// リーチした人が1巡のうちに（自分以外から・ツモで）和了る見込み
    public var riichiWinPerTurn = 0.09
    /// 静かな他家がダマでテンパイしている見込み。5巡目からこの分ずつ増える
    public var quietTenpaiPerTurn = 0.012
    /// 放銃したときの失点の見込み（子のリーチ。親は1.5倍）
    public var riichiLoss = 5800.0
    /// 放銃の失点に掛ける数（大きいほど守りが固い）
    public var caution = 1.0
    /// 流局のとき：テンパイの得点と、ノーテンの失点の見込み
    public var drawTenpai = 1000.0
    public var drawNoten = -1200.0
    /// 終盤の、着順1つの重み（点に直した大きさ。南4局の値。南3局は4割、南1・2局は1.5割）
    public var rankWeight = 8000.0
    /// 3向聴以上のとき：受け入れ1枚と比べた、牌の価値1つ分の重み
    public var farValueWeight = 0.7

    public init() {}

    /// 名前で値を変える（自己対戦での調整用）
    public mutating func set(_ name: String, _ value: Double) -> Bool {
        switch name {
        case "ronRateRiichi": ronRateRiichi = value
        case "ronRateDama": ronRateDama = value
        case "riichiPressure": riichiPressure = value
        case "quietWinPerTurn": quietWinPerTurn = value
        case "riichiWinPerTurn": riichiWinPerTurn = value
        case "quietTenpaiPerTurn": quietTenpaiPerTurn = value
        case "riichiLoss": riichiLoss = value
        case "caution": caution = value
        case "drawTenpai": drawTenpai = value
        case "drawNoten": drawNoten = value
        case "rankWeight": rankWeight = value
        case "farValueWeight": farValueWeight = value
        default: return false
        }
        return true
    }
}
