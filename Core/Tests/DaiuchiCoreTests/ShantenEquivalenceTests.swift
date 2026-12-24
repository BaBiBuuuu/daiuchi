// 色ごとに分けた向聴数の計算が、試作 ver1 の stdSh（normalReference）と同じ結果になることの確認
import Testing
@testable import DaiuchiCore

/// 種つきの乱数（SplitMix64）
private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("向聴数の高速化")
struct ShantenEquivalenceTests {
    @Test("ランダムな手・一色の手・字牌の多い手で、元の計算と同じ")
    func matchesReference() {
        var rng = SeededRNG(state: 20261204)
        var cache = ShantenCache()
        var mismatches: [String] = []
        for it in 0..<4000 {
            var wall = Array(repeating: 4, count: 34)
            var c = TileCounts()
            let n = 13 + it % 2
            var drawn = 0
            while drawn < n {
                let k: Int
                switch it % 4 {
                case 0: k = Int.random(in: 0..<34, using: &rng)                       // どれでも
                case 1: k = Int.random(in: 0..<9, using: &rng) + 9 * (it / 4 % 3)     // 一色
                case 2: k = Int.random(in: 0..<18, using: &rng)                       // 二色
                default:                                                             // 字牌が多い
                    k = Int.random(in: 0..<10, using: &rng) < 6
                        ? 27 + Int.random(in: 0..<7, using: &rng)
                        : Int.random(in: 0..<27, using: &rng)
                }
                if wall[k] > 0 {
                    wall[k] -= 1
                    c.counts[k] += 1
                    drawn += 1
                }
            }
            let expected = Shanten.normalReference(c)
            let fresh = Shanten.normal(c)
            let cached = Shanten.normal(c, cache: &cache)
            if expected != fresh || expected != cached {
                mismatches.append("\(c.counts) 元:\(expected) 新:\(fresh) 記憶あり:\(cached)")
            }
        }
        #expect(mismatches.isEmpty, Comment(rawValue: mismatches.prefix(10).joined(separator: "\n")))
    }
}
