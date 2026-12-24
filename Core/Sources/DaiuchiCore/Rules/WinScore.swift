// 計算の結果と、翻・符から支払いを出す計算
// 参考：MahjongRepository/mahjong 2.3.0（MIT、Copyright (c) 2017 mahjong Python library contributors）。
// 全文は RulesAttribution.swift、採ったルールは docs/design/rules-scoring.md。

/// 点の段階
public enum ScoreLimit: Hashable, Sendable, Codable {
    case none
    case mangan, haneman, baiman, sanbaiman
    /// 数え役満（役満の役はなく、13翻以上）
    case countedYakuman
    /// 役満。重なったときは2以上
    case yakuman(Int)
}

/// 支払い。1人ずつの額は本場を含み、供託は含まない
public struct Payment: Hashable, Sendable, Codable {
    /// ロンのとき、放銃した人が払う額（ツモなら 0）
    public var fromDiscarder = 0
    /// 子のツモのとき、親が払う額（それ以外は 0）
    public var fromDealer = 0
    /// ツモのとき、子が1人ずつ払う額（ロンなら 0）
    public var fromEachNonDealer = 0
    /// 供託のリーチ棒から受け取る額
    public var riichiSticks = 0
    /// 和了した人が受け取る合計（本場・供託を含む）
    public var total = 0
}

/// 翻・符 → 点
public enum ScoreTable {
    /// 子1人がツモで払う額の元になる基本点と、段階
    static func basePoints(han: Int, fu: Int, yakumanUnits: Int, rules: ScoringRules) -> (points: Int, limit: ScoreLimit) {
        if yakumanUnits > 0 { return (8000 * yakumanUnits, .yakuman(yakumanUnits)) }
        switch han {
        case 13...:
            return rules.countedYakuman == .yakuman ? (8000, .countedYakuman) : (6000, .sanbaiman)
        case 11...12: return (6000, .sanbaiman)
        case 8...10: return (4000, .baiman)
        case 6...7: return (3000, .haneman)
        case 5: return (2000, .mangan)
        default:
            let points = fu << (2 + han)
            let roundsUp = rules.kiriageMangan && ((han == 4 && fu == 30) || (han == 3 && fu == 60))
            return points >= 2000 || roundsUp ? (2000, .mangan) : (points, .none)
        }
    }

    static func payment(basePoints: Int, isDealer: Bool, isTsumo: Bool, honba: Int, riichiSticks: Int) -> Payment {
        func roundUp(_ n: Int) -> Int { (n + 99) / 100 * 100 }
        var p = Payment()
        p.riichiSticks = 1000 * riichiSticks
        if !isTsumo {
            p.fromDiscarder = roundUp(basePoints * (isDealer ? 6 : 4)) + 300 * honba
            p.total = p.fromDiscarder
        } else if isDealer {
            p.fromEachNonDealer = roundUp(basePoints * 2) + 100 * honba
            p.total = p.fromEachNonDealer * 3
        } else {
            p.fromDealer = roundUp(basePoints * 2) + 100 * honba
            p.fromEachNonDealer = roundUp(basePoints) + 100 * honba
            p.total = p.fromDealer + p.fromEachNonDealer * 2
        }
        p.total += p.riichiSticks
        return p
    }
}

/// 符の内訳の1つ
public struct FuItem: Hashable, Sendable, Codable {
    public enum Reason: String, Hashable, Sendable, Codable {
        case base            // 副底
        case menzenRon       // 門前のロン
        case tsumo           // ツモ
        case chiitoitsu      // 七対子（25符で固定）
        case openPinfuShape  // 鳴いた平和形のロン（30符にする）
        case pair            // 役牌の雀頭
        case wait            // 嵌張・辺張・単騎
        case triplet         // 刻子
        case quad            // 槓子
    }

    public let reason: Reason
    public let fu: Int
}

/// 和了の点数
public struct WinScore: Hashable, Sendable, Codable {
    /// 成立した役。役満があるときは役満だけ
    public var yaku: [Yaku]
    /// 翻の合計（ドラを含む）。役満は倍数×13
    public var han: Int
    /// 符（切り上げたあと）。国士無双は 0
    public var fu: Int
    public var fuItems: [FuItem]
    /// ドラの枚数。役満では数えないので 0
    public var dora: Int
    public var redDora: Int
    public var uraDora: Int
    public var limit: ScoreLimit
    public var payment: Payment
}

/// 和了の判定の結果
public enum WinResult: Hashable, Sendable {
    /// 和了形ではない
    case notWinning
    /// 和了形だが役がない（ツモ・ロンと言えない）
    case noYaku
    case win(WinScore)

    public var score: WinScore? {
        if case .win(let s) = self { return s }
        return nil
    }
}
