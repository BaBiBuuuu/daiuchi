// 伝える内容（architecture.md 10章、UR-101・103）
// 読み上げに渡せるのはこの型だけ。待ち・向聴・手牌を表す値は入れられない。

/// 切る牌の位置の言い方（spec 9.1、UR-701）
public enum HandPosition: Sendable, Codable, Equatable {
    case tsumogiri
    /// 上家側から n 枚目（1始まり）
    case fromKamicha(Int)
    /// 下家側から n 枚目（1始まり）
    case fromShimocha(Int)

    /// 並びの中の位置から言い方を決める。近い側から数え、同じなら上家側から。
    /// 切る牌がツモ牌で、ツモ牌が下家側の端にあるときは「ツモ切り」。
    public static func of(index: Int, count: Int, tsumoIndex: Int?) -> HandPosition {
        if let ti = tsumoIndex, ti == index, index == count - 1 {
            return .tsumogiri
        }
        let fromKami = index + 1
        let fromShimo = count - index
        return fromKami <= fromShimo ? .fromKamicha(fromKami) : .fromShimocha(fromShimo)
    }
}

/// 撮り直しの理由
public enum RetakeReason: Sendable, Codable, Equatable {
    /// 期待した枚数と違った
    case wrongCount(expected: Int, seen: Int)
    /// 読み取れなかった
    case unreadable
    /// 同じ牌が5枚以上になる
    case impossibleHand
    /// 13枚のときにツモ牌がない
    case needTsumo
    /// 自動モード：手牌の読み取りが記憶と合わない
    case handMismatch
}

public enum Instruction: Sendable, Codable, Equatable {
    /// 打牌（riichi なら横向きに置き、リーチ棒を出す）
    case discard(position: HandPosition, tile: Tile, riichi: Bool)
    /// ツモ和了
    case tsumo
    /// ロン和了
    case ron
    /// ロンの判定で外れ（効果音だけ。UR-785）
    case ronPass
    /// 配牌を記録した
    case haipaiRecorded
    /// 予備モードの配牌の途中（あと何枚か、次に何枚撮るか）
    case haipaiProgress(remaining: Int, next: Int)
    /// 撮り直し
    case retake(RetakeReason)
    /// 新しい局
    case newRound
    /// 一手戻した
    case undone
    /// 読み取りに失敗（認識モデルがない等）
    case notReady
    /// 自動モード：指示と違う牌が捨てられた（UR-205）
    case wrongDiscard(Tile)
    /// 自動モード：局が終わり、次の配牌を待つ
    case roundEnded
}
