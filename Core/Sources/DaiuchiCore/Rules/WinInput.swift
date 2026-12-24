// 計算に渡すもの：手牌・副露・和了のしかた・場の状況・ルールの設定
// 参考：MahjongRepository/mahjong 2.3.0（MIT、Copyright (c) 2017 mahjong Python library contributors）。
// 全文は RulesAttribution.swift、採ったルールは docs/design/rules-scoring.md。

/// 役と点数のルールの設定。初期値を選んだ理由は docs/design/rules-scoring.md
public struct ScoringRules: Hashable, Sendable, Codable {
    public enum CountedYakuman: String, Hashable, Sendable, Codable {
        /// 13翻以上は役満（数え役満）
        case yakuman
        /// 13翻以上も三倍満まで
        case sanbaiman
    }

    /// 喰いタン（鳴いた断么九）を認める
    public var openTanyao = true
    /// 四暗刻単騎・国士無双十三面・純正九蓮宝燈・大四喜を2倍の役満にする。
    /// false でも、別の役満どうしの重なり（大三元＋字一色など）は足す
    public var doubleYakuman = false
    /// 4翻30符と3翻60符を満貫に切り上げる
    public var kiriageMangan = false
    /// 場風と自風が同じ牌の雀頭の符（4 か 2）
    public var doubleWindPairFu = 4
    /// 13翻以上の扱い
    public var countedYakuman = CountedYakuman.yakuman

    public init() {}
}

/// 副露と暗槓。アプリは自分から鳴かないが、計算は受け取れるようにしておく。
public struct Meld: Hashable, Sendable, Codable {
    public enum Form: String, Hashable, Sendable, Codable {
        case chi        // チー
        case pon        // ポン
        case openKan    // 大明槓
        case addedKan   // 加槓
        case closedKan  // 暗槓
    }

    public let form: Form
    /// チー・ポンは3枚、カンは4枚
    public let tiles: [Tile]

    public init(_ form: Form, _ tiles: [Tile]) {
        self.form = form
        self.tiles = tiles
    }

    public var isKan: Bool { form == .openKan || form == .addedKan || form == .closedKan }
    /// 門前が崩れるか（暗槓だけは崩れない）
    public var isOpen: Bool { form != .closedKan }

    /// 枚数と並びが、その形として正しいか
    public var isValid: Bool {
        let k = tiles.map(\.kind.index).sorted()
        switch form {
        case .chi:
            return k.count == 3 && k[2] < 27 && k[0] / 9 == k[2] / 9 && k[1] == k[0] + 1 && k[2] == k[0] + 2
        case .pon:
            return k.count == 3 && k[0] == k[2]
        case .openKan, .addedKan, .closedKan:
            return k.count == 4 && k[0] == k[3]
        }
    }
}

/// 和了の状況のうち、同時には起こらないもの
public enum WinCircumstance: String, Hashable, Sendable, Codable, CaseIterable {
    case none
    /// 最後の牌：ツモなら海底摸月、ロンなら河底撈魚
    case lastTile
    /// 嶺上開花（ツモだけ）
    case afterKan
    /// 槍槓（ロンだけ）
    case robbingKan
    /// 配牌のあと最初のツモ：親なら天和、子なら地和
    case firstDraw
}

/// 和了1回分の入力
public struct WinInput: Hashable, Sendable, Codable {
    public enum Riichi: String, Hashable, Sendable, Codable {
        case none, riichi, double
    }

    /// 手の内の牌。和了牌を含み、副露と暗槓は含まない（副露がなければ14枚）
    public var concealed: [Tile]
    public var melds: [Meld] = []
    /// 和了牌（concealed の中の1枚）
    public var winningTile: Tile
    public var isTsumo: Bool
    public var riichi = Riichi.none
    public var ippatsu = false
    public var circumstance = WinCircumstance.none
    /// 場風
    public var roundWind: TileKind
    /// 自風（東なら親）
    public var seatWind: TileKind
    /// ドラ表示牌（カンドラを含む）。赤五の表示牌は、ふつうの五と同じに扱う
    public var doraIndicators: [Tile] = []
    /// 裏ドラ表示牌。リーチしているときだけ数える
    public var uraDoraIndicators: [Tile] = []
    /// 本場
    public var honba = 0
    /// 供託のリーチ棒の本数
    public var riichiSticks = 0

    public init(concealed: [Tile], melds: [Meld] = [], winningTile: Tile, isTsumo: Bool,
                roundWind: TileKind, seatWind: TileKind) {
        self.concealed = concealed
        self.melds = melds
        self.winningTile = winningTile
        self.isTsumo = isTsumo
        self.roundWind = roundWind
        self.seatWind = seatWind
    }

    public var isDealer: Bool { seatWind == .east }
    /// 門前か（暗槓は門前のまま）
    public var isMenzen: Bool { !melds.contains(where: \.isOpen) }

    /// 入力の誤りを調べる
    func validate() throws(WinInputError) {
        guard melds.allSatisfy(\.isValid) else { throw .invalidMeld }
        guard melds.count <= 4, concealed.count == 14 - 3 * melds.count else { throw .wrongTileCount }
        guard concealed.contains(winningTile) else { throw .winningTileNotInHand }
        guard TileCounts(concealed + melds.flatMap(\.tiles)).counts.allSatisfy({ $0 <= 4 }) else {
            throw .tooManyOfAKind
        }
        guard roundWind.isWind, seatWind.isWind else { throw .notWind }
        guard honba >= 0, riichiSticks >= 0 else { throw .negativeCount }
        if riichi != .none && !isMenzen { throw .riichiWithOpenHand }
        if ippatsu && riichi == .none { throw .ippatsuWithoutRiichi }
        switch circumstance {
        case .none, .lastTile:
            break
        case .afterKan:
            // カンをすると一発は消える
            guard isTsumo, !ippatsu, melds.contains(where: \.isKan) else { throw .impossibleCircumstance }
        case .robbingKan:
            guard !isTsumo else { throw .impossibleCircumstance }
        case .firstDraw:
            guard isTsumo, melds.isEmpty, riichi == .none else { throw .impossibleCircumstance }
        }
    }
}

/// 入力の誤り（和了形でない・役がない、は誤りではなく WinResult で返す）
public enum WinInputError: String, Error, Hashable, Sendable, Codable {
    case wrongTileCount
    case invalidMeld
    case winningTileNotInHand
    case tooManyOfAKind
    case notWind
    case negativeCount
    case riichiWithOpenHand
    case ippatsuWithoutRiichi
    case impossibleCircumstance
}
