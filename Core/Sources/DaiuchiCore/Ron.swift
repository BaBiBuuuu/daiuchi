// ロンとフリテン（design/core-engine.md 7章、UR-604〜606）

/// ロンの判定の結果。待ちやフリテンの理由は持たない（読み上げに漏れないようにするため）。
public enum RonJudgement: Sendable, Equatable {
    case ron
    case pass
}

/// デバッグ・牌譜用の詳しい結果（対局中の伝達には使わない）
public struct RonDetail: Sendable, Equatable, Codable {
    public var waits: [TileKind]
    public var isWinningTile: Bool
    public var furitenByOwnDiscard: Bool
    public var furitenByPass: Bool
    public var judgement: Bool  // true = ロン

    public var isFuriten: Bool { furitenByOwnDiscard || furitenByPass }
}

/// 他家の捨て牌でロンできるか（リーチ中のみ）
public func judgeRon(hand13: [Tile], discarded: TileKind,
                     ownDiscards: [Tile], riichi: RiichiState) -> RonJudgement {
    ronDetail(hand13: hand13, discarded: discarded, ownDiscards: ownDiscards, riichi: riichi).judgement
        ? .ron : .pass
}

public func ronDetail(hand13: [Tile], discarded: TileKind,
                      ownDiscards: [Tile], riichi: RiichiState) -> RonDetail {
    let w = Waits.of(hand13)
    let isWin = w.contains(discarded)
    let ownKinds = Set(ownDiscards.map(\.kind))
    let byDiscard = w.contains { ownKinds.contains($0) }
    let byPass = riichi.passedWinningTile
    let ron = riichi.isRiichi && isWin && !byDiscard && !byPass
    return RonDetail(waits: w, isWinningTile: isWin, furitenByOwnDiscard: byDiscard,
                     furitenByPass: byPass, judgement: ron)
}
