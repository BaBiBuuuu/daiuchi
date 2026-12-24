// 牌の表記（design/core-engine.md 2.2節）
// 1m〜9m、1p〜9p、1s〜9s、1z〜7z（東南西北白發中）。赤五は 0m / 0p / 0s。

public enum TileNotation {
    private static let suitLetters: [Character] = ["m", "p", "s", "z"]

    /// 種類の表記（例：5p、1z）
    public static func code(_ kind: TileKind) -> String {
        if let n = kind.number {
            return "\(n)\(suitLetters[kind.index / 9])"
        }
        return "\(kind.index - 26)z"
    }

    /// 牌の表記。赤五は 0m / 0p / 0s。
    public static func code(_ tile: Tile) -> String {
        if tile.isRed { return "0\(suitLetters[tile.kind.index / 9])" }
        return code(tile.kind)
    }

    /// 1枚の表記を読む（例："5p"、"0s"、"7z"）
    public static func parseTile(_ text: String) -> Tile? {
        let chars = Array(text.lowercased())
        guard chars.count == 2, let d = chars[0].wholeNumberValue else { return nil }
        return makeTile(digit: d, suit: chars[1])
    }

    /// 手牌の表記を読む（例："123m456p0s789s11z"）。並びは書いた順のまま。
    /// 読めない文字があれば nil。
    public static func parseHand(_ text: String) -> [Tile]? {
        var result: [Tile] = []
        var pending: [Int] = []
        for ch in text.lowercased() where !ch.isWhitespace {
            if let d = ch.wholeNumberValue {
                pending.append(d)
            } else if suitLetters.contains(ch) {
                guard !pending.isEmpty else { return nil }
                for d in pending {
                    guard let t = makeTile(digit: d, suit: ch) else { return nil }
                    result.append(t)
                }
                pending.removeAll()
            } else {
                return nil
            }
        }
        return pending.isEmpty ? result : nil
    }

    /// 並びを表記にする。同じ種類の続きはまとめる（例：[1m,2m,3m,5p] → "123m5p"）。
    public static func format(_ tiles: [Tile]) -> String {
        var out = ""
        var digits = ""
        var current: Character? = nil
        for t in tiles {
            let c = code(t)
            let suit = c.last!
            if suit != current, let cur = current {
                out += digits + String(cur)
                digits = ""
            }
            current = suit
            digits.append(c.first!)
        }
        if let cur = current { out += digits + String(cur) }
        return out
    }

    private static func makeTile(digit: Int, suit: Character) -> Tile? {
        switch suit {
        case "m", "p", "s":
            let base = suit == "m" ? 0 : suit == "p" ? 9 : 18
            if digit == 0 { return Tile(TileKind(unchecked: base + 4), red: true) }
            guard (1...9).contains(digit) else { return nil }
            return Tile(TileKind(unchecked: base + digit - 1))
        case "z":
            guard (1...7).contains(digit) else { return nil }
            return Tile(TileKind(unchecked: 26 + digit))
        default:
            return nil
        }
    }
}
