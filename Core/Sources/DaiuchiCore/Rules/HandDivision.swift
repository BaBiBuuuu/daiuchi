// 和了形の分け方（4面子1雀頭のすべての取り方）
// 参考：MahjongRepository/mahjong 2.3.0（MIT、Copyright (c) 2017 mahjong Python library contributors）。
// 全文は RulesAttribution.swift、採ったルールは docs/design/rules-scoring.md。

/// 面子か雀頭
struct Block: Hashable, Sendable {
    enum Shape: Hashable, Sendable {
        case pair, sequence, triplet, quad
    }

    let shape: Shape
    /// いちばん小さい牌の番号（TileKind.index）
    let first: Int
    /// 副露・暗槓としてさらしたもの
    var isMeld = false
    /// 鳴いたもの（暗槓は false）
    var isOpen = false

    init(_ shape: Shape, _ first: Int) {
        self.shape = shape
        self.first = first
    }

    init(_ meld: Meld) {
        shape = meld.isKan ? .quad : meld.form == .pon ? .triplet : .sequence
        first = meld.tiles.map(\.kind.index).min()!
        isMeld = true
        isOpen = meld.isOpen
    }

    var isTripletOrQuad: Bool { shape == .triplet || shape == .quad }
    var isHonor: Bool { first >= 27 }

    func contains(_ index: Int) -> Bool {
        shape == .sequence ? (first...(first + 2)).contains(index) : first == index
    }

    /// 么九牌を含むか
    var hasTerminalOrHonor: Bool {
        if isHonor { return true }
        let n = first % 9
        return n == 0 || n == (shape == .sequence ? 6 : 8)
    }
}

enum HandDivision {
    /// 手の内（副露を除く）を、面子 setCount 個と雀頭1つに分ける。同じ分け方は1回だけ返す
    static func standard(_ counts: TileCounts, setCount: Int) -> [[Block]] {
        var c = counts.counts
        guard c.reduce(0, +) == setCount * 3 + 2 else { return [] }
        var found: [[Block]] = []
        var blocks: [Block] = []

        // 小さい牌から順に、刻子にする・しないを決め、残りはすべて順子の先頭にする
        func split(_ start: Int) {
            var i = start
            while i < 34 && c[i] == 0 { i += 1 }
            guard i < 34 else {
                found.append(blocks)
                return
            }
            let n = c[i]
            for triplets in 0...(n >= 3 ? 1 : 0) {
                let sequences = n - 3 * triplets
                if sequences > 0 {
                    guard i < 27, i % 9 <= 6, c[i + 1] >= sequences, c[i + 2] >= sequences else { continue }
                }
                let depth = blocks.count
                if triplets == 1 { blocks.append(Block(.triplet, i)) }
                for _ in 0..<sequences { blocks.append(Block(.sequence, i)) }
                c[i] = 0
                if sequences > 0 {
                    c[i + 1] -= sequences
                    c[i + 2] -= sequences
                }
                split(i + 1)
                if sequences > 0 {
                    c[i + 1] += sequences
                    c[i + 2] += sequences
                }
                c[i] = n
                blocks.removeSubrange(depth...)
            }
        }

        for p in 0..<34 where c[p] >= 2 {
            c[p] -= 2
            blocks = [Block(.pair, p)]
            split(0)
            c[p] += 2
        }
        return found
    }

    /// 七対子（同じ牌4枚を2組とは数えない）
    static func isChiitoitsu(_ counts: TileCounts) -> Bool {
        counts.total == 14 && counts.counts.allSatisfy { $0 == 0 || $0 == 2 }
    }

    /// 国士無双
    static func isKokushi(_ counts: TileCounts) -> Bool {
        counts.total == 14 && TileKind.all.allSatisfy { k in
            k.isTerminalOrHonor ? counts[k] >= 1 : counts[k] == 0
        }
    }
}
