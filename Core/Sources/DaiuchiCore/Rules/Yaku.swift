// 役の一覧と翻数
// 参考：MahjongRepository/mahjong 2.3.0（MIT、Copyright (c) 2017 mahjong Python library contributors）。
// 全文は RulesAttribution.swift、採ったルールは docs/design/rules-scoring.md。

public enum Yaku: String, Hashable, Sendable, Codable, CaseIterable {
    // 状況で付く役
    case riichi, doubleRiichi, ippatsu, menzenTsumo, haitei, houtei, rinshan, chankan
    // 1翻
    case pinfu, tanyao, iipeikou, haku, hatsu, chun, seatWind, roundWind
    // 2翻
    case chiitoitsu, sanshokuDoujun, ittsuu, chanta, toitoi, sanankou, sankantsu, sanshokuDoukou
    case honroutou, shousangen
    // 3翻・6翻
    case honitsu, junchan, ryanpeikou, chinitsu
    // 役満
    case tenhou, chiihou, daisangen, suuankou, suuankouTanki, tsuuiisou, ryuuiisou, chinroutou
    case chuurenPoutou, junseiChuurenPoutou, kokushiMusou, kokushiMusou13, daisuushii, shousuushii, suukantsu

    public var name: String {
        switch self {
        case .riichi: return "リーチ"
        case .doubleRiichi: return "ダブルリーチ"
        case .ippatsu: return "一発"
        case .menzenTsumo: return "門前清自摸和"
        case .haitei: return "海底摸月"
        case .houtei: return "河底撈魚"
        case .rinshan: return "嶺上開花"
        case .chankan: return "槍槓"
        case .pinfu: return "平和"
        case .tanyao: return "断么九"
        case .iipeikou: return "一盃口"
        case .haku: return "白"
        case .hatsu: return "發"
        case .chun: return "中"
        case .seatWind: return "自風"
        case .roundWind: return "場風"
        case .chiitoitsu: return "七対子"
        case .sanshokuDoujun: return "三色同順"
        case .ittsuu: return "一気通貫"
        case .chanta: return "混全帯么九"
        case .toitoi: return "対々和"
        case .sanankou: return "三暗刻"
        case .sankantsu: return "三槓子"
        case .sanshokuDoukou: return "三色同刻"
        case .honroutou: return "混老頭"
        case .shousangen: return "小三元"
        case .honitsu: return "混一色"
        case .junchan: return "純全帯么九"
        case .ryanpeikou: return "二盃口"
        case .chinitsu: return "清一色"
        case .tenhou: return "天和"
        case .chiihou: return "地和"
        case .daisangen: return "大三元"
        case .suuankou: return "四暗刻"
        case .suuankouTanki: return "四暗刻単騎"
        case .tsuuiisou: return "字一色"
        case .ryuuiisou: return "緑一色"
        case .chinroutou: return "清老頭"
        case .chuurenPoutou: return "九蓮宝燈"
        case .junseiChuurenPoutou: return "純正九蓮宝燈"
        case .kokushiMusou: return "国士無双"
        case .kokushiMusou13: return "国士無双十三面"
        case .daisuushii: return "大四喜"
        case .shousuushii: return "小四喜"
        case .suukantsu: return "四槓子"
        }
    }

    /// 役満の倍数（役満でなければ 0）
    public func yakumanUnits(_ rules: ScoringRules) -> Int {
        switch self {
        case .tenhou, .chiihou, .daisangen, .suuankou, .tsuuiisou, .ryuuiisou, .chinroutou,
             .chuurenPoutou, .kokushiMusou, .shousuushii, .suukantsu:
            return 1
        case .suuankouTanki, .junseiChuurenPoutou, .kokushiMusou13, .daisuushii:
            return rules.doubleYakuman ? 2 : 1
        default:
            return 0
        }
    }

    /// 役満でない役の翻数。門前だけの役の成立は、数える前に WinCalculator が確かめる
    public func han(menzen: Bool) -> Int {
        switch self {
        case .riichi, .ippatsu, .menzenTsumo, .haitei, .houtei, .rinshan, .chankan,
             .pinfu, .tanyao, .iipeikou, .haku, .hatsu, .chun, .seatWind, .roundWind:
            return 1
        case .doubleRiichi, .chiitoitsu, .toitoi, .sanankou, .sankantsu, .sanshokuDoukou,
             .honroutou, .shousangen:
            return 2
        case .sanshokuDoujun, .ittsuu, .chanta:
            return menzen ? 2 : 1
        case .honitsu, .junchan:
            return menzen ? 3 : 2
        case .ryanpeikou:
            return 3
        case .chinitsu:
            return menzen ? 6 : 5
        default:
            return 0
        }
    }
}
