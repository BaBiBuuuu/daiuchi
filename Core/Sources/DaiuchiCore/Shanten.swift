// 向聴数（design/core-engine.md 3章、UR-504）
//
// 通常形は、色（萬子・筒子・索子・字牌）ごとに「取りうる 面子・ターツ・雀頭 の組」を求め、
// その組み合わせで最小値をとる。色ごとの結果は ShantenCache に覚えておく（3.3節）。
// 結果は試作 ver1 の stdSh（normalReference に残してある）と同じになる。
// 同じになることは、一致試験と ShantenEquivalenceTests で確かめている。

/// 色ごとの計算結果の記憶。1回の打牌の選択の中で使い回す。
public struct ShantenCache: Sendable {
    fileprivate var table: [Int: [Shanten.Group]] = [:]
    public init() {}
}

public enum Shanten {
    /// 通常形・七対子・国士無双の最小値。和了形なら −1。
    public static func of(_ c: TileCounts) -> Int {
        var cache = ShantenCache()
        return of(c, cache: &cache)
    }

    public static func of(_ c: TileCounts, cache: inout ShantenCache) -> Int {
        min(normal(c, cache: &cache), chiitoi(c), kokushi(c))
    }

    /// 通常形の向聴数
    public static func normal(_ c: TileCounts) -> Int {
        var cache = ShantenCache()
        return normal(c, cache: &cache)
    }

    public static func normal(_ c: TileCounts, cache: inout ShantenCache) -> Int {
        let man = groups(c.counts, from: 0, count: 9, sequences: true, cache: &cache)
        let pin = groups(c.counts, from: 9, count: 9, sequences: true, cache: &cache)
        let sou = groups(c.counts, from: 18, count: 9, sequences: true, cache: &cache)
        let honor = groups(c.counts, from: 27, count: 7, sequences: false, cache: &cache)

        var best = 8
        for a in man {
            for b in pin {
                for d in sou {
                    for h in honor {
                        let p = a.pair + b.pair + d.pair + h.pair
                        if p > 1 { continue }   // 雀頭は1つだけ
                        let m = a.melds + b.melds + d.melds + h.melds
                        let t = a.taatsu + b.taatsu + d.taatsu + h.taatsu
                        let s = 8 - 2 * m - min(t, 4 - m) - p
                        if s < best { best = s }
                    }
                }
            }
        }
        return best
    }

    /// 1つの色で取りうる 面子・ターツ・雀頭 の数の組
    struct Group: Hashable, Sendable {
        var melds: Int
        var taatsu: Int
        var pair: Int   // 0 か 1
    }

    /// 1つの色の組の一覧（記憶があればそれを使う）
    private static func groups(_ all: [Int], from start: Int, count n: Int, sequences: Bool,
                               cache: inout ShantenCache) -> [Group] {
        var key = 0
        for i in 0..<n { key = key * 5 + all[start + i] }
        if !sequences { key = -(key + 1) }   // 字牌は負の鍵にして数牌と分ける
        if let hit = cache.table[key] { return hit }

        var c = Array(all[start..<(start + n)])
        var found = Set<Group>()

        // 試作の stdSh と同じ取り方を、1つの色の中だけで行う。
        // ターツは「面子＋ターツ < 4」のときだけ取る（それより多いターツは結果に効かない）。
        func g(_ startIndex: Int, _ m: Int, _ t: Int, _ p: Bool) {
            var i = startIndex
            while i < n && c[i] == 0 { i += 1 }
            if i >= n {
                found.insert(Group(melds: m, taatsu: t, pair: p ? 1 : 0))
                return
            }
            if c[i] >= 3 {
                c[i] -= 3; g(i, m + 1, t, p); c[i] += 3
            }
            if sequences && i <= 6 && c[i + 1] > 0 && c[i + 2] > 0 {
                c[i] -= 1; c[i + 1] -= 1; c[i + 2] -= 1
                g(i, m + 1, t, p)
                c[i] += 1; c[i + 1] += 1; c[i + 2] += 1
            }
            if c[i] >= 2 {
                c[i] -= 2
                if !p { g(i, m, t, true) }
                if m + t < 4 { g(i, m, t + 1, p) }
                c[i] += 2
            }
            if m + t < 4 {
                if sequences && i <= 7 && c[i + 1] > 0 {
                    c[i] -= 1; c[i + 1] -= 1
                    g(i, m, t + 1, p)
                    c[i] += 1; c[i + 1] += 1
                }
                if sequences && i <= 6 && c[i + 2] > 0 {
                    c[i] -= 1; c[i + 2] -= 1
                    g(i, m, t + 1, p)
                    c[i] += 1; c[i + 2] += 1
                }
            }
            let k = c[i]
            c[i] = 0
            g(i + 1, m, t, p)
            c[i] = k
        }
        g(0, 0, 0, false)

        // ほかの組に劣る組を除く（面子・ターツが少なく、雀頭も同じか少ない組）
        let list = Array(found)
        let pruned = list.filter { x in
            !list.contains { y in
                y != x && y.melds >= x.melds && y.taatsu >= x.taatsu && y.pair >= x.pair
                    && y.pair == x.pair
            }
        }
        cache.table[key] = pruned
        return pruned
    }

    /// 試作 ver1 の stdSh をそのまま移したもの（比べるための元の計算。遅い）
    static func normalReference(_ tileCounts: TileCounts) -> Int {
        var c = tileCounts.counts
        var best = 8

        func f(_ start: Int, _ m: Int, _ t: Int, _ p: Bool) {
            var i = start
            while i < 34 && c[i] == 0 { i += 1 }
            if i >= 34 {
                let tt = min(t, 4 - m)
                let s = 8 - 2 * m - tt - (p ? 1 : 0)
                if s < best { best = s }
                return
            }
            let isNumber = i < 27
            if c[i] >= 3 {
                c[i] -= 3; f(i, m + 1, t, p); c[i] += 3
            }
            if isNumber && i % 9 <= 6 && c[i + 1] > 0 && c[i + 2] > 0 {
                c[i] -= 1; c[i + 1] -= 1; c[i + 2] -= 1
                f(i, m + 1, t, p)
                c[i] += 1; c[i + 1] += 1; c[i + 2] += 1
            }
            if c[i] >= 2 {
                c[i] -= 2
                if !p { f(i, m, t, true) }
                if m + t < 4 { f(i, m, t + 1, p) }
                c[i] += 2
            }
            if m + t < 4 {
                if isNumber && i % 9 <= 7 && c[i + 1] > 0 {
                    c[i] -= 1; c[i + 1] -= 1
                    f(i, m, t + 1, p)
                    c[i] += 1; c[i + 1] += 1
                }
                if isNumber && i % 9 <= 6 && c[i + 2] > 0 {
                    c[i] -= 1; c[i + 2] -= 1
                    f(i, m, t + 1, p)
                    c[i] += 1; c[i + 2] += 1
                }
            }
            let k = c[i]
            c[i] = 0
            f(i + 1, m, t, p)
            c[i] = k
        }

        f(0, 0, 0, false)
        return best
    }

    /// 七対子の向聴数：6 − 対子の種類数 + max(0, 7 − 種類数)
    public static func chiitoi(_ c: TileCounts) -> Int {
        var pairs = 0, kinds = 0
        for n in c.counts {
            if n > 0 { kinds += 1 }
            if n >= 2 { pairs += 1 }
        }
        return 6 - pairs + max(0, 7 - kinds)
    }

    /// 国士無双の向聴数：13 − 么九牌の種類数 − (么九牌に対子があれば 1)
    public static func kokushi(_ c: TileCounts) -> Int {
        var kinds = 0, pair = 0
        for k in TileKind.all where k.isTerminalOrHonor && c[k] > 0 {
            kinds += 1
            if c[k] >= 2 { pair = 1 }
        }
        return 13 - kinds - pair
    }
}
