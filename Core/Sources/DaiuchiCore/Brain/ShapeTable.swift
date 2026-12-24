// 先読みのための速い向聴数
//
// 色ごとに「面子 m 組と雀頭 p 個を作るのに、あと何枚要るか」を求めて覚えておき、4つの色を足し合わせる。
// 1枚だけ足す・引くときは、変わった色だけを調べ直せばよい。
// Shanten（試作と同じ数え方）と違い、同じ牌の5枚目が要る形は数えない。

final class ShapeTable {
    private static let width = 10           // m（0〜4）＋ 5 × p（0〜1）
    private static let unreachable: UInt8 = 30
    private static let power = [1, 5, 25, 125, 625, 3125, 15625, 78125, 390625]
    private static let honorBase = 2_000_000

    private var offsets: [Int: Int] = [:]
    private var needs: [UInt8] = []

    /// 手牌1つ分の途中結果
    struct Frame {
        fileprivate var keys: (Int, Int, Int, Int)
        /// その色を除いた3色を足し合わせたもの（10個 × 4色）
        fileprivate var rests: [UInt8]
        fileprivate var pairs = 0, kinds = 0, orphans = 0, orphanPairs = 0

        fileprivate func key(_ suit: Int) -> Int {
            switch suit {
            case 0: return keys.0
            case 1: return keys.1
            case 2: return keys.2
            default: return keys.3
            }
        }
    }

    static func isOrphan(_ k: Int) -> Bool { k >= 27 || k % 9 == 0 || k % 9 == 8 }

    func frame(_ c: [Int]) -> Frame {
        var keys = [0, 0, 0, Self.honorBase]
        var f = Frame(keys: (0, 0, 0, 0), rests: [])
        for k in 0..<34 where c[k] > 0 {
            keys[k / 9] += c[k] * Self.power[k % 9]
            f.kinds += 1
            if c[k] >= 2 { f.pairs += 1 }
            if Self.isOrphan(k) {
                f.orphans += 1
                if c[k] >= 2 { f.orphanPairs += 1 }
            }
        }
        f.keys = (keys[0], keys[1], keys[2], keys[3])
        let v = keys.map { Array(needs(for: $0)) }
        let left = Self.merge(v[0], v[1]), right = Self.merge(v[2], v[3])
        f.rests = Self.merge(v[1], right) + Self.merge(v[0], right) + Self.merge(left, v[3]) + Self.merge(left, v[2])
        return f
    }

    /// 1枚足したときの向聴数（和了形なら −1）。c は足す前の枚数
    func adding(_ k: Int, _ c: [Int], _ f: Frame) -> Int { changed(k, 1, c, f) }
    /// 1枚引いたときの向聴数。c は引く前の枚数
    func removing(_ k: Int, _ c: [Int], _ f: Frame) -> Int { changed(k, -1, c, f) }

    /// そのままの向聴数
    func shanten(_ c: [Int]) -> Int {
        let f = frame(c)
        return standard(f, suit: 0, key: f.keys.0, other: f.pairs, f.kinds, f.orphans, f.orphanPairs)
    }

    private func changed(_ k: Int, _ d: Int, _ c: [Int], _ f: Frame) -> Int {
        let old = c[k], new = old + d
        let pair = (new >= 2 ? 1 : 0) - (old >= 2 ? 1 : 0)
        let kind = (new >= 1 ? 1 : 0) - (old >= 1 ? 1 : 0)
        let orphan = Self.isOrphan(k) ? 1 : 0
        let suit = k / 9
        return standard(f, suit: suit, key: f.key(suit) + d * Self.power[k % 9], other: f.pairs + pair, f.kinds + kind,
                        f.orphans + kind * orphan, f.orphanPairs + pair * orphan)
    }

    private func standard(_ f: Frame, suit: Int, key: Int, other pairs: Int, _ kinds: Int,
                          _ orphans: Int, _ orphanPairs: Int) -> Int {
        let at = offset(for: key), rest = suit * Self.width
        var best = 100
        for m in 0...4 {
            best = min(best, Int(needs[at + m]) + Int(f.rests[rest + 9 - m]),
                       Int(needs[at + 5 + m]) + Int(f.rests[rest + 4 - m]))
        }
        let sevenPairs = 7 - pairs + max(0, 7 - kinds)
        let thirteenOrphans = 14 - orphans - min(1, orphanPairs)
        return min(best, sevenPairs, thirteenOrphans) - 1
    }

    private func needs(for key: Int) -> ArraySlice<UInt8> {
        let at = offset(for: key)
        return needs[at..<(at + Self.width)]
    }

    private func offset(for key: Int) -> Int {
        if let hit = offsets[key] { return hit }
        let at = needs.count
        needs += Self.compute(key)
        offsets[key] = at
        return at
    }

    private static func merge(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: unreachable, count: width)
        for m in 0...4 {
            for n in 0...(4 - m) {
                out[m + n] = min(out[m + n], a[m] + b[n])
                out[5 + m + n] = min(out[5 + m + n], a[5 + m] + b[n], a[m] + b[5 + n])
            }
        }
        return out.map { min($0, unreachable) }
    }

    /// 1つの色の表。左の牌から順に、そこから始まる順子の数・刻子・雀頭を決めていく
    private static func compute(_ key: Int) -> [UInt8] {
        let isHonor = key >= honorBase
        var rest = isHonor ? key - honorBase : key
        // 状態：1つ前と2つ前から始まる順子の数（0〜2）、面子の数、雀頭
        func at(_ a: Int, _ b: Int, _ m: Int, _ p: Int) -> Int { ((a * 3 + b) * 5 + m) * 2 + p }
        var states = [Int](repeating: 99, count: 90)
        states[0] = 0
        for i in 0..<(isHonor ? 7 : 9) {
            let have = rest % 5
            rest /= 5
            var next = [Int](repeating: 99, count: 90)
            let maxRuns = !isHonor && i <= 6 ? 2 : 0   // 同じ順子3つは刻子3つと同じ
            for a in 0...2 {
                for b in 0...2 {
                    for m in 0...4 {
                        for p in 0...1 {
                            let cost = states[at(a, b, m, p)]
                            if cost >= 99 { continue }
                            for runs in 0...maxRuns {
                                for triplet in 0...1 {
                                    let sets = m + runs + triplet
                                    if sets > 4 { continue }
                                    for pair in 0...(1 - p) {
                                        let use = a + b + runs + 3 * triplet + 2 * pair
                                        if use > 4 { continue }
                                        let j = at(b, runs, sets, p + pair)
                                        next[j] = min(next[j], cost + max(0, use - have))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            states = next
        }
        var out = [UInt8](repeating: unreachable, count: width)
        for m in 0...4 {
            for p in 0...1 { out[m + 5 * p] = UInt8(min(Int(unreachable), states[at(0, 0, m, p)])) }
        }
        return out
    }
}
