// 指示を日本語の文にする（spec 9.1・9.2、UR-701・702）

public enum Phrase {
    private static let numberReading = ["イー", "リャン", "サン", "スー", "ウー", "ロー", "チー", "パー", "キュー"]
    private static let suitReading = ["ワン", "ピン", "ソー"]
    private static let honorReading = ["トン", "ナン", "シャー", "ペー", "ハク", "ハツ", "チュン"]
    private static let countReading = ["", "いち", "に", "さん", "よん", "ご", "ろく", "なな", "はち",
                                       "きゅう", "じゅう", "じゅういち", "じゅうに", "じゅうさん", "じゅうよん"]

    /// 牌の読み方（例：ウーピン、アカウーピン、シャー）
    public static func reading(_ tile: Tile) -> String {
        let k = tile.kind
        if let n = k.number {
            let base = numberReading[n - 1] + suitReading[k.index / 9]
            return tile.isRed ? "アカ" + base : base
        }
        return honorReading[k.index - 27]
    }

    /// 牌の表示名（例：五筒、赤五筒、西）
    public static func displayName(_ tile: Tile) -> String {
        let nums = ["一", "二", "三", "四", "五", "六", "七", "八", "九"]
        let suits = ["萬", "筒", "索"]
        let honors = ["東", "南", "西", "北", "白", "發", "中"]
        let k = tile.kind
        if let n = k.number {
            return (tile.isRed ? "赤" : "") + nums[n - 1] + suits[k.index / 9]
        }
        return honors[k.index - 27]
    }

    /// 位置の読み方（例：「下家側から、よんまいめ」）
    public static func positionSpoken(_ p: HandPosition) -> String {
        switch p {
        case .tsumogiri: return "ツモ切り"
        case let .fromKamicha(n): return "上家側から、\(count(n))まいめ"
        case let .fromShimocha(n): return "下家側から、\(count(n))まいめ"
        }
    }

    /// 位置の表示（例：「下家側から4枚目」）。デバッグ表示用。
    public static func positionText(_ p: HandPosition) -> String {
        switch p {
        case .tsumogiri: return "ツモ切り"
        case let .fromKamicha(n): return "上家側から\(n)枚目"
        case let .fromShimocha(n): return "下家側から\(n)枚目"
        }
    }

    private static func count(_ n: Int) -> String {
        countReading.indices.contains(n) ? countReading[n] : String(n)
    }

    /// 読み上げる文。nil なら読み上げない（効果音だけ）。
    public static func spoken(_ i: Instruction) -> String? {
        switch i {
        case let .discard(position, tile, riichi):
            let pos = positionSpoken(position)
            if riichi {
                if position == .tsumogiri {
                    return "リーチ。ツモ切り、\(reading(tile))を横に。リーチ棒を出してください"
                }
                return "リーチ。\(pos)、\(reading(tile))を横に。リーチ棒を出してください"
            }
            if position == .tsumogiri { return "ツモ切り、\(reading(tile))" }
            return "\(pos)、\(reading(tile))切り"
        case .tsumo:
            return "ツモ。手牌を倒してください"
        case .ron:
            return "ロン。手牌を倒してください"
        case .ronPass:
            return nil
        case .haipaiRecorded:
            return "配牌を記録しました"
        case let .haipaiProgress(remaining, next):
            return "あと\(remaining)枚。続きの\(next)枚を撮ってください"
        case let .retake(reason):
            switch reason {
            case let .wrongCount(expected, seen):
                if seen == 0 { return "牌が見つかりません。\(expected)枚が大きく写るように撮り直してください" }
                return "\(seen)枚に見えました。\(expected)枚が大きく写るように撮り直してください"
            case .unreadable:
                return "読み取れませんでした。もう一度撮ってください"
            case .impossibleHand:
                return "読み取りがおかしいです。もう一度撮ってください"
            case .needTsumo:
                return "ツモ牌を撮ってください"
            case .handMismatch:
                return "手牌の読み取りが合いません。手牌を少し整えてください"
            }
        case .newRound:
            return "新しい局です。配牌を、上家側から3枚ずつ撮ってください"
        case .undone:
            return "一手戻しました"
        case .notReady:
            return "認識モデルが読み込まれていません"
        case let .wrongDiscard(tile):
            return "指示と違う牌が捨てられました。\(reading(tile))です"
        case .roundEnded:
            return "局が終わりました。次の配牌を待ちます"
        }
    }
}
